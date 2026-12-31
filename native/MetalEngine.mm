#include "Radiance.hpp"
#include "MetalEngine.hpp"
#include <stdexcept>
#include <cstdio>
#include <cstring>

namespace tl {
static void require(bool ok, NSString *msg, NSError *error = nil) {
    if (!ok)
        throw std::runtime_error(
            [[NSString stringWithFormat:@"%@ %@", msg, error.localizedDescription ?: @""] UTF8String]);
}
static void waitFor(Cmd c) {
    [c commit];
    [c waitUntilCompleted];
    require(c.status == MTLCommandBufferStatusCompleted, @"GPU command failed", c.error);
}
static constexpr MTLSize fireGrid = {FIRE_X, FIRE_Y, FIRE_Z};
static constexpr MTLSize waterGrid = {WATER_X, WATER_Y, WATER_Z};
static constexpr MTLSize seaGrid = {SEA_SIDE, SEA_SIDE, 1};

Tex MetalEngine::texture(MTLPixelFormat fmt, int w, int h, int d) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
                                                                                    width:w
                                                                                   height:h
                                                                                mipmapped:NO];
    if (d > 1) {
        desc.textureType = MTLTextureType3D;
        desc.depth = d;
    }
    desc.usage = MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead;
    desc.storageMode = MTLStorageModePrivate;
    Tex t = [dev newTextureWithDescriptor:desc];
    require(t != nil, @"Cannot allocate GPU field");
    return t;
}
Tex MetalEngine::offscreen(int w, int h) {
    auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:outputFormat
                                                                   width:w
                                                                  height:h
                                                               mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget;
    desc.storageMode = MTLStorageModeShared;
    return [dev newTextureWithDescriptor:desc];
}

MetalEngine::MetalEngine(id<MTLDevice> device, NSString *resources) : dev(device) {
    require(dev && dev.supportsRaytracing, @"Metal ray tracing is required.");
    queue = [dev newCommandQueue];
    NSError *error = nil;
    NSMutableString *source = [NSMutableString string];
    for (NSString *file in @[ @"Sizes.h", @"Sim.metal", @"Render.metal" ]) {
        NSString *text = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:file]
                                                   encoding:NSUTF8StringEncoding
                                                      error:&error];
        require(text != nil, file, error);
        [source appendFormat:@"%@\n", text];
    }
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.languageVersion = MTLLanguageVersion3_1;
    lib = [dev newLibraryWithSource:source options:opts error:&error];
    require(lib != nil, @"Shader compilation failed", error);
    auto compute = [&](NSString *name) {
        auto fn = [lib newFunctionWithName:name];
        require(fn != nil, name);
        NSError *err = nil;
        auto result = [dev newComputePipelineStateWithFunction:fn error:&err];
        require(result != nil, name, err);
        return result;
    };
    seedWater = compute(@"seedWater");
    deposit = compute(@"deposit");
    normalizeGrid = compute(@"normalizeGrid");
    advanceWater = compute(@"advanceWater");
    waterLight = compute(@"waterLight");
    aerate = compute(@"aerate");
    oceanClock = compute(@"oceanClock");
    seedFlame = compute(@"seedFlame");
    burn = compute(@"burn");
    divergence = compute(@"divergence");
    jacobi = compute(@"jacobi");
    projectFlow = compute(@"projectFlow");
    traceScene = compute(@"traceScene");
    auto pipeline = [&](NSString *vs, NSString *fs, bool blend) {
        auto p = [MTLRenderPipelineDescriptor new];
        p.vertexFunction = [lib newFunctionWithName:vs];
        p.fragmentFunction = [lib newFunctionWithName:fs];
        p.colorAttachments[0].pixelFormat = outputFormat;
        if (blend) {
            p.colorAttachments[0].blendingEnabled = YES;
            p.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
            p.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
            p.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
            p.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        }
        NSError *err = nil;
        auto result = [dev newRenderPipelineStateWithDescriptor:p error:&err];
        require(result != nil, fs, err);
        return result;
    };
    tone = pipeline(@"fullscreen", @"finish", false);
    spray = pipeline(@"waterPoint", @"spray", true);
    auto loadSky = [&](NSString *name, Tex __strong &image, bool dusk) {
        RadianceMap panorama([resources stringByAppendingPathComponent:name].fileSystemRepresentation);
        if (dusk) {
            // Align the brighter break in the storm clouds with the key light.
            for (unsigned y = 0; y < panorama.h; y++) {
                auto row = panorama.pixels.begin() + y * panorama.w;
                std::rotate(row, row + 464, row + panorama.w);
            }
            for (auto &p : panorama.pixels) {
                p.r *= .084f;
                p.g *= .169f;
                p.b *= .246f;
            }
        }
        auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                                       width:panorama.w
                                                                      height:panorama.h
                                                                   mipmapped:YES];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead;
        image = [dev newTextureWithDescriptor:desc];
        require(image != nil, @"Cannot allocate HDR environment");
        [image replaceRegion:MTLRegionMake2D(0, 0, panorama.w, panorama.h)
                 mipmapLevel:0
                   withBytes:panorama.pixels.data()
                 bytesPerRow:panorama.w * sizeof(RadianceMap::Texel)];
        Cmd cmd = [queue commandBuffer];
        auto copy = [cmd blitCommandEncoder];
        [copy generateMipmapsForTexture:image];
        [copy endEncoding];
        waitFor(cmd);
    };
    loadSky(@"cape_hill_4k.hdr", env, false);
    loadSky(@"ocean_view_lookout_4k.hdr", storm, true);
    MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:dev];
    unsigned slot = 0;
    for (NSString *material in @[ @"weathered_brown_planks", @"rusty_iron_02" ]) {
        for (NSString *channel in @[ @"Diffuse", @"nor_gl", @"Rough" ]) {
            NSString *filename = [NSString stringWithFormat:@"%@_%@.jpg", material, channel];
            NSURL *map = [NSURL fileURLWithPath:[resources stringByAppendingPathComponent:filename]];
            NSDictionary *opts = @{
                MTKTextureLoaderOptionSRGB : @([channel isEqualToString:@"Diffuse"]),
                MTKTextureLoaderOptionGenerateMipmaps : @YES
            };
            surfaces[slot] = [loader newTextureWithContentsOfURL:map options:opts error:&error];
            require(surfaces[slot] != nil, filename, error);
            slot++;
        }
    }
    NSString *models = [resources stringByAppendingPathComponent:@"models"];
    mesh.load(models.fileSystemRepresentation);
    auto loadMap = [&](NSString *name, BOOL srgb) {
        NSURL *url = [NSURL fileURLWithPath:[models stringByAppendingPathComponent:name]];
        NSDictionary *settings =
            @{MTKTextureLoaderOptionSRGB : @(srgb),
              MTKTextureLoaderOptionGenerateMipmaps : @YES};
        require(slot < SURFACE_COUNT, @"Material slot overflow");
        surfaces[slot] = [loader newTextureWithContentsOfURL:url options:settings error:&error];
        require(surfaces[slot] != nil, name, error);
        ++slot;
    };
    for (NSString *model in @[ @"coast_rocks_05", @"coastal_cliff_02", @"wooden_crate_02" ])
        for (NSString *channel in @[ @"diff", @"nor_gl", @"arm" ])
            loadMap([NSString stringWithFormat:@"%@_%@_2k.jpg", model, channel],
                    [channel isEqualToString:@"diff"]);
    for (NSString *label in @[ @"paint", @"engine", @"interior", @"seats", @"panel" ])
        loadMap([NSString stringWithFormat:@"otter_%@.png", label], YES);
    require(slot == SURFACE_COUNT, @"Material slots missing");
    drops = [dev newBufferWithLength:n * 2 * sizeof(F) options:MTLResourceStorageModePrivate];
    sums = [dev newBufferWithLength:WATER_X * WATER_Y * WATER_Z * WATER_CELL_INTS * sizeof(int32_t)
                            options:MTLResourceStorageModePrivate];
    require(drops && sums, @"Could not allocate particle buffers");
    field = texture(MTLPixelFormatRGBA16Float, WATER_X, WATER_Y, WATER_Z);
    phases = texture(MTLPixelFormatRG16Float, WATER_X, WATER_Y, WATER_Z);
    light = texture(MTLPixelFormatR16Float, WATER_X, WATER_Y, WATER_Z);
    // The spray ray march samples this periodic 3D lattice many times
    // along each camera ray. Let the texture unit interpolate its corners.
    constexpr unsigned side = 64;
    auto lattice = [MTLTextureDescriptor new];
    lattice.textureType = MTLTextureType3D;
    lattice.pixelFormat = MTLPixelFormatR8Unorm;
    lattice.width = lattice.height = lattice.depth = side;
    lattice.usage = MTLTextureUsageShaderRead;
    lattice.storageMode = MTLStorageModeShared;
    mistNoise = [dev newTextureWithDescriptor:lattice];
    require(mistNoise != nil, @"Cannot allocate spray noise");
    std::vector<uint8_t> noise(side * side * side);
    uint32_t seed = 589172u;
    for (auto &v : noise) {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        v = uint8_t(seed >> 24);
    }
    [mistNoise replaceRegion:MTLRegionMake3D(0, 0, 0, side, side, side)
                 mipmapLevel:0
                       slice:0
                   withBytes:noise.data()
                 bytesPerRow:side
               bytesPerImage:side * side];
    ages = texture(MTLPixelFormatRG32Float, SEA_SIDE, SEA_SIDE);
    auto volume = [&](MTLPixelFormat fmt) { return texture(fmt, FIRE_X, FIRE_Y, FIRE_Z); };
    for (int i = 0; i < 2; i++) {
        foam[i] = texture(MTLPixelFormatRG16Float, WATER_X, WATER_Y, WATER_Z);
        gas[i] = volume(MTLPixelFormatRGBA16Float);
        pressure[i] = volume(MTLPixelFormatR16Float);
    }
    velocity = volume(MTLPixelFormatRGBA16Float);
    flow = volume(MTLPixelFormatRGBA16Float);
    div = volume(MTLPixelFormatR16Float);
}
void MetalEngine::dispatch(Cmd cmd, Pipeline kernel, MTLSize size, std::initializer_list<Buf> buffers,
                           std::initializer_list<Tex> textures, int frameSlot) {
    auto e = [cmd computeCommandEncoder];
    [e setComputePipelineState:kernel];
    unsigned i = 0;
    for (auto b : buffers)
        [e setBuffer:b offset:0 atIndex:i++];
    i = 0;
    for (auto t : textures)
        [e setTexture:t atIndex:i++];
    if (frameSlot >= 0)
        [e setBytes:&frame length:sizeof(Frame) atIndex:frameSlot];
    MTLSize group = size.depth > 1    ? MTLSizeMake(8, 4, 4)
                    : size.height > 1 ? MTLSizeMake(16, 8, 1)
                                      : MTLSizeMake(256, 1, 1);
    [e dispatchThreads:size threadsPerThreadgroup:group];
    [e endEncoding];
}
void MetalEngine::scatter(Cmd cmd) {
    auto clear = [cmd blitCommandEncoder];
    [clear fillBuffer:sums range:NSMakeRange(0, sums.length) value:0];
    [clear endEncoding];
    dispatch(cmd, deposit, {n, 1, 1}, {drops, sums}, {});
    dispatch(cmd, normalizeGrid, waterGrid, {sums}, {field, phases}, 1);
}
void MetalEngine::fireTick(Cmd cmd) {
    dispatch(cmd, burn, fireGrid, {}, {gas[pass], velocity, gas[1 - pass], flow}, 0);
    dispatch(cmd, divergence, fireGrid, {}, {flow, div, pressure[0]});
    constexpr int iterations = 6;
    for (int i = 0; i < iterations; i++)
        dispatch(cmd, jacobi, fireGrid, {}, {pressure[i % 2], div, pressure[1 - i % 2]});
    dispatch(cmd, projectFlow, fireGrid, {}, {flow, pressure[iterations % 2], velocity}, 0);
    pass = 1 - pass;
}
void MetalEngine::simulate(Cmd cmd, int ticks) {
    if (needsSeed) {
        pass = foamPass = 0;
        lastPose = frame;
        dispatch(cmd, seedWater, {n, 1, 1}, {drops}, {}, 1);
        scatter(cmd);
        dispatch(cmd, seedFlame, fireGrid, {}, {gas[0], velocity});
        frame.count.y = 0;
        dispatch(cmd, aerate, waterGrid, {}, {field, foam[1], foam[0], light}, 0);
        dispatch(cmd, oceanClock, seaGrid, {}, {ages}, 0);
        needsSeed = false;
    }
    if (!frame.eye.w) {
        lastPose = frame;
        return;
    }
    // Conservatively cull the gas volume only if its entire bounding sphere
    // is outside the light cone. Independent ping-pong indices keep foam live.
    V offset = frame.fire.xyz + V{0, 3.54f, 0} - frame.eye.xyz;
    float z = dot(offset, frame.forward.xyz);
    float edge = frame.forward.w;
    bool heat = frame.signal.w < 0 && z >= -4.94f &&
                simd_length(offset - z * frame.forward.xyz) * edge - z * sqrtf(1 - edge * edge) < 4.94f;
    frame.count.y = 1;
    // Interpolate the moving collision hull for each 120 Hz fluid step.
    // Both linear and angular velocity matter at the ends of the wings.
    Frame goal = frame;
    if (ticks > 0) {
        float invDt = 1.f / (ticks * tick);
        frame.motion = vec((goal.plane.xyz - lastPose.plane.xyz) * invDt, 0);
        V spin = cross(lastPose.longitudinal.xyz, goal.longitudinal.xyz) +
                 cross(lastPose.vertical.xyz, goal.vertical.xyz) +
                 cross(lastPose.lateral.xyz, goal.lateral.xyz);
        frame.spin = vec(spin * (.5f * invDt), 0);
    }
    for (int i = 0; i < ticks; i++) {
        float u = float(i + 1) / ticks;
        frame.plane = simd_mix(lastPose.plane, goal.plane, u);
        frame.longitudinal = simd_normalize(simd_mix(lastPose.longitudinal, goal.longitudinal, u));
        frame.lateral = vec(
            normalized(cross(frame.longitudinal.xyz, simd_mix(lastPose.vertical, goal.vertical, u).xyz)), 0);
        frame.vertical = vec(cross(frame.lateral.xyz, frame.longitudinal.xyz), 0);
        dispatch(cmd, waterLight, waterGrid, {}, {phases, light}, 0);
        dispatch(cmd, advanceWater, {n, 1, 1}, {drops, sums}, {field, light}, 2);
        dispatch(cmd, normalizeGrid, waterGrid, {sums}, {field, phases}, 1);
        dispatch(cmd, aerate, waterGrid, {}, {field, foam[foamPass], foam[1 - foamPass], light}, 0);
        foamPass = 1 - foamPass;
        dispatch(cmd, oceanClock, seaGrid, {}, {ages}, 0);
        if (heat)
            fireTick(cmd);
    }
    lastPose = frame = goal;
}
void MetalEngine::buildAS(Cmd cmd, const World &w) {
    mesh.build(w);
    size_t bytes = mesh.vertices.size() * sizeof(Vertex);
    bool allocate = !triangles || triangles.length < bytes;
    if (allocate)
        triangles = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    require(triangles != nil, @"No triangle buffer");
    size_t first = allocate ? 0 : mesh.staticVertices;
    memcpy(static_cast<Vertex *>(triangles.contents) + first, mesh.vertices.data() + first,
           bytes - first * sizeof(Vertex));
    auto geo = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    geo.vertexBuffer = triangles;
    geo.vertexStride = sizeof(Vertex);
    geo.vertexFormat = MTLAttributeFormatFloat3;
    geo.triangleCount = mesh.vertices.size() / 3;
    geo.opaque = YES;
    auto desc = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    desc.geometryDescriptors = @[ geo ];
    // Keep the high-quality trace layout across consecutive frames. Rebuild
    // periodically to restore spatial coherence after the plane travels.
    desc.usage = MTLAccelerationStructureUsageRefit;
    MTLAccelerationStructureSizes sizes = [dev accelerationStructureSizesWithDescriptor:desc];
    if (!acceleration || acceleration.size < sizes.accelerationStructureSize) {
        acceleration = [dev newAccelerationStructureWithSize:sizes.accelerationStructureSize];
        previousFaces = 0;
    }
    NSUInteger scratchBytes = std::max(sizes.buildScratchBufferSize, sizes.refitScratchBufferSize);
    if (!scratch || scratch.length < scratchBytes)
        scratch = [dev newBufferWithLength:scratchBytes options:MTLResourceStorageModePrivate];
    require(acceleration && scratch, @"Failed to allocate ray tracing acceleration structure");
    auto e = [cmd accelerationStructureCommandEncoder];
    if (!allocate && previousFaces == geo.triangleCount && refits < 60) {
        [e refitAccelerationStructure:acceleration
                           descriptor:desc
                          destination:nil
                        scratchBuffer:scratch
                  scratchBufferOffset:0];
        ++refits;
    } else {
        [e buildAccelerationStructure:acceleration
                           descriptor:desc
                        scratchBuffer:scratch
                  scratchBufferOffset:0];
        refits = 0;
        previousFaces = geo.triangleCount;
    }
    [e endEncoding];
}
void MetalEngine::draw(Cmd cmd, Tex target) {
    auto e = [cmd computeCommandEncoder];
    [e setComputePipelineState:traceScene];
    [e setAccelerationStructure:acceleration atBufferIndex:0];
    [e setBuffer:triangles offset:0 atIndex:1];
    [e setBytes:&frame length:sizeof(frame) atIndex:2];
    [e setTexture:(frame.signal.w >= 0 ? storm : env) atIndex:0];
    [e setTexture:field atIndex:1];
    [e setTexture:gas[pass] atIndex:2];
    [e setTexture:ages atIndex:3];
    [e setTexture:hdr atIndex:4];
    [e setTexture:foam[foamPass] atIndex:5 + SURFACE_COUNT];
    [e setTexture:phases atIndex:6 + SURFACE_COUNT];
    [e setTexture:mistNoise atIndex:7 + SURFACE_COUNT];
    for (unsigned i = 0; i < SURFACE_COUNT; i++)
        [e setTexture:surfaces[i] atIndex:5 + i];
    [e dispatchThreads:MTLSizeMake(target.width, target.height, 1)
        threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [e endEncoding];
    auto passDesc = [MTLRenderPassDescriptor renderPassDescriptor];
    passDesc.colorAttachments[0].texture = target;
    passDesc.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    passDesc.colorAttachments[0].storeAction = MTLStoreActionStore;
    auto r = [cmd renderCommandEncoderWithDescriptor:passDesc];
    [r setRenderPipelineState:tone];
    [r setFragmentTexture:hdr atIndex:0];
    [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [r setRenderPipelineState:spray];
    [r setVertexBuffer:drops offset:0 atIndex:0];
    [r setVertexTexture:phases atIndex:0];
    [r setVertexBytes:&frame length:sizeof(frame) atIndex:1];
    [r setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
    [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:n / frame.count.z];
    [r endEncoding];
}
double MetalEngine::render(const World &w, unsigned ticks, Tex target, id<MTLDrawable> drawable,
                           unsigned sampleIndex) {
    require(target != nil, @"No drawable target");
    if (needsSeed || !hdr || hdr.width != target.width || hdr.height != target.height)
        sampleIndex = 0;
    auto &b = w.beam;
    auto axes = simd_matrix3x3(w.orientation());
    frame = {vec(b.eye, b.lit ? 1.f : 0.f),
             vec(b.forward, b.edge),
             vec(b.right, .51f),
             vec(b.up, float(target.width) / target.height),
             vec(fireBase, b.core),
             vec(w.plane, w.flight),
             vec(axes.columns[0], 0),
             vec(axes.columns[1], 0),
             vec(axes.columns[2], 0),
             {},
             {},
             vec(beacon, w.boat ? w.charge : -1.f),
             {n, 0, std::max(1u, n / 870000u), unsigned(target.height)}};
    if (!hdr || hdr.width != target.width || hdr.height != target.height)
        hdr = texture(MTLPixelFormatRGBA16Float, (int)target.width, (int)target.height);
    Cmd cmd = [queue commandBuffer];
    cmd.label = @"Timelapse | fluid, fire, BVH, rays, HDR and spray";
    // Additional camera samples reuse the same scene and never advance simulation time.
    if (!sampleIndex) {
        simulate(cmd, ticks);
        buildAS(cmd, w);
    }
    frame.count.y = sampleIndex;
    draw(cmd, target);
    if (drawable)
        [cmd presentDrawable:drawable];
    waitFor(cmd);
    return (cmd.GPUEndTime - cmd.GPUStartTime) * 1000;
}
bool MetalEngine::gridMatchesRebuild() {
    // Verification only. Compare all mass and momentum cells after motion
    // with a fresh, independent scatter of the ten million current particles.
    Cmd cmd = [queue commandBuffer];
    Buf check = [dev newBufferWithLength:sums.length options:MTLResourceStorageModeShared];
    Buf copy = [dev newBufferWithLength:sums.length options:MTLResourceStorageModeShared];
    require(check && copy, @"Missing grid verification buffers");
    auto blit = [cmd blitCommandEncoder];
    [blit copyFromBuffer:sums sourceOffset:0 toBuffer:copy destinationOffset:0 size:sums.length];
    [blit fillBuffer:check range:NSMakeRange(0, sums.length) value:0];
    [blit endEncoding];
    dispatch(cmd, deposit, {n, 1, 1}, {drops, check}, {});
    waitFor(cmd);
    return !memcmp(check.contents, copy.contents, sums.length);
}
std::vector<F> MetalEngine::sampleDrops() {
    size_t size = std::min(size_t(n), size_t(32768)) * sizeof(F) * 2;
    Buf buf = [dev newBufferWithLength:size options:MTLResourceStorageModeShared];
    Cmd c = [queue commandBuffer];
    auto e = [c blitCommandEncoder];
    [e copyFromBuffer:drops sourceOffset:0 toBuffer:buf destinationOffset:0 size:size];
    [e endEncoding];
    waitFor(c);
    auto ptr = (const F *)buf.contents;
    return {ptr, ptr + size / sizeof(F)};
}
std::vector<uint16_t> MetalEngine::readGas() {
    return readVolume(gas[pass], fireGrid, 4);
}
std::vector<uint16_t> MetalEngine::readFoam() {
    return readVolume(foam[foamPass], waterGrid, 2);
}
std::vector<uint16_t> MetalEngine::readVolume(Tex texture, MTLSize size, unsigned channels) {
    NSUInteger line = size.width * channels * sizeof(uint16_t);
    NSUInteger row = (line + 255) & ~NSUInteger(255), image = row * size.height;
    Buf buf = [dev newBufferWithLength:image * size.depth options:MTLResourceStorageModeShared];
    Cmd c = [queue commandBuffer];
    auto e = [c blitCommandEncoder];
    [e copyFromTexture:texture
                     sourceSlice:0
                     sourceLevel:0
                    sourceOrigin:MTLOriginMake(0, 0, 0)
                      sourceSize:size
                        toBuffer:buf
               destinationOffset:0
          destinationBytesPerRow:row
        destinationBytesPerImage:image];
    [e endEncoding];
    waitFor(c);
    std::vector<uint16_t> out(size.width * size.height * size.depth * channels);
    for (size_t i = 0; i < size.height * size.depth; i++)
        memcpy(out.data() + i * size.width * channels, (const char *)buf.contents + i * row, line);
    return out;
}
} // namespace tl
