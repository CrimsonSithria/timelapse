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
    {
        RadianceMap panorama(
            [resources stringByAppendingPathComponent:@"cape_hill_4k.hdr"].fileSystemRepresentation);
        auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                                       width:panorama.w
                                                                      height:panorama.h
                                                                   mipmapped:YES];
        desc.storageMode = MTLStorageModeShared;
        desc.usage = MTLTextureUsageShaderRead;
        env = [dev newTextureWithDescriptor:desc];
        require(env != nil, @"Cannot allocate HDR environment");
        [env replaceRegion:MTLRegionMake2D(0, 0, panorama.w, panorama.h)
               mipmapLevel:0
                 withBytes:panorama.pixels.data()
               bytesPerRow:panorama.w * sizeof(RadianceMap::Texel)];
        Cmd cmd = [queue commandBuffer];
        auto copy = [cmd blitCommandEncoder];
        [copy generateMipmapsForTexture:env];
        [copy endEncoding];
        waitFor(cmd);
    }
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
    drops = [dev newBufferWithLength:n * 2 * sizeof(F) options:MTLResourceStorageModePrivate];
    sums = [dev newBufferWithLength:WATER_X * WATER_Y * WATER_Z * 16 options:MTLResourceStorageModePrivate];
    require(drops && sums, @"Could not allocate particle buffers");
    field = texture(MTLPixelFormatRGBA16Float, WATER_X, WATER_Y, WATER_Z);
    ages = texture(MTLPixelFormatR32Float, SEA_SIDE, SEA_SIDE);
    auto volume = [&](MTLPixelFormat fmt) { return texture(fmt, FIRE_X, FIRE_Y, FIRE_Z); };
    for (int i = 0; i < 2; i++) {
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
    dispatch(cmd, normalizeGrid, waterGrid, {sums}, {field}, 1);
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
        pass = 0;
        dispatch(cmd, seedWater, {n, 1, 1}, {drops}, {});
        scatter(cmd);
        dispatch(cmd, seedFlame, fireGrid, {}, {gas[0], velocity});
        frame.count.y = 0;
        dispatch(cmd, oceanClock, seaGrid, {}, {ages}, 0);
        needsSeed = false;
    }
    if (!frame.eye.w)
        return;
    frame.count.y = 1;
    for (int i = 0; i < ticks; i++) {
        dispatch(cmd, advanceWater, {n, 1, 1}, {drops}, {field}, 1);
        scatter(cmd);
        dispatch(cmd, oceanClock, seaGrid, {}, {ages}, 0);
        fireTick(cmd);
    }
}
void MetalEngine::buildAS(Cmd cmd, const World &w) {
    mesh.build(w);
    size_t bytes = mesh.vertices.size() * sizeof(Vertex);
    if (!triangles || triangles.length < bytes)
        triangles = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    require(triangles != nil, @"No triangle buffer");
    memcpy(triangles.contents, mesh.vertices.data(), bytes);
    auto geo = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    geo.vertexBuffer = triangles;
    geo.vertexStride = sizeof(Vertex);
    geo.vertexFormat = MTLAttributeFormatFloat3;
    geo.triangleCount = mesh.vertices.size() / 3;
    geo.opaque = YES;
    auto desc = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    desc.geometryDescriptors = @[ geo ];
    desc.usage = MTLAccelerationStructureUsagePreferFastBuild;
    MTLAccelerationStructureSizes sizes = [dev accelerationStructureSizesWithDescriptor:desc];
    if (!acceleration || acceleration.size < sizes.accelerationStructureSize)
        acceleration = [dev newAccelerationStructureWithSize:sizes.accelerationStructureSize];
    if (!scratch || scratch.length < sizes.buildScratchBufferSize)
        scratch = [dev newBufferWithLength:sizes.buildScratchBufferSize
                                   options:MTLResourceStorageModePrivate];
    require(acceleration && scratch, @"Failed to allocate ray tracing acceleration structure");
    auto e = [cmd accelerationStructureCommandEncoder];
    [e buildAccelerationStructure:acceleration descriptor:desc scratchBuffer:scratch scratchBufferOffset:0];
    [e endEncoding];
}
void MetalEngine::draw(Cmd cmd, Tex target) {
    auto e = [cmd computeCommandEncoder];
    [e setComputePipelineState:traceScene];
    [e setAccelerationStructure:acceleration atBufferIndex:0];
    [e setBuffer:triangles offset:0 atIndex:1];
    [e setBytes:&frame length:sizeof(frame) atIndex:2];
    [e setTexture:env atIndex:0];
    [e setTexture:field atIndex:1];
    [e setTexture:gas[pass] atIndex:2];
    [e setTexture:ages atIndex:3];
    [e setTexture:hdr atIndex:4];
    for (unsigned i = 0; i < 6; i++)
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
    frame = {vec(b.eye, b.lit ? 1.f : 0.f),
             vec(b.forward, b.edge),
             vec(b.right, .51f),
             vec(b.up, float(target.width) / target.height),
             vec(fireBase, b.core),
             vec(w.plane, w.flight),
             {n, 0, std::max(1u, n / 350000u), unsigned(target.height)}};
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
    NSUInteger row = (FIRE_X * 8 + 255) & ~255u, image = row * FIRE_Y;
    Buf buf = [dev newBufferWithLength:image * FIRE_Z options:MTLResourceStorageModeShared];
    Cmd c = [queue commandBuffer];
    auto e = [c blitCommandEncoder];
    [e copyFromTexture:gas[pass]
                     sourceSlice:0
                     sourceLevel:0
                    sourceOrigin:MTLOriginMake(0, 0, 0)
                      sourceSize:fireGrid
                        toBuffer:buf
               destinationOffset:0
          destinationBytesPerRow:row
        destinationBytesPerImage:image];
    [e endEncoding];
    waitFor(c);
    std::vector<uint16_t> out(FIRE_X * FIRE_Y * FIRE_Z * 4);
    for (size_t i = 0; i < FIRE_Y * FIRE_Z; i++)
        memcpy(out.data() + i * FIRE_X * 4, (const char *)buf.contents + i * row, FIRE_X * 8);
    return out;
}
} // namespace tl
