#import "Audio.h"
#include <stdatomic.h>

typedef struct {
    const int16_t *samples;
    unsigned frames;
    double position;
} Loop;
@interface AudioState : NSObject {
  @public
    NSData *waves, *diesel;
    Loop surf, motor;
    _Atomic(float) water, engine, direction, throttle;
    _Atomic(int) cue;
    float level, rpm, phase, envelope, pitch, balance, speed;
}
@end
@implementation AudioState
@end

static NSData *clip(NSString *file, Loop *loop) {
    NSString *path = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:file];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data.length || data.length % 4)
        @throw [NSException exceptionWithName:@"Audio" reason:@"Invalid sound resource" userInfo:nil];
    *loop = (Loop){data.bytes, (unsigned)(data.length / 4), 0};
    return data;
}
AudioState *loadAudio(void) {
    AudioState *s = [AudioState new];
    s->waves = clip(@"surf.pcm", &s->surf);
    s->diesel = clip(@"motor.pcm", &s->motor);
    return s;
}
void silenceAudio(AudioState *s) {
    if (!s)
        return;
    s->engine = 0;
    s->water = 0;
    s->cue = -1;
}
void audioEvent(AudioState *s, const World *w, bool muted, Objective previous, unsigned oldScore) {
    if (muted || w->phase != Running) {
        silenceAudio(s);
        return;
    }
    V d = w->boat - w->beam.eye;
    s->direction = simd_dot(normalized(d), w->beam.right);
    s->throttle = w->load;
    s->engine =
        (w->task == Outbound || w->task == Inbound) ? w->rate * 1.93f / (1.f + .038f * simd_length(d)) : 0;
    s->water = w->beam.lit ? 1.83f + .71f * w->sea + (w->task == Crest ? .63f : 0) : 0;
    if (w->task != previous)
        s->cue = oldScore != w->score ? 2 : 1;
}
static simd_float2 readLoop(Loop *loop, double rate) {
    unsigned a = (unsigned)loop->position;
    unsigned b = a + 1 == loop->frames ? 0 : a + 1;
    float frac = loop->position - a;
    const int16_t *p = loop->samples;
    simd_float2 left = {p[a * 2], p[a * 2 + 1]}, right = {p[b * 2], p[b * 2 + 1]};
    loop->position += rate;
    if (loop->position >= loop->frames)
        loop->position -= loop->frames;
    return (left + (right - left) * frac) * (1.f / 32768.f);
}
// Runs in the Core Audio callback or the recorder. No locks, allocation
// or Objective-C messages on the sample path.
void mixAudio(AudioState *s, float *left, float *right, unsigned frames) {
    float throttle = s->throttle, pan = s->direction, water = s->water, motor = s->engine;
    int cue = atomic_exchange(&s->cue, 0);
    if (cue < 0)
        s->envelope = 0;
    if (cue > 0) {
        s->pitch = cue == 2 ? .137f : .084f;
        s->envelope = .077f;
    }
    for (unsigned j = 0; j < frames; j++) {
        s->level += .00053f * (water - s->level);
        s->rpm += .00042f * (motor - s->rpm);
        s->balance += .00048f * (pan - s->balance);
        s->speed += .00028f * (throttle - s->speed);
        simd_float2 v = {0, 0};
        if (s->level > .00001f)
            v = readLoop(&s->surf, 1) * s->level;
        if (s->rpm > .00001f) {
            float offset = .62f * s->balance;
            v += readLoop(&s->motor, .84 + .39 * s->speed) * s->rpm * (simd_float2){1 - offset, 1 + offset};
        }
        if (s->envelope > .00001f) {
            s->phase += s->pitch;
            if (s->phase > 2 * kPi)
                s->phase -= 2 * kPi;
            v += s->envelope * sinf(s->phase);
            s->envelope *= .99939f;
        }
        left[j] = clampf(v.x, -.95f, .95f);
        right[j] = clampf(v.y, -.95f, .95f);
    }
}
AVAudioEngine *sound(AudioState *state) {
    AVAudioEngine *audio = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc]
        initWithFormat:format
           renderBlock:^OSStatus(BOOL *silence, const AudioTimeStamp *timestamp, AVAudioFrameCount count,
                                 AudioBufferList *out) {
               (void)silence;
               (void)timestamp;
               if (out->mNumberBuffers != 2)
                   return kAudio_ParamError;
               mixAudio(state, out->mBuffers[0].mData, out->mBuffers[1].mData, count);
               return noErr;
           }];
    [audio attachNode:source];
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
    if (@available(macOS 27.0, *)) {
        NSError *failure = nil;
        if (![audio connect:source to:audio.mainMixerNode format:format error:&failure])
            return audio;
    } else
#endif
        [audio connect:source to:audio.mainMixerNode format:format];
    NSError *error = nil;
    if (![audio startAndReturnError:&error])
        NSLog(@"Audio disabled: %@", error.localizedDescription);
    return audio;
}
