#include "MetalEngine.hpp"
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#include <memory>
#include <atomic>
#include <stdexcept>
#include <cstdio>
#include <cstring>

namespace tl {
void verify(MetalEngine &, NSString *, bool);
}
using namespace tl;

namespace {
NSString *titles[] = {@"Breakwater", @"Heavy lift", @"Narrow escape"};
NSString *res() {
    return NSBundle.mainBundle.resourcePath;
}
NSColor *ink(float r, float g, float b, float a = 1) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
}
NSColor *gold() {
    return ink(1, .755, .264);
}
void rect(NSRect r, NSColor *c) {
    [c setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
}
void text(NSString *s, CGFloat x, CGFloat y, CGFloat size, NSColor *color, BOOL title = NO,
          BOOL centered = NO) {
    NSFont *font = title ? [NSFont fontWithName:@"HelveticaNeue-CondensedBlack" size:size]
                         : [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightSemibold];
    if (!font)
        font = [NSFont systemFontOfSize:size weight:NSFontWeightHeavy];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = ink(.005, .02, .03, .62);
    shadow.shadowBlurRadius = 5;
    shadow.shadowOffset = NSMakeSize(0, -1);
    NSDictionary *attrs = @{
        NSFontAttributeName : font,
        NSForegroundColorAttributeName : color,
        NSObliquenessAttributeName : @(title ? .125 : 0),
        NSShadowAttributeName : shadow
    };
    if (centered)
        x -= [s sizeWithAttributes:attrs].width * .5;
    [s drawAtPoint:NSMakePoint(x, y) withAttributes:attrs];
}
void band(CGFloat x, CGFloat y, CGFloat scale) {
    [gold() setFill];
    for (int i = 0; i < 3; i++) {
        NSBezierPath *path = [NSBezierPath bezierPath];
        CGFloat a = x + 10 * i * scale;
        [path moveToPoint:NSMakePoint(a, y)];
        [path relativeLineToPoint:NSMakePoint(5 * scale, 0)];
        [path relativeLineToPoint:NSMakePoint(6 * scale, 13 * scale)];
        [path relativeLineToPoint:NSMakePoint(-5 * scale, 0)];
        [path closePath];
        [path fill];
    }
}
struct AudioState {
    std::atomic<float> water{0}, engine{0}, fire{0};
    float level = 0, rpm = 0, phase = 0, wind = 0;
    uint32_t seed = 123;
};
AVAudioEngine *sound(std::shared_ptr<AudioState> state) {
    AVAudioEngine *audio = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioSourceNode *source = [[AVAudioSourceNode alloc]
        initWithFormat:format
           renderBlock:^OSStatus(BOOL *, const AudioTimeStamp *, AVAudioFrameCount count,
                                 AudioBufferList *out) {
             auto &s = *state;
             for (unsigned j = 0; j < count; j++) {
                 s.level += .0005f * (s.water.load() - s.level);
                 s.rpm += .0007f * (s.engine.load() - s.rpm);
                 s.seed = s.seed * 1664525u + 1013904223u;
                 float n = (float(s.seed >> 8) / 8388608.f) - 1;
                 s.wind += .07f * (n - s.wind);
                 s.phase += .006f + .003f * s.rpm;
                 if (s.phase > 2 * tl::pi)
                     s.phase -= 2 * tl::pi;
                 float value = .19f * s.wind * s.level +
                               .044f * s.rpm * (sinf(s.phase) + .41f * sinf(s.phase * 2.99f)) +
                               s.fire.load() * (.053f * s.wind + .19f * n * (n > .989f));
                 for (UInt32 i = 0; i < out->mNumberBuffers; i++)
                     ((float *)out->mBuffers[i].mData)[j] = value;
             }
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
} // namespace

@interface Overlay : NSView {
  @public
    World *world;
    double gpuMS;
    BOOL info, muted;
}
@end
@implementation Overlay
- (NSView *)hitTest:(NSPoint)p {
    return nil;
}
- (BOOL)isOpaque {
    return NO;
}
- (void)drawRect:(NSRect)dirty {
    if (!world)
        return;
    auto &w = *world;
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    CGFloat s = std::clamp(std::min(width / 1200., height / 740.), .64, 1.8);
    CGFloat x = width * .052, y = height * .09;
    NSColor *white = NSColor.whiteColor, *soft = ink(.89, .94, .97);
    if (w.phase != Phase::Running) {
        auto gradient = [[NSGradient alloc] initWithStartingColor:ink(.006, .04, .066, .93)
                                                      endingColor:ink(.006, .04, .066, 0)];
        [gradient drawInRect:NSMakeRect(0, 0, width, height * .49) angle:90];
        band(x, height - 62 * s, 1.24 * s);
        text(@"TIMELAPSE", x + 52 * s, height - 69 * s, 27 * s, white, YES);
        NSString *label = [NSString stringWithFormat:@"MISSION   0%d / 03", w.mission + 1];
        NSString *name = titles[w.mission].uppercaseString;
        NSString *description = @"Time moves only in your flashlight beam.";
        NSString *action = @"CLICK TO START";
        if (w.mission)
            description = @"Raise the cargo. Freeze it overhead. Guide the plane underneath.";
        if (w.boat) {
            name = @"STORM RUN";
            label = @"COASTAL RESCUE";
            description = @"Light the red buoy until it turns green. Then shine on the boat to guide it out.";
        }
        if (w.phase == Phase::Impact) {
            name = @"IMPACT";
            description = @"Freeze each load above the flight path before moving the plane.";
            action = @"CLICK TO RETRY";
        }
        if (w.phase == Phase::Paused) {
            name = @"PAUSED";
            description = @"R  Restart     E  Explore     M  Sound     I  Stats";
            action = @"CLICK TO RESUME";
        }
        if (!w.boat && w.phase == Phase::Cleared) {
            name = w.mission == 2 ? @"BAY SECURED" : @"FLIGHT CLEAR";
            description = w.mission == 2
                              ? @"All three flights made it out."
                              : @"Next flight: lift the cargo with your beam, then release it high.";
            action = w.mission == 2 ? @"PLAY AGAIN" : @"NEXT MISSION";
        }
        if (w.boat && w.phase == Phase::Cleared) {
            name = @"SAFE PASSAGE";
            description = @"The rescue launch made it through the breakwater.";
            action = @"PLAY AGAIN";
        }
        band(x, y + 175 * s, s);
        text(label, x + 44 * s, y + 173 * s, 13 * s, gold());
        text(name, x - 3 * s, y + 74 * s, 87 * s, white, YES);
        text(description, x, y + 59 * s, 15 * s, soft);
        rect(NSMakeRect(x, y, 192 * s, 42 * s), gold());
        text(action, x + 95 * s, y + 10 * s, 16 * s, ink(.04, .08, .11), YES, YES);
        text(w.sandbox ? @"E   Mission mode" : @"E   Free exploration", x + 222 * s, y + 12 * s, 13 * s,
             white);
        text(w.boat ? @"B   Floatplane missions" : @"B   Storm Run", x + 438 * s, y + 12 * s, 13 * s, white);
    } else {
        auto &b = w.beam;
        int goal = w.goal();
        bool clear = false;
        for (int i = 0; i < w.mission; i++)
            if (b.rate(w.cargo[i].p) > .32f && w.cargo[i].p.y >= 7.8f)
                clear = true;
        NSString *task = w.sandbox       ? @"Explore the harbor"
                         : w.signaling() ? @"Light the red buoy"
                         : w.boat        ? @"Guide the boat"
                         : clear         ? @"Release to freeze"
                         : goal < 0      ? @"Guide the plane"
                                         : @"Lift the cargo";
        band(x, height - 48 * s, s);
        text(w.sandbox ? @"FREE EXPLORATION"
             : w.boat  ? @"STORM RUN"
                       : [NSString stringWithFormat:@"0%d / 03    %@", w.mission + 1,
                                                   titles[w.mission].uppercaseString],
             x + 44 * s, height - 50 * s, 13 * s, gold());
        text(task.uppercaseString, x, height - 92 * s, 33 * s, white, YES);
        if (!w.sandbox) {
            rect(NSMakeRect(x, height - 104 * s, s * 218, 3 * s), ink(.9, .96, 1, .31));
            rect(NSMakeRect(x, height - 104 * s, s * 218 * w.progress(), 3 * s), gold());
            V d = w.target() - b.eye;
            float z = std::max(.1f, dot(d, b.forward));
            float tx = dot(d, b.right) / z, ty = dot(d, b.up) / z;
            if (!clear && (hypotf(tx, ty) > .102f || z <= .1f)) {
                float px =
                    std::clamp(float(width * .5 + height * .98 * tx), float(62 * s), float(width - 62 * s));
                float py = std::clamp(float(height * .5 + height * .98 * ty), float(75 * s),
                                      float(height - 100 * s));
                text(w.boat     ? (w.signaling() ? @"BUOY" : @"BOAT")
                     : goal < 0 ? @"PLANE"
                                : @"LIFT",
                     px, py + 11 * s, 12 * s, white, NO, YES);
                auto path = [NSBezierPath
                    bezierPathWithOvalInRect:NSMakeRect(px - 6 * s, py - 6 * s, 12 * s, 12 * s)];
                [gold() setStroke];
                path.lineWidth = 2;
                [path stroke];
            }
        }
        CGFloat radius = b.focused ? 7 : 14;
        auto ring =
            [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(width * .5 - radius, height * .5 - radius,
                                                              radius * 2, radius * 2)];
        [ink(.02, .08, .1, .5) setStroke];
        ring.lineWidth = 3;
        [ring stroke];
        NSColor *aimColor = b.lit ? gold() : white;
        [aimColor setStroke];
        ring.lineWidth = 1.45;
        [ring stroke];
        rect(NSMakeRect(width * .5 - 1, height * .5 - 1, 2, 2), white);
        text(@"WASD  Move     HOLD CLICK  Shine     SHIFT  Focus     R  Restart     B  Scenario     ESC  "
             @"Pause",
             x, y * .58, 13 * s, white);
    }
    if (info || w.phase != Phase::Running) {
        NSString *stats = muted ? @"METAL RT   /   10M WATER   /   MUTE" : @"METAL RT   /   10M WATER";
        CGFloat right = width - x - 316 * s;
        text(stats, right, height - 54 * s, 11.4 * s, soft);
        if (info) {
            NSString *detail = w.boat ? [NSString stringWithFormat:@"GPU  %.2f ms    /    BUOY %d%%", gpuMS,
                                                                   int(w.charge * 100)]
                                      : [NSString stringWithFormat:@"GPU  %.2f ms   /   %d FIRE CELLS", gpuMS,
                                                                   FIRE_X * FIRE_Y * FIRE_Z];
            text(detail, right, height - 76 * s, 11.4 * s, gold());
        }
    }
}
@end

@interface GameView : MTKView <MTKViewDelegate> {
    std::unique_ptr<MetalEngine> engine;
    std::shared_ptr<AudioState> levels;
    AVAudioEngine *audio;
    World w;
    Overlay *hud;
    bool held[128], mouse, rightMouse, shift, captured, dirty;
    double last, accumulator;
    unsigned sampleIndex;
}
- (void)refreshScene:(NSNotification *)note;
- (void)pauseGame;
- (void)releaseMouse;
@end
@implementation GameView
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device {
    self = [super initWithFrame:frame device:device];
    if (!self)
        return nil;
    self.colorPixelFormat = outputFormat;
    self.autoResizeDrawable = NO;
    self.preferredFramesPerSecond = 60;
    self.framebufferOnly = YES;
    self.paused = NO;
    self.enableSetNeedsDisplay = NO;
    w.reset(stormRun);
    engine = std::make_unique<MetalEngine>(device, res());
    hud = [[Overlay alloc] initWithFrame:self.bounds];
    hud->world = &w;
    hud.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    hud.wantsLayer = YES;
    [self addSubview:hud];
    levels = std::make_shared<AudioState>();
    audio = sound(levels);
    last = CACurrentMediaTime();
    dirty = true;
    self.delegate = self;
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(refreshScene:)
                                                           name:NSWorkspaceScreensDidWakeNotification
                                                         object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(refreshScene:)
                                                           name:NSWorkspaceSessionDidBecomeActiveNotification
                                                         object:nil];
    [self resizeTarget];
    return self;
}
// A sleeping or covered CAMetalLayer may lose the last presented surface
// after the stationary renderer has gone idle. Restart camera samples only.
- (void)refreshScene:(NSNotification *)note {
    dirty = true;
}
- (void)resizeTarget {
    if (!hud || self.bounds.size.height < 1 || self.bounds.size.width < 1)
        return;
    double scale = double(FRAME_WIDTH) / self.bounds.size.width;
    scale = std::min(scale, double(FRAME_HEIGHT) / self.bounds.size.height);
    self.drawableSize =
        CGSizeMake(round(self.bounds.size.width * scale), round(self.bounds.size.height * scale));
    dirty = true;
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    [self resizeTarget];
}
- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {
    dirty = true;
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
    return YES;
}
- (void)capture {
    if (captured)
        return;
    captured = true;
    [NSCursor hide];
    CGAssociateMouseAndMouseCursorPosition(false);
}
- (void)releaseMouse {
    if (captured) {
        CGAssociateMouseAndMouseCursorPosition(true);
        [NSCursor unhide];
        captured = false;
    }
    memset(held, 0, sizeof held);
    mouse = rightMouse = shift = false;
    if (levels)
        levels->engine = levels->water = levels->fire = 0;
    w.beam.lit = false;
    dirty = true;
}
- (void)pauseGame {
    if (w.phase == Phase::Running)
        w.phase = Phase::Paused;
    [self releaseMouse];
}
- (void)start {
    if (w.phase == Phase::Cleared || w.phase == Phase::Impact)
        engine->reset();
    w.run();
    [self capture];
    dirty = true;
    last = CACurrentMediaTime();
    accumulator = 0;
}
- (void)restart:(int)index {
    [self releaseMouse];
    w.reset(index);
    engine->reset();
    [self start];
}
- (void)selectScenario {
    [self releaseMouse];
    w.reset(w.boat ? 0 : stormRun);
    engine->reset();
    dirty = true;
    hud.needsDisplay = YES;
}
- (void)keyDown:(NSEvent *)e {
    if (e.isARepeat || e.modifierFlags & NSEventModifierFlagCommand)
        return;
    auto k = e.keyCode;
    if (k == 53 || k == 35) {
        if (w.phase == Phase::Running)
            [self pauseGame];
        else
            [self start];
        return;
    }
    if (k == 11) {
        [self selectScenario];
        return;
    }
    if (k == 15) {
        [self restart:w.level()];
        return;
    }
    if (k == 14) {
        bool was = w.sandbox;
        [self restart:w.level()];
        w.sandbox = !was;
        return;
    }
    if (k == 34) {
        hud->info = !hud->info;
        dirty = true;
        return;
    }
    if (k == 46) {
        hud->muted = !hud->muted;
        dirty = true;
        return;
    }
    if (k == 3) {
        [self.window toggleFullScreen:nil];
        return;
    }
    if (w.phase != Phase::Running) {
        if (k == 36 || k == 49)
            [self start];
        return;
    }
    if (k < 128)
        held[k] = true;
}
- (void)keyUp:(NSEvent *)e {
    if (e.keyCode < 128)
        held[e.keyCode] = false;
}
- (void)flagsChanged:(NSEvent *)e {
    shift = (e.modifierFlags & NSEventModifierFlagShift) != 0;
    dirty = true;
}
- (void)mouseDown:(NSEvent *)e {
    if (w.phase != Phase::Running) {
        auto size = self.bounds.size;
        CGFloat s = std::clamp(std::min(size.width / 1200., size.height / 740.), .64, 1.8);
        auto point = [self convertPoint:e.locationInWindow fromView:nil];
        if (NSPointInRect(point,
                          NSMakeRect(size.width * .052 + 418 * s, size.height * .09, 224 * s, 42 * s))) {
            [self selectScenario];
            return;
        }
        if (NSPointInRect(point,
                          NSMakeRect(size.width * .052 + 212 * s, size.height * .09, 196 * s, 42 * s))) {
            bool was = w.sandbox;
            [self restart:w.level()];
            w.sandbox = !was;
        } else
            [self start];
        return;
    }
    mouse = true;
    dirty = true;
}
- (void)mouseUp:(NSEvent *)e {
    mouse = false;
    dirty = true;
}
- (void)rightMouseDown:(NSEvent *)e {
    rightMouse = true;
    dirty = true;
}
- (void)rightMouseUp:(NSEvent *)e {
    rightMouse = false;
    dirty = true;
}
- (void)mouseMoved:(NSEvent *)e {
    if (!captured)
        return;
    float sensitivity = (rightMouse || shift) ? .00145f : .0025f;
    w.beam.yaw += e.deltaX * sensitivity;
    w.beam.pitch = std::clamp(w.beam.pitch - float(e.deltaY) * sensitivity, -1.35f, 1.35f);
    w.beam.orient();
    dirty = true;
}
- (void)mouseDragged:(NSEvent *)e {
    [self mouseMoved:e];
}
- (void)rightMouseDragged:(NSEvent *)e {
    [self mouseMoved:e];
}
- (void)drawInMTKView:(MTKView *)view {
    if (!engine)
        return;
    double now = CACurrentMediaTime();
    accumulator = std::min(4. * tick, accumulator + std::min(.1, now - last));
    last = now;
    unsigned ticks = 0;
    if (w.phase == Phase::Running) {
        Input in{float(held[2] - held[0]), float(held[13] - held[1]), mouse || held[49], shift || rightMouse};
        dirty |= in.light || w.beam.lit != in.light || in.focus != w.beam.focused || in.strafe || in.walk;
        while (accumulator >= tick && w.phase == Phase::Running) {
            float yaw = float(held[124] - held[123]), tilt = float(held[126] - held[125]);
            dirty |= yaw != 0 || tilt != 0;
            w.beam.yaw += yaw * tick * (in.focus ? .45f : 1.05f);
            w.beam.pitch = std::clamp(w.beam.pitch + tilt * tick * (in.focus ? .45f : 1.05f), -1.35f, 1.35f);
            w.step(in);
            accumulator -= tick;
            ticks++;
        }
        if (w.phase != Phase::Running)
            [self releaseMouse];
        bool on = w.beam.lit && !hud->muted;
        levels->engine = on && !w.signaling() ? w.beam.rate(w.boat ? w.wheelhouse() : w.plane) : 0.f;
        levels->water = on ? .72f : 0.f;
        levels->fire = on && !w.boat ? w.beam.rate(fireBase + V{0, 1.7f, 0}) : 0.f;
    } else
        accumulator = 0;
    if (dirty)
        sampleIndex = 0;
    if (sampleIndex >= STILL_SAMPLES)
        return;
    auto drawable = self.currentDrawable;
    if (!drawable)
        return;
    try {
        hud->gpuMS = engine->render(w, sampleIndex ? 0 : ticks, drawable.texture, drawable, sampleIndex);
        ++sampleIndex;
        hud.needsDisplay = YES;
        dirty = false;
    } catch (const std::exception &err) {
        [self pauseGame];
        self.paused = YES;
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Renderer stopped";
        alert.informativeText = @(err.what());
        [alert runModal];
    }
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(strong) NSWindow *window;
@property(strong) GameView *game;
@end
@implementation AppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSMenu *menu = [NSMenu new], *appMenu = [NSMenu new];
    NSMenuItem *item = [menu addItemWithTitle:@"Timelapse" action:nil keyEquivalent:@""];
    [menu setSubmenu:appMenu forItem:item];
    [appMenu addItemWithTitle:@"Quit Timelapse" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = menu;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat width = std::min({1440., screen.size.width * .92, screen.size.height * 1.39});
    NSRect frame = NSMakeRect(0, 0, width, width * .625);
    self.window =
        [[NSWindow alloc] initWithContentRect:frame
                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                      backing:NSBackingStoreBuffered
                                        defer:NO];
    self.window.title = @"Timelapse";
    self.window.contentMinSize = NSMakeSize(780, 500);
    self.window.acceptsMouseMovedEvents = YES;
    self.window.delegate = self;
    self.window.releasedWhenClosed = NO;
    try {
        self.game = [[GameView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    } catch (const std::exception &e) {
        NSLog(@"%s", e.what());
        NSAlert *a = [NSAlert new];
        a.messageText = @"Could not start Timelapse";
        a.informativeText = @(e.what());
        [a runModal];
        [NSApp terminate:nil];
        return;
    }
    self.window.contentView = self.game;
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.game];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)windowDidBecomeKey:(NSNotification *)note {
    [self.game refreshScene:note];
}
- (void)windowDidChangeOcclusionState:(NSNotification *)note {
    if (self.window.occlusionState & NSWindowOcclusionStateVisible)
        [self.game refreshScene:note];
}
- (void)windowDidResignKey:(NSNotification *)note {
    [self.game pauseGame];
}
- (void)applicationWillTerminate:(NSNotification *)note {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self.game];
    [self.game releaseMouse];
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return YES;
}
@end
int main(int argc, const char **argv) {
    @autoreleasepool {
        bool stress = argc > 1 && !strcmp(argv[1], "--stress");
        if (stress || (argc > 1 && !strcmp(argv[1], "--verify"))) {
            try {
                auto device = MTLCreateSystemDefaultDevice();
                printf("Metal device %s, raytracing=%d\n", device.name.UTF8String, device.supportsRaytracing);
                tl::MetalEngine renderer(device, res());
                NSString *output = argc > 2 ? @(argv[2]) : @".";
                [NSFileManager.defaultManager createDirectoryAtPath:output
                                        withIntermediateDirectories:YES
                                                         attributes:nil
                                                              error:nil];
                tl::verify(renderer, output, stress);
                return 0;
            } catch (const std::exception &e) {
                fprintf(stderr, "FAIL %s\n", e.what());
                return 1;
            }
        }
        NSApplication *app = NSApplication.sharedApplication;
        AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
}
