#pragma once
#import <AVFoundation/AVFoundation.h>
#include "Engine.h"
@class AudioState;
AudioState *loadAudio(void);
AVAudioEngine *sound(AudioState *state);
void mixAudio(AudioState *state, float *left, float *right, unsigned frames);
void audioEvent(AudioState *state, const World *w, bool muted, Objective previous, unsigned oldScore);
void silenceAudio(AudioState *state);
