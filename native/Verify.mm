#include "MetalEngine.hpp"
#include <chrono>
#include <numeric>
#include <stdexcept>
#include <cstdio>
#include <cstring>
namespace tl {
static void check(bool condition, const char *message) {
    if (!condition)
        throw std::runtime_error(message);
}
static std::vector<uint32_t> pixels(Tex target) {
    std::vector<uint32_t> data(target.width * target.height);
    [target getBytes:data.data()
         bytesPerRow:target.width * 4
          fromRegion:MTLRegionMake2D(0, 0, target.width, target.height)
         mipmapLevel:0];
    return data;
}
static void save(Tex target, NSString *path) {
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
    auto p = img.bitmapData;
    [target getBytes:p bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    int low = 255, high = 0;
    for (size_t i = 0; i < w * h; i++) {
        std::swap(p[i * 4], p[i * 4 + 2]);
        p[i * 4 + 3] = 255;
        low = std::min(low, int(p[i * 4]));
        high = std::max(high, int(p[i * 4]));
    }
    check(high - low > 100, "Render target has no contrast");
    NSData *data = [img representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    check([data writeToFile:path atomically:YES], "Could not write screenshot");
}
static void gameChecks() {
    for (int i = 0; i < 3; i++) {
        World w;
        w.reset(i);
        w.run();
        for (int j = 0; j < 1900 && w.phase == Phase::Running; j++) {
            w.beam.aim(w.target());
            w.step({0, 0, true, true});
        }
        check(w.phase == Phase::Cleared, "Mission failed");
    }
    World w;
    w.reset(1);
    w.run();
    for (int i = 0; i < 650; i++) {
        w.beam.aim(w.plane);
        w.step({0, 0, true, true});
    }
    check(w.phase == Phase::Impact, "Crane did not stop the plane");
    w.run();
    check(w.flight == 0 && w.phase == Phase::Running, "Retry failed");
    for (int i = 0; i < 222; i++)
        w.step({0, -1, false, false});
    check(*std::max_element(w.dents.begin(), w.dents.end()) > 0, "Sand was not deformed");
    auto old = w.debris[0].p;
    w.beam.aim(old);
    for (int i = 0; i < 18; i++)
        w.step({0, 0, true, true});
    check(simd_length(w.debris[0].p - old) > .02f, "Debris failed to move");
    auto frozen = w.debris[0].p;
    w.step({});
    check(simd_length(w.debris[0].p - frozen) == 0, "Debris moved in darkness");
    w.reset(stormRun);
    w.run();
    w.beam.aim(w.wheelhouse());
    for (int i = 0; i < 60; ++i)
        w.step({0, 0, true, true});
    check(w.flight == 0 && w.charge == 0, "Launch left before channel opened");
    for (int i = 0; i < 1320 && w.phase == Phase::Running; ++i) {
        w.beam.aim(w.target());
        w.step({0, 0, true, true});
    }
    check(w.phase == Phase::Cleared && w.charge == 1, "Storm Run failed");
    w.run();
    check(w.boat && !w.charge && !w.flight, "Storm Run reset failed");
    puts("CPU PASS: buoy interlock, launch clearance and replay");
    puts("CPU PASS: three rescues, collision, retry, sand, rigid body and freeze");
}
// Sample the actual solver before and after a light sweep. The fourth
// position component marks sheet (<1), spray and Otter ejecta (>=2).
static void checkImpact(MetalEngine &renderer, Tex target, NSString *dir) {
    World w;
    w.reset(0);
    w.run();
    renderer.reset();
    renderer.render(w, 0, target);
    auto seed = renderer.sampleDrops();
    for (unsigned i = 0; i < 18; ++i) {
        @autoreleasepool {
            w.beam.aim(w.plane + V{-1.96f, 1.04f, .22f});
            for (int k = 0; k < 4; ++k)
                w.step({0, 0, true, false});
            renderer.render(w, 4, target);
        }
    }
    auto hit = renderer.sampleDrops();
    unsigned impacts = 0, breakup = 0, fromSheet = 0, slow = 0, fast = 0;
    for (size_t i = 0; i < hit.size(); i += 2) {
        check(std::isfinite(simd_length(hit[i])) && std::isfinite(simd_length(hit[i + 1])),
              "Invalid water state after impact");
        impacts += seed[i].w < 2 && hit[i].w >= 2;
        breakup += seed[i].w < 1 && hit[i].w >= 1;
        fromSheet += seed[i].w < 1 && hit[i].w >= 2;
        float age = hit[i + 1].w;
        slow += age > .002f && age < .16f;
        fast += age > .26f;
    }
    printf("Otter: %u new impact spray particles, %u sheet separations in %zu samples, %.3f s of flight\n",
           impacts, breakup, hit.size() / 2, w.flight);
    printf("Direct sheet-to-aircraft spray %u, slow water %u, fast water %u\n", fromSheet, slow, fast);
    check(w.flight > .02f && impacts > 18, "Moving aircraft did not produce spray");
    check(breakup > 10 && fromSheet > 8, "The liquid sheet missed the aircraft");
    check(slow > 10 && fast > 10, "Water did not advance at different rates");
    check(renderer.gridMatchesRebuild(), "Phase transfer lost particles at the wing");
    w.step({});
    w.beam.aim(w.plane + V{-.91f, .18f, 0});
    renderer.render(w, 4, target);
    auto frozen = renderer.sampleDrops();
    check(!memcmp(frozen.data(), hit.data(), hit.size() * sizeof(F)), "Spray moved after releasing beam");
    for (unsigned i = 1; i < STILL_SAMPLES; ++i)
        @autoreleasepool {
            renderer.render(w, 0, target, nil, i);
        }
    save(target, [dir stringByAppendingPathComponent:@"impact.png"]);
}
static void checkLaunch(MetalEngine &renderer, Tex target, NSString *dir) {
    World w;
    w.reset(stormRun);
    w.run();
    renderer.reset();
    for (unsigned i = 0; i < STILL_SAMPLES; ++i)
        @autoreleasepool {
            renderer.render(w, 0, target, nil, i);
        }
    save(target, [dir stringByAppendingPathComponent:@"storm.png"]);
    auto before = renderer.sampleDrops();
    w.beam.aim(beacon);
    for (int i = 0; i < 36; ++i)
        @autoreleasepool {
            for (int j = 0; j < 4; ++j)
                w.step({0, 0, true, false});
            renderer.render(w, 4, target);
        }
    check(!w.signaling() && w.flight == 0, "Buoy did not open the route");
    auto begin = std::chrono::steady_clock::now();
    for (int i = 0; i < 21; ++i)
        @autoreleasepool {
            w.beam.aim(w.wheelhouse() + V{-1.35f, .52f, 0});
            for (int j = 0; j < 4; ++j)
                w.step({0, 0, true, false});
            renderer.render(w, 4, target);
        }
    printf("Storm Run, 21 frames x 4 ticks, wall %.2f ms/frame\n",
           std::chrono::duration<double>(std::chrono::steady_clock::now() - begin).count() * 1000 / 21);
    auto after = renderer.sampleDrops();
    unsigned spray = 0;
    for (size_t i = 0; i < after.size(); i += 2) {
        check(std::isfinite(simd_length(after[i])), "Invalid droplet in Storm Run");
        spray += after[i].w >= 2 && before[i].w < 2;
    }
    printf("Launch: %u new hull impacts in %zu samples, %.3f s underway\n", spray, after.size() / 2,
           w.flight);
    check(w.flight > .2f && spray > 10, "No spray off the moving launch");
    w.step({});
    w.beam.aim(w.wheelhouse());
    renderer.render(w, 0, target);
    save(target, [dir stringByAppendingPathComponent:@"launch.png"]);
    check(renderer.gridMatchesRebuild(), "Storm Run grid mismatch");
    renderer.reset();
}
void verify(MetalEngine &renderer, NSString *dir, bool stress) {
    gameChecks();
    auto target = renderer.offscreen(FRAME_WIDTH, FRAME_HEIGHT);
    checkLaunch(renderer, target, dir);
    World w;
    w.reset(0);
    w.run();
    renderer.render(w, 0, target);
    printf("RT scene %zu triangles, %u particles, %d fire cells\n", renderer.triangleCount(),
           renderer.count(), FIRE_X * FIRE_Y * FIRE_Z);
    check(renderer.count() == 10000000 && target.width == 1920 && target.height == 1200,
          "Maximum quality contract failed");
    check(renderer.triangleCount() > 195000, "Missing aircraft or coastal scan geometry");
    auto first = pixels(target);
    auto original = renderer.sampleDrops();
    auto cold = renderer.readGas();
    auto clean = renderer.readFoam();
    for (unsigned i = 1; i < STILL_SAMPLES; i++)
        @autoreleasepool {
            renderer.render(w, 0, target, nil, i);
        }
    check(cold == renderer.readGas(), "Static accumulation advanced fire");
    check(clean == renderer.readFoam(), "Static render advanced foam");
    auto frozen = renderer.sampleDrops();
    check(memcmp(frozen.data(), original.data(), original.size() * sizeof(F)) == 0,
          "Static accumulation advanced water");
    save(target, [dir stringByAppendingPathComponent:@"harbor.png"]);
    auto refined = pixels(target);
    // The initial view of the Otter should contain the red-orange paint.
    // Unbound textures may render black even with API validation enabled.
    size_t paintPixels = 0;
    for (unsigned y = FRAME_HEIGHT * 2 / 5; y < FRAME_HEIGHT * 3 / 5; ++y) {
        for (unsigned x = FRAME_WIDTH * 2 / 5; x < FRAME_WIDTH * 3 / 5; ++x) {
            uint32_t pixel = refined[y * FRAME_WIDTH + x];
            unsigned red = (pixel >> 16) & 255, green = (pixel >> 8) & 255, blue = pixel & 255;
            paintPixels += red > 85 && red > green * 1.46f && red > blue * 1.45f;
        }
    }
    check(paintPixels > 2500, "Missing Otter paint");
    printf("Otter paint verified on %zu central pixels\n", paintPixels);

    w.beam.aim(fireBase);
    renderer.render(w, 0, target);
    w.reset(0);
    w.run();
    renderer.render(w, 0, target);
    auto fresh = pixels(target);
    size_t different = 0, detail = 0;
    double error = 0, delta = 0;
    for (size_t i = 0; i < first.size(); i++) {
        different += first[i] != fresh[i];
        detail += first[i] != refined[i];
        for (int k : {0, 8, 16}) {
            int b = (first[i] >> k) & 255;
            error += abs(b - int((fresh[i] >> k) & 255));
            delta += abs(b - int((refined[i] >> k) & 255));
        }
    }
    printf("Frame reset: %zu pixels differ by %.7f levels mean across image, %zu refined (%.5f mean)\n",
           different, error / (first.size() * 3), detail, delta / (first.size() * 3));
    // A fresh BVH can resolve coincident triangle edges differently. Allow
    // <0.01% changed pixels and <0.001 code values per channel on average.
    // The simulation checks above remain bit-exact.
    check(detail > first.size() / 100 && delta > first.size() * .03, "Stationary render did not refine");
    check(different < first.size() / 10000 && error < first.size() * .003,
          "First frame retained stale history");
    printf("Stationary refinement: %d samples, water and gas unchanged, render history cleared\n",
           STILL_SAMPLES);
    auto gas = renderer.readGas();
    w.beam.aim(V{-7, 5, -16});
    w.beam.lit = true;
    renderer.render(w, 2, target);
    auto foam = renderer.readFoam();
    size_t altered = 0, leaked = 0;
    for (unsigned j = 0; j < foam.size(); j += 2) {
        check(foam[j] <= 0x3c00 && (foam[j + 1] & 0x7c00) != 0x7c00, "Invalid aeration scalar");
        if (clean[j] == foam[j])
            continue;
        unsigned k = j / 2;
        V pos = V{-19.2f, -.48f, -21.76f} +
                .16f * (V{float(k % WATER_X), float(k / WATER_X % WATER_Y), float(k / (WATER_X * WATER_Y))} +
                        .5f);
        if (w.beam.rate(pos) == 0)
            ++leaked;
        ++altered;
    }
    printf("Aeration volume: %zu changed, %zu outside beam\n", altered, leaked);
    check(altered > 150 && leaked == 0, "Foam locality failed");
    save(target, [dir stringByAppendingPathComponent:@"breaker.png"]);
    auto after = renderer.sampleDrops();
    size_t moving = 0, still = 0;
    for (size_t i = 0; i < original.size(); i += 2) {
        float motion = simd_length(after[i] - original[i]);
        check(std::isfinite(motion), "GPU produced invalid particle positions");
        if (motion == 0)
            still++;
        else {
            moving++;
            check(w.beam.rate(original[i].xyz) > 0, "Water moved outside the beam");
        }
    }
    printf("GPU water: %zu changed, %zu frozen\n", moving, still);
    check(moving > 100 && still > 100, "Water locality failed");
    check(gas == renderer.readGas(), "Unlit fire changed");
    w.beam.lit = false;
    renderer.render(w, 3, target);
    check(foam == renderer.readFoam(), "Paused foam drifted");
    auto paused = renderer.sampleDrops();
    check(memcmp(after.data(), paused.data(), paused.size() * sizeof(F)) == 0, "Paused water drifted");
    w.beam.lit = true;
    w.beam.focused = true;
    w.beam.aim(fireBase + 2.f * V{0, 1, 0});
    for (int i = 0; i < (stress ? 1 : 6); i++)
        @autoreleasepool {
            renderer.render(w, 2, target);
        }
    save(target, [dir stringByAppendingPathComponent:@"fire.png"]);
    auto hot = renderer.readGas();
    size_t changed = 0, outside = 0, scalarChange = 0;
    for (size_t i = 0; i < hot.size(); i += 4) {
        for (int c = 0; c < 4; c++)
            check((hot[i + c] & 0x7c00) != 0x7c00, "Invalid gas scalar");
        if (!memcmp(hot.data() + i, gas.data() + i, 8))
            continue;
        changed++;
        if (memcmp(hot.data() + i, gas.data() + i, 6))
            scalarChange++;
        int j = int(i / 4);
        V xyz{float(j % FIRE_X) + .5f - FIRE_X * .5f, float((j / FIRE_X) % FIRE_Y) + .5f,
              float(j / (FIRE_X * FIRE_Y)) + .5f - FIRE_Z * .5f};
        if (w.beam.rate(fireBase + xyz * .05f - V{0, .06f, 0}) == 0)
            outside++;
    }
    printf("GPU fire: %zu changed, %zu thermal/fuel/smoke changes, %zu outside\n", changed, scalarChange,
           outside);
    check(scalarChange > 100 && outside < 10, "Fire locality failed");
    w.beam.lit = false;
    renderer.render(w, 1, target);
    check(hot == renderer.readGas(), "Paused fire drifted");
    renderer.reset();
    w.reset(2);
    w.run();
    renderer.render(w, 0, target);
    check(clean == renderer.readFoam(), "Foam did not reset");
    auto reset = renderer.sampleDrops();
    check(memcmp(reset.data(), original.data(), original.size() * sizeof(F)) == 0, "Seed mismatch");
    save(target, [dir stringByAppendingPathComponent:@"cranes.png"]);
    w.reset(0);
    w.run();
    w.beam.lit = true;
    int frames = stress ? 180 : 60;
    std::vector<double> results;
    auto start = std::chrono::steady_clock::now();
    for (int j = 0; j < frames; j++)
        @autoreleasepool {
            w.beam.aim(V{-4.f + 7.f * sinf(float(j) / frames * 6.28f), 4, -12});
            w.step({0, 0, true, false});
            w.step({0, 0, true, false});
            results.push_back(renderer.render(w, 2, target));
        }
    double elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
    std::sort(results.begin(), results.end());
    printf("1920x1200, %d frames x 2 ticks, GPU median %.2f ms, p95 %.2f ms, wall %.2f ms/frame\n", frames,
           results[frames / 2], results[frames * 95 / 100], elapsed * 1000 / frames);
    if (stress) {
        start = std::chrono::steady_clock::now();
        for (int i = 0; i < 60; i++)
            @autoreleasepool {
                w.beam.aim(V{-7, 6, -16});
                for (int k = 0; k < 4; k++)
                    w.step({0, 0, true, false});
                renderer.render(w, 4, target);
            }
        printf("1920x1200, 60 frames x 4 ticks, wall %.2f ms/frame\n",
               std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count() * 1000 / 60);
    }
    check(renderer.gridMatchesRebuild(), "Grid momentum does not match full scatter");
    puts("Full particle scatter matches the incremental mass and momentum grid");
    checkImpact(renderer, target, dir);
    puts("PASS");
}
} // namespace tl
