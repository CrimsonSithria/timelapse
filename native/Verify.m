#import "Audio.h"
#import "Renderer.h"
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>
#include <stdlib.h>

static void check(bool ok, const char *reason) {
    if (!ok)
        @throw [NSException exceptionWithName:@"Verification" reason:@(reason) userInfo:nil];
}
static void save(Tex target, NSString *path, World *hud) {
    NSUInteger w = target.width, h = target.height;
    NSBitmapImageRep *img = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                                    pixelsWide:w
                                                                    pixelsHigh:h
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:w * 4
                                                                  bitsPerPixel:32];
    unsigned char *p = img.bitmapData;
    [target getBytes:p bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    if (hud)
        drawGameHUD(hud, p, w, h);
    int low = 255, high = 0;
    for (size_t i = 0; i < w * h; i++) {
        unsigned char tmp = p[i * 4];
        p[i * 4] = p[i * 4 + 2];
        p[i * 4 + 2] = tmp;
        p[i * 4 + 3] = 255;
        low = MIN(low, (int)p[i * 4]);
        high = MAX(high, (int)p[i * 4]);
    }
    check(high - low > 100, "Render target has no contrast");
    NSData *data = [img representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    check([data writeToFile:path atomically:YES], "Could not write screenshot");
}
static void follow(World *w) {
    aim(&w->beam, objective(w));
    stepGame(w, (Input){.light = true, .focus = w->task == Recover && w->sector >= 2});
}
static void gameChecks(void) {
    World w;
    resetGame(&w);
    check(w.phase == Ready && w.remaining == 900, "Wrong shift length");
    beginGame(&w);
    aim(&w.beam, beacon);
    for (int i = 0; i < 73; i++)
        follow(&w);
    pauseGame(&w);
    World paused = w;
    for (int i = 0; i < 600; i++)
        follow(&w);
    check(w.ticks == paused.ticks && w.charge == paused.charge && !w.beam.lit, "Pause lost time");
    beginGame(&w);
    for (int i = 0; i < 65 * HZ; i++)
        stepGame(&w, (Input){0});
    check(w.missed == 1 && w.late && w.charge == paused.charge,
          "Darkness advanced the mission or missed deadline");
    while (!w.rescues && w.ticks < 120 * HZ)
        follow(&w);
    check(w.saved == 2 && w.score == 200 && w.streak == 0, "Late rescue failed");
    resetGame(&w);
    beginGame(&w);
    unsigned tasks = 0, sectors = 0, blocked = 0;
    for (int i = 0; i < SHIFT_TICKS; i++) {
        check(w.phase == Running && w.ticks == (unsigned)i, "Premature ending");
        tasks |= 1u << w.task;
        sectors |= 1u << w.sector;
        if (w.task == Recover && w.sector >= 2 && !blocked) {
            float before = w.progress;
            aim(&w.beam, objective(&w));
            stepGame(&w, (Input){.light = 1});
            check(w.progress == before, "Focus requirement failed");
            blocked++;
        } else
            follow(&w);
        check(isfinite(simd_length(w.boat) + w.bank + w.progress), "Invalid navigation");
    }
    check(w.phase == Complete && w.remaining == 0 && w.ticks == 108000 && tasks == 127 && sectors == 31 &&
              blocked,
          "Incomplete timeline");
    check(w.saved >= QUOTA && w.streak && w.score > w.saved * 100, "Quota unreachable or bonus missing");
    fprintf(stderr, "Full simulated shift: %u ticks, %u sectors, %u calls, %u saved, %u pts, %u late\n",
            w.ticks, w.sector + 1, w.rescues, w.saved, w.score, w.missed);
    beginGame(&w);
    check(!w.saved && !w.ticks && w.phase == Running, "Replay failed");
    resetGame(&w);
    beginGame(&w);
    for (int i = 0; i < SHIFT_TICKS; i++)
        stepGame(&w, (Input){0});
    check(w.phase == Complete && !w.saved && !w.rescues, "Failed shift should end empty");
}
static int byDuration(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
static void still(Renderer *r, World *w, Tex out, NSString *dir, NSString *name) {
    for (unsigned i = 0; i < STILL_SAMPLES; i++)
        [r render:w ticks:0 target:out drawable:nil sample:i];
    save(out, [dir stringByAppendingPathComponent:name], NULL);
}
static float ease(float v) {
    v = sat(v);
    return v * v * (3 - 2 * v);
}
static void audioChecks(void) {
    AudioState *s = loadAudio();
    World w;
    resetGame(&w);
    beginGame(&w);
    float l[2048], r[2048];
    double energy = 0;
    for (int i = 0; i < 360; i++) {
        w.beam.lit = true;
        w.task = Outbound;
        w.rate = 1;
        audioEvent(s, &w, false, Outbound, 0);
        mixAudio(s, l, r, 2048);
        for (int j = 0; j < 2048; j++)
            energy += l[j] * l[j] + r[j] * r[j];
    }
    check(energy > 1 && isfinite(energy), "Silent audio loops");
    pauseGame(&w);
    audioEvent(s, &w, false, w.task, 0);
    for (int i = 0; i < 20; i++)
        mixAudio(s, l, r, 2048);
    for (int j = 0; j < 2048; j++)
        check(l[j] == 0 && r[j] == 0, "Pause failed to fade to silence");
}
static void preview(Renderer *r, Tex out, NSString *dir) {
    FILE *mix = fopen([dir stringByAppendingPathComponent:@"mix.f32"].fileSystemRepresentation, "wb");
    check(mix != NULL, "Missing sound output");
    AudioState *soundtrack = loadAudio();
    World w;
    resetGame(&w);
    beginGame(&w);
    NSMutableData *bytes = [NSMutableData dataWithLength:out.width * out.height * 4];
    int finish = -1;
    for (int i = -60; i < 44 * 30; i++)
        @autoreleasepool {
            if (i < 0)
                w.phase = Ready;
            if (i == 0)
                beginGame(&w);
            Objective previous = w.task;
            unsigned score = w.score;
            V goal = objective(&w);
            Beam b = w.beam;
            aim(&b, goal);
            float speed = ease((float)i / 48.f) * .17f;
            w.beam.yaw += (b.yaw - w.beam.yaw) * speed;
            w.beam.pitch += (b.pitch - w.beam.pitch) * speed;
            for (int k = 0; k < 4; k++)
                stepGame(&w, (Input){.light = i >= 37, .focus = w.task == Recover});
            audioEvent(soundtrack, &w, finish >= 0 && i > finish - 10, previous, score);
            float l[1600], rgt[1600], stereo[3200];
            mixAudio(soundtrack, l, rgt, 1600);
            for (int j = 0; j < 1600; j++) {
                stereo[2 * j] = l[j];
                stereo[2 * j + 1] = rgt[j];
            }
            check(fwrite(stereo, sizeof stereo, 1, mix) == 1, "Recording sound failed");
            if (i >= 0 || i < -60 + STILL_SAMPLES)
                [r render:&w
                       ticks:i < 0 ? 0 : 4
                      target:out
                    drawable:nil
                      sample:i < 0 ? (unsigned)(i + 60) : 0];
            [out getBytes:bytes.mutableBytes
                bytesPerRow:out.width * 4
                 fromRegion:MTLRegionMake2D(0, 0, out.width, out.height)
                mipmapLevel:0];
            drawGameHUD(&w, bytes.mutableBytes, out.width, out.height);
            check(fwrite(bytes.bytes, 1, bytes.length, stdout) == bytes.length, "Clip write failed");
            if (w.saved && finish < 0)
                finish = i + 60;
            if (finish >= 0 && i >= finish)
                break;
            if (i % 120 == 0)
                fprintf(stderr, "Preview frame %d, %s, %u saved\n", i, instruction(&w), w.saved);
        }
    fclose(mix);
    check(w.saved == 2, "Preview missed first rescue");
}
int verifyGame(Renderer *r, NSString *dir, bool stress, bool clip) {
    gameChecks();
    audioChecks();
    Tex target = [r offscreen:FRAME_WIDTH height:FRAME_HEIGHT];
    if (clip) {
        preview(r, target, dir);
        return 0;
    }
    World w;
    resetGame(&w);
    beginGame(&w);
    still(r, &w, target, dir, @"storm.png");
    World menu = w;
    menu.phase = Ready;
    save(target, [dir stringByAppendingPathComponent:@"menu.png"], &menu);
    save(target, [dir stringByAppendingPathComponent:@"play.png"], &w);
    NSData *initial = [r sampleDrops];
    check([r gridMatchesRebuild], "Bad initial grid");
    for (int k = 0; k < 4; k++)
        stepGame(&w, (Input){0});
    [r render:&w ticks:4 target:target drawable:nil sample:0];
    check([initial isEqualToData:[r sampleDrops]], "Dark water moved");
    fprintf(stderr, "Mesh %lu triangles, %d water particles\n", (unsigned long)r.triangleCount,
            WATER_PARTICLES);
    double times[300];
    int frames = stress ? 300 : 48;
    for (int i = 0; i < frames; i++)
        @autoreleasepool {
            if (i < frames / 2) {
                aim(&w.beam, wheelhouse(&w));
                for (int k = 0; k < 4; k++)
                    stepGame(&w, (Input){.light = 1});
            } else
                for (int k = 0; k < 4; k++)
                    follow(&w);
            times[i] = [r render:&w ticks:4 target:target drawable:nil sample:0];
            if (i == frames / 2 - 1)
                save(target, [dir stringByAppendingPathComponent:@"spray.png"], NULL);
            if (i == 0) {
                const F *a = initial.bytes;
                NSData *sample = [r sampleDrops];
                const F *b = sample.bytes;
                int moved = 0, frozen = 0;
                for (size_t k = 0; k < sample.length / sizeof(F); k += 2) {
                    if (memcmp(a + k, b + k, 2 * sizeof(F)))
                        moved++;
                    else
                        frozen++;
                }
                check(moved > 0 && frozen > 0, "Local fluid motion failed");
                fprintf(stderr, "Beam sample: %d moved / %d frozen\n", moved, frozen);
            }
        }
    qsort(times, frames, sizeof(double), byDuration);
    fprintf(stderr, "%d offscreen frames @ %dx%d 4 GPU ticks: p50 %.2f ms p95 %.2f ms\n", frames, FRAME_WIDTH,
            FRAME_HEIGHT, times[frames / 2], times[(int)(frames * .95)]);
    check([r gridMatchesRebuild], "Water grid differs from independent rebuild");
    while (w.task != Recover && w.ticks < 60 * HZ)
        follow(&w);
    check(w.task == Recover, "No reachable raft");
    for (int i = 0; i < 225; i++)
        follow(&w);
    aim(&w.beam, w.raft + (V){0, 1, 0});
    w.beam.lit = false;
    still(r, &w, target, dir, @"raft.png");
    w.beam.zoom = 1;
    still(r, &w, target, dir, @"line.png");
    w.beam.zoom = 0;
    while (w.task != Deliver && w.ticks < 80 * HZ)
        follow(&w);
    check(w.task == Deliver, "No pier handoff");
    aim(&w.beam, w.station);
    still(r, &w, target, dir, @"pier.png");
    while (!w.saved && w.ticks < 100 * HZ)
        follow(&w);
    check(w.saved == 2, "Missing rescued passengers");
    aim(&w.beam, wheelhouse(&w));
    w.beam.lit = false;
    still(r, &w, target, dir, @"rescue.png");
    while (w.phase == Running && w.task != Crest)
        follow(&w);
    check(w.task == Crest, "No breaking wave challenge");
    aim(&w.beam, objective(&w));
    [r render:&w ticks:0 target:target drawable:nil sample:0];
    for (int i = 0; i < 47; i++)
        @autoreleasepool {
            for (int j = 0; j < 4; j++)
                follow(&w);
            [r render:&w ticks:4 target:target drawable:nil sample:0];
        }
    save(target, [dir stringByAppendingPathComponent:@"crest.png"], &w);
    check([r gridMatchesRebuild], "Breaking lip grid mismatch");
    while (w.phase == Running)
        follow(&w);
    aim(&w.beam, wheelhouse(&w));
    still(r, &w, target, dir, @"dawn.png");
    save(target, [dir stringByAppendingPathComponent:@"complete.png"], &w);
    resetGame(&w);
    [r reset];
    [r render:&w ticks:0 target:target drawable:nil sample:0];
    check([initial isEqualToData:[r sampleDrops]], "Replay did not reset the water");
    [r drain];
    fprintf(stderr, "PASS\n");
    return 0;
}
