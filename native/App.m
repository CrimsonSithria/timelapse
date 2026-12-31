#import "Renderer.h"
#import <QuartzCore/QuartzCore.h>
#import "Audio.h"
#include <stdio.h>
#include <string.h>
NSString *res() {
    return NSBundle.mainBundle.resourcePath;
}
NSColor *ink(float r, float g, float b, float a) {
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
}
NSColor *gold() {
    return ink(1, .755, .264, 1);
}
void rect(NSRect r, NSColor *c) {
    [c setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
}
void text(NSString *s, CGFloat x, CGFloat y, CGFloat size, NSColor *color, BOOL title, BOOL centered) {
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

@interface Overlay : NSView {
  @public
    World *world;
    double gpuMS, fps;
    unsigned record;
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
- (void)drawRect:(NSRect)dirtyRect {
    if (!world)
        return;
    const World *w = world;
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    CGFloat s = clampf(fmin(width / 1200., height / 740.), .59, 2);
    CGFloat x = width * .048, y = height * .088;
    NSColor *white = NSColor.whiteColor, *soft = ink(.83, .91, .94, 1), *warm = gold(),
            *aqua = ink(.37, .96, .86, 1);
    NSColor *clear = ink(.01, .04, .06, 0), *navy = ink(.005, .03, .055, .94);
    NSString *clock =
        [NSString stringWithFormat:@"%02d:%02d", (int)ceil(w->remaining) / 60, (int)ceil(w->remaining) % 60];
    if (w->phase != Running) {
        NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:navy endingColor:clear];
        [gradient drawInRect:NSMakeRect(0, 0, width, height * .53) angle:90];
        band(x, height - 62 * s, 1.24 * s);
        text(@"TIMELAPSE", x + 52 * s, height - 69 * s, 27 * s, white, YES, NO);
        NSString *best =
            record ? [NSString stringWithFormat:@"BEST   %05u", record] : @"NORTH COAST   /   01";
        text(best, width - x - 152 * s, height - 59 * s, 12 * s, soft, NO, NO);
        NSString *label = @"COASTAL RESCUE     /     15 MINUTE SHIFT";
        NSString *title = @"STORM RUN", *action = @"START SHIFT";
        NSString *detail = @"Bring 24 people home. Time moves where you shine your flashlight.";
        NSString *controls = @"RETURN   Start      F   Full screen      M   Sound";
        if (w->phase == Paused) {
            label = [NSString stringWithFormat:@"%@ REMAINING     /     %u SAVED     /     %05u PTS", clock,
                                               w->saved, w->score];
            title = @"PAUSED";
            action = @"RESUME";
            detail = @"Hold the beam on each marker. Use Shift to zoom and focus on the raft.";
            controls = @"ESC   Resume      R   Restart      M   Sound      I   Stats";
        } else if (w->phase == Complete) {
            title = w->saved >= QUOTA ? @"TARGET MET" : @"SHIFT OVER";
            label = [NSString stringWithFormat:@"RESCUE REPORT    /    %05u PTS", w->score];
            detail =
                [NSString stringWithFormat:
                              @"%u saved     /     Target %d     /     %u trips     /     %u missed bonuses",
                              w->saved, QUOTA, w->rescues, w->missed];
            controls = @"RETURN   New shift      M   Sound";
            action = @"PLAY AGAIN";
        }
        band(x, y + 179 * s, s);
        text(label, x + 44 * s, y + 177 * s, 13 * s, warm, NO, NO);
        text(title, x - 3 * s, y + 76 * s, 89 * s, white, YES, NO);
        text(detail, x, y + 59 * s, 15 * s, soft, NO, NO);
        rect(NSMakeRect(x, y, 192 * s, 43 * s), warm);
        text(action, x + 94 * s, y + 10 * s, 17 * s, ink(.02, .06, .09, 1), YES, YES);
        text(controls, x + 220 * s, y + 13 * s, 13 * s, white, NO, NO);
    } else {
        NSGradient *shade = [[NSGradient alloc] initWithStartingColor:ink(.004, .027, .05, .81)
                                                          endingColor:clear];
        [shade drawInRect:NSMakeRect(0, height - 183 * s, width, 183 * s) angle:270];
        [shade drawInRect:NSMakeRect(0, 0, width, 97 * s) angle:90];
        const Beam *b = &w->beam;
        band(x, height - 51 * s, s);
        NSString *watch =
            [NSString stringWithFormat:@"0%u / 05    %@", w->sector + 1, [@(sectorName(w)) uppercaseString]];
        text(watch, x + 42 * s, height - 52 * s, 13 * s, warm, NO, NO);
        text([@(instruction(w)) uppercaseString], x, height - 96 * s, 34 * s, white, YES, NO);
        rect(NSMakeRect(x, height - 105 * s, 262 * s, 3 * s), ink(.85, .94, 1, .32));
        rect(NSMakeRect(x, height - 105 * s, 262 * s * w->progress, 3 * s), warm);
        unsigned bonus = w->late ? 0 : (w->deadline - w->ticks + HZ - 1) / HZ;
        NSString *passengers = [NSString
            stringWithFormat:@"%u %@   /   %@", w->passengers, w->aboard ? @"ABOARD" : @"WAITING",
                             w->late ? @"BONUS EXPIRED" : [NSString stringWithFormat:@"BONUS  %02us", bonus]];
        text(passengers, x, height - 132 * s, 12 * s, soft, NO, NO);
        CGFloat rx = width - x - 67 * s;
        text(@"SHIFT", rx, height - 52 * s, 12 * s, warm, NO, YES);
        text(clock, rx, height - 96 * s, 35 * s, w->remaining < 60 ? warm : white, YES, YES);
        rect(NSMakeRect(rx - 76 * s, height - 93 * s, s, 53 * s), ink(.84, .96, 1, .43));
        text(@"SAVED", rx - 150 * s, height - 52 * s, 12 * s, warm, NO, YES);
        text([NSString stringWithFormat:@"%02u / %d", w->saved, QUOTA], rx - 150 * s, height - 96 * s, 35 * s,
             w->saved >= QUOTA ? aqua : white, YES, YES);
        text([NSString stringWithFormat:@"%05u PTS     /     %02u STREAK", w->score, w->streak], rx - 73 * s,
             height - 121 * s, 12 * s, soft, NO, YES);
        V delta = objective(w) - b->eye;
        float z = simd_dot(delta, b->forward);
        float focal = .5f * height / viewScale(b);
        float dx = simd_dot(delta, b->right), dy = simd_dot(delta, b->up);
        if (z <= .01f) {
            dx = copysignf(1, dx);
            dy *= .05f;
        }
        float tx = width * .5f + dx * focal / fmaxf(.01f, z), ty = height * .5f + dy * focal / fmaxf(.01f, z);
        float px = clampf(tx, 60 * s, width - 60 * s), py = clampf(ty, 96 * s, height - 169 * s);
        BOOL off = fabsf(px - tx) > .5f || fabsf(py - ty) > .5f;
        BOOL locked = w->rate > .06f;
        if ((!locked || w->task == Crest) && hypotf(tx - width * .5f, ty - height * .5f) > 26 * s) {
            NSString *tag = @(targetName(w));
            if (off)
                tag = tx < px   ? [NSString stringWithFormat:@"‹  %@", tag]
                      : tx > px ? [NSString stringWithFormat:@"%@  ›", tag]
                      : ty > py ? @"↑"
                                : @"↓";
            text(tag, px, py + 15 * s, 12 * s, white, NO, YES);
            NSBezierPath *p = [NSBezierPath bezierPath];
            [p moveToPoint:NSMakePoint(px, py - 9 * s)];
            [p relativeLineToPoint:NSMakePoint(9 * s, 9 * s)];
            [p relativeLineToPoint:NSMakePoint(-9 * s, 9 * s)];
            [p relativeLineToPoint:NSMakePoint(-9 * s, -9 * s)];
            [p closePath];
            [warm setStroke];
            p.lineWidth = 2 * s;
            [p stroke];
        }
        CGFloat radius = (b->focused ? 11 : 17) * s;
        NSPoint center = NSMakePoint(width * .5, height * .5);
        NSBezierPath *ring =
            [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - radius, center.y - radius,
                                                              2 * radius, 2 * radius)];
        [ink(.01, .04, .06, .53) setStroke];
        ring.lineWidth = 3 * s;
        [ring stroke];
        [(b->lit ? warm : white) setStroke];
        ring.lineWidth = 1.35 * s;
        [ring stroke];
        rect(NSMakeRect(center.x - s, center.y - s, 2 * s, 2 * s), white);
        if (locked) {
            NSBezierPath *arc = [NSBezierPath bezierPath];
            [arc appendBezierPathWithArcWithCenter:center
                                            radius:radius + 5 * s
                                        startAngle:90
                                          endAngle:90 - w->progress * 360
                                         clockwise:YES];
            [aqua setStroke];
            arc.lineWidth = 2.8 * s;
            [arc stroke];
        }
        if (w->task == Crest)
            text(@"SWEEP THE BEAM WITH THE FALLING LIP", center.x, 74 * s, 13 * s, warm, NO, YES);
        else if (w->task == Recover && w->sector >= 2 && !b->focused)
            text(@"HOLD SHIFT TO FOCUS", center.x, center.y - 71 * s, 14 * s, warm, NO, YES);
        else if (w->rescues && (w->task == Signal || w->task == Search) && w->ticks - w->eventTick < 3 * HZ)
            text(@"DELIVERY COMPLETE", center.x, height - 73 * s, 16 * s, aqua, NO, YES);
        else if (w->task == Signal && !w->rescues && !b->lit)
            text(@"AIM AT THE BUOY   /   HOLD CLICK", center.x, center.y - 68 * s, 13 * s, warm, NO, YES);
        text(@"WASD   Move      HOLD CLICK   Shine      SHIFT   Focus      ESC   Pause", x, 32 * s, 13 * s,
             white, NO, NO);
    }
    if (muted)
        text(@"MUTED", width - x - 46 * s, 32 * s, 12 * s, warm, NO, NO);
    if (info)
        text([NSString stringWithFormat:@"%.0f FPS   /   GPU %.1f MS   /   METAL RT", fps, gpuMS], x, 59 * s,
             11 * s, soft, NO, NO);
}
@end
// The recorder and live app use the same overlay, font sizes and projections.
void drawGameHUD(World *w, void *bgra, size_t width, size_t height) {
    [NSApplication sharedApplication];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(bgra, width, height, 8, width * 4, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    if (!ctx)
        @throw [NSException exceptionWithName:@"Capture" reason:@"Cannot allocate HUD context" userInfo:nil];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO];
    Overlay *overlay = [[Overlay alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    overlay->world = w;
    [overlay drawRect:overlay.bounds];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
}
@interface GameView : MTKView <MTKViewDelegate> {
    Renderer *engine;
    AudioState *levels;
    AVAudioEngine *audio;
    World w;
    Overlay *hud;
    bool held[128], mouse, rightMouse, shift, captured, dirty;
    double last, accumulator, reportTime;
    unsigned frames;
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
    resetGame(&w);
    engine = [[Renderer alloc] initWithDevice:device resources:res()];
    hud = [[Overlay alloc] initWithFrame:self.bounds];
    hud->world = &w;
    hud->record = (unsigned)[NSUserDefaults.standardUserDefaults integerForKey:@"StormRunBest"];
    hud.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    hud.wantsLayer = YES;
    [self addSubview:hud];
    levels = loadAudio();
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
    double scale = (double)FRAME_WIDTH / self.bounds.size.width;
    scale = fmin(scale, (double)FRAME_HEIGHT / self.bounds.size.height);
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
    silenceAudio(levels);
    w.beam.lit = false;
    dirty = true;
}

- (void)pauseGame {
    pauseGame(&w);
    [self releaseMouse];
}
- (void)start {
    if (w.phase == Complete)
        [engine reset];
    beginGame(&w);
    [self capture];
    dirty = YES;
    frames = 0;
    reportTime = last = CACurrentMediaTime();
    accumulator = 0;
}
- (void)keyDown:(NSEvent *)e {
    if (e.isARepeat || (e.modifierFlags & NSEventModifierFlagCommand))
        return;
    unsigned k = e.keyCode;
    if (k == 53 || k == 35) {
        if (w.phase == Running)
            [self pauseGame];
        else if (w.phase == Paused)
            [self start];
        return;
    }
    if (k == 15 && w.phase == Paused) {
        resetGame(&w);
        [engine reset];
        [self start];
        return;
    }
    if (k == 34) {
        hud->info = !hud->info;
        dirty = true;
        return;
    }
    if (k == 46) {
        hud->muted = !hud->muted;
        if (hud->muted)
            silenceAudio(levels);
        dirty = true;
        return;
    }
    if (k == 3) {
        [self.window toggleFullScreen:nil];
        return;
    }
    if (w.phase != Running) {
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
    if (w.phase != Running) {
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
    w.beam.pitch = clampf(w.beam.pitch - (float)e.deltaY * sensitivity, -1.35f, 1.35f);
    orient(&w.beam);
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
    if (w.phase == Running)
        accumulator += (now - last) * HZ;
    last = now;
    unsigned ticks = 0;
    if (w.phase == Running) {
        Input in = {.strafe = held[2] - held[0],
                    .walk = held[13] - held[1],
                    .yaw = held[124] - held[123],
                    .pitch = held[126] - held[125],
                    .light = mouse || held[49],
                    .focus = shift || rightMouse};
        dirty |= in.light || w.beam.lit != in.light || w.beam.focused != in.focus || in.strafe || in.walk ||
                 in.yaw || in.pitch || fabsf(w.beam.zoom - (in.focus ? 1.f : 0.f)) > .001f;
        Objective previous = w.task;
        unsigned oldScore = w.score;
        while (accumulator >= 1 && w.phase == Running) {
            stepGame(&w, in);
            accumulator -= 1;
            ticks++;
        }
        if (w.phase == Complete) {
            [self releaseMouse];
            if (w.score > hud->record) {
                hud->record = w.score;
                [NSUserDefaults.standardUserDefaults setInteger:w.score forKey:@"StormRunBest"];
            }
        }
        audioEvent(levels, &w, hud->muted, previous, oldScore);
        if (now - reportTime >= .5) {
            if (frames)
                hud->fps = frames / (now - reportTime);
            frames = 0;
            reportTime = now;
        }
        if (dirty || w.ticks / HZ != (w.ticks - ticks) / HZ)
            hud.needsDisplay = YES;
    }
    if (dirty)
        sampleIndex = 0;
    if (sampleIndex >= STILL_SAMPLES)
        return;
    id<CAMetalDrawable> drawable = self.currentDrawable;
    if (!drawable)
        return;
    @try {
        hud->gpuMS = [engine render:&w
                              ticks:sampleIndex ? 0 : MIN(ticks, MAX_GPU_TICKS)
                             target:drawable.texture
                           drawable:drawable
                             sample:sampleIndex];
        frames++;
        sampleIndex++;
        hud.needsDisplay = YES;
        dirty = false;
    } @catch (NSException *err) {
        [self pauseGame];
        self.paused = YES;
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Renderer stopped";
        alert.informativeText = err.reason;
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
    NSMenuItem *item = [menu addItemWithTitle:@"Timelapse" action:NULL keyEquivalent:@""];
    [menu setSubmenu:appMenu forItem:item];
    [appMenu addItemWithTitle:@"Quit Timelapse" action:@selector(terminate:) keyEquivalent:@"q"];
    NSApp.mainMenu = menu;
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    CGFloat width = fmin(1440., fmin(screen.size.width * .92, screen.size.height * 1.39));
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
    @try {
        self.game = [[GameView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice()];
    } @catch (NSException *e) {
        NSLog(@"%@", e.reason);
        NSAlert *a = [NSAlert new];
        a.messageText = @"Could not start Timelapse";
        a.informativeText = e.reason;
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
        bool clip = argc > 1 && !strcmp(argv[1], "--preview");
        if (clip || stress || (argc > 1 && !strcmp(argv[1], "--verify"))) {
            @try {
                id<MTLDevice> device = MTLCreateSystemDefaultDevice();
                fprintf(stderr, "Metal device %s, raytracing=%d\n", device.name.UTF8String,
                        device.supportsRaytracing);
                Renderer *r = [[Renderer alloc] initWithDevice:device resources:res()];
                NSString *dir = argc > 2 ? @(argv[2]) : @".";
                [NSFileManager.defaultManager createDirectoryAtPath:dir
                                        withIntermediateDirectories:YES
                                                         attributes:nil
                                                              error:NULL];
                return verifyGame(r, dir, stress, clip);
            } @catch (NSException *e) {
                fprintf(stderr, "FAIL %s\n", e.reason.UTF8String);
                return 1;
            }
        }
        NSApplication *app = NSApplication.sharedApplication;
        AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
}
