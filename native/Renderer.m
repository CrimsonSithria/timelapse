#import "Renderer.h"
#include <stdio.h>
#include <string.h>
static const unsigned n = WATER_PARTICLES;
static const MTLSize waterGrid = {WATER_X, WATER_Y, WATER_Z}, seaGrid = {SEA_SIDE, SEA_SIDE, 1},
                     particles = {WATER_PARTICLES, 1, 1};
static void require(BOOL ok, NSString *reason) {
    if (!ok)
        @throw [NSException exceptionWithName:@"Timelapse" reason:reason userInfo:nil];
}
static void waitFor(Cmd c) {
    [c commit];
    [c waitUntilCompleted];
    require(c.status == MTLCommandBufferStatusCompleted,
            c.error.localizedDescription ?: @"GPU command failed");
}
// Decode the bundled RGBE panorama and rotate the cloud break into the key light.
static bool decode(FILE *fp, simd_half4 *dst, unsigned w, unsigned h) {
    char header[1024];
    unsigned width = 0, height = 0;
    while (fgets(header, sizeof header, fp))
        if (sscanf(header, "-Y %u +X %u", &height, &width) == 2)
            break;
    if (w != width || h != height || w > 4096)
        return false;
    unsigned char row[4][4096];
    for (unsigned y = 0; y < h; y++) {
        unsigned char prefix[4];
        if (fread(prefix, 1, 4, fp) != 4 || prefix[0] != 2 || prefix[1] != 2 ||
            prefix[2] * 256u + prefix[3] != w)
            return false;
        for (int c = 0; c < 4; c++) {
            unsigned offset = 0;
            while (offset < w) {
                int key = fgetc(fp);
                if (key <= 0)
                    return false;
                unsigned length = key > 128 ? key - 128 : key;
                if (offset + length > w)
                    return false;
                if (key > 128) {
                    int value = fgetc(fp);
                    if (value < 0)
                        return false;
                    memset(row[c] + offset, value, length);
                } else if (fread(row[c] + offset, 1, length, fp) != length)
                    return false;
                offset += length;
            }
        }
        for (unsigned x = 0; x < w; x++) {
            float k = row[3][x] ? ldexpf(1, row[3][x] - 136) : 0;
            dst[y * w + (x + w - 464) % w] =
                (simd_half4){row[0][x] * k * .084f, row[1][x] * k * .169f, row[2][x] * k * .246f, 1};
        }
    }
    return true;
}
static Tex loadSky(id<MTLDevice> dev, id<MTLCommandQueue> queue, NSString *name) {
    unsigned w = 4096, h = 2048;
    NSMutableData *data = [NSMutableData dataWithLength:w * h * sizeof(simd_half4)];
    FILE *file = fopen(name.fileSystemRepresentation, "rb");
    bool ok = file && decode(file, data.mutableBytes, w, h);
    if (file)
        fclose(file);
    require(ok, @"Invalid storm panorama");
    MTLTextureDescriptor *desc =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                                           width:w
                                                          height:h
                                                       mipmapped:YES];
    desc.storageMode = MTLStorageModeShared;
    desc.usage = MTLTextureUsageShaderRead;
    Tex image = [dev newTextureWithDescriptor:desc];
    require(image != nil, @"Missing panorama texture");
    [image replaceRegion:MTLRegionMake2D(0, 0, w, h)
             mipmapLevel:0
               withBytes:data.bytes
             bytesPerRow:w * sizeof(simd_half4)];
    Cmd cmd = [queue commandBuffer];
    id<MTLBlitCommandEncoder> copy = [cmd blitCommandEncoder];
    [copy generateMipmapsForTexture:image];
    [copy endEncoding];
    waitFor(cmd);
    return image;
}
static Tex texture(id<MTLDevice> dev, MTLPixelFormat fmt, int w, int h, int d) {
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
static void launchKernel(Cmd cmd, Pipeline kernel, MTLSize size, NSArray<Buf> *buffers,
                         NSArray<Tex> *textures, const Frame *frame, int frameSlot) {
    __auto_type e = [cmd computeCommandEncoder];
    [e setComputePipelineState:kernel];
    unsigned i = 0;
    for (Buf b in buffers)
        [e setBuffer:b offset:0 atIndex:i++];
    i = 0;
    for (Tex t in textures)
        [e setTexture:t atIndex:i++];
    if (frameSlot >= 0)
        [e setBytes:frame length:sizeof(Frame) atIndex:frameSlot];
    MTLSize group = size.depth > 1    ? MTLSizeMake(8, 4, 4)
                    : size.height > 1 ? MTLSizeMake(16, 8, 1)
                                      : MTLSizeMake(256, 1, 1);
    [e dispatchThreads:size threadsPerThreadgroup:group];
    [e endEncoding];
}

@implementation Renderer {
    id<MTLDevice> dev;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> lib;
    Pipeline bowWake, seedWater, deposit, normalizeGrid, advanceWater, waterLight, aerate, oceanClock,
        traceScene;
    id<MTLRenderPipelineState> tone, spray;
    id<MTLAccelerationStructure> acceleration;
    Buf wake, drops, sums, triangles, scratch, vertexSlots[2];
    Tex surfaces[SURFACE_COUNT], field, phases, light, mistNoise, ages, storm, hdr, foam[2];
    Scene mesh;
    unsigned foamPass, refits, slotIndex, wave;
    size_t previousFaces;
    BOOL needsSeed;
    Frame frame, lastPose;
    dispatch_semaphore_t permits;
}
- (void)dealloc {
    freeScene(&mesh);
}
- (void)drain {
    waitFor([queue commandBuffer]);
}
- (void)reset {
    needsSeed = YES;
    previousFaces = 0;
}
- (NSUInteger)triangleCount {
    return mesh.world.size / 3;
}
- (Tex)offscreen:(int)w height:(int)h {
    __auto_type desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:outputFormat
                                                                          width:w
                                                                         height:h
                                                                      mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget;
    desc.storageMode = MTLStorageModeShared;
    return [dev newTextureWithDescriptor:desc];
}

- (instancetype)initWithDevice:(id<MTLDevice>)device resources:(NSString *)resources {
    self = [super init];
    if (!self)
        return nil;
    dev = device;
    needsSeed = YES;
    permits = dispatch_semaphore_create(2);
    require(dev && dev.supportsRaytracing, @"Metal ray tracing is required.");
    queue = [dev newCommandQueue];
    __block NSError *error = nil;
    NSMutableString *source = [NSMutableString string];
    for (NSString *file in @[ @"Sizes.h", @"Sim.metal", @"Render.metal" ]) {
        NSString *text = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:file]
                                                   encoding:NSUTF8StringEncoding
                                                      error:&error];
        require(text != nil, error.localizedDescription ?: file);
        [source appendFormat:@"%@\n", text];
    }
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.languageVersion = MTLLanguageVersion3_1;
    lib = [dev newLibraryWithSource:source options:opts error:&error];
    require(lib != nil, error.localizedDescription ?: @"Shader compilation failed");
    Pipeline (^compute)(NSString *) = ^Pipeline(NSString *name) {
        __auto_type fn = [lib newFunctionWithName:name];
        require(fn != nil, name);
        NSError *err = nil;
        __auto_type result = [dev newComputePipelineStateWithFunction:fn error:&err];
        require(result != nil, err.localizedDescription ?: name);
        return result;
    };
    bowWake = compute(@"bowWake");
    seedWater = compute(@"seedWater");
    deposit = compute(@"deposit");
    normalizeGrid = compute(@"normalizeGrid");
    advanceWater = compute(@"advanceWater");
    waterLight = compute(@"waterLight");
    aerate = compute(@"aerate");
    oceanClock = compute(@"oceanClock");
    traceScene = compute(@"traceScene");
    id<MTLRenderPipelineState> (^pipeline)(NSString *, NSString *, bool) =
        ^id<MTLRenderPipelineState>(NSString *vs, NSString *fs, bool blend) {
        __auto_type p = [MTLRenderPipelineDescriptor new];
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
        __auto_type result = [dev newRenderPipelineStateWithDescriptor:p error:&err];
        require(result != nil, err.localizedDescription ?: fs);
        return result;
    };
    tone = pipeline(@"fullscreen", @"finish", false);
    spray = pipeline(@"waterPoint", @"spray", true);
    storm = loadSky(dev, queue, [resources stringByAppendingPathComponent:@"ocean_view_lookout_4k.hdr"]);
    MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:dev];
    __block unsigned slot = 0;
    for (NSString *material in @[ @"weathered_brown_planks", @"rusty_iron_02" ]) {
        for (NSString *channel in @[ @"Diffuse", @"nor_gl", @"Rough" ]) {
            NSString *filename = [NSString stringWithFormat:@"%@_%@.jpg", material, channel];
            NSURL *map = [NSURL fileURLWithPath:[resources stringByAppendingPathComponent:filename]];
            NSDictionary *opts = @{
                MTKTextureLoaderOptionSRGB : @([channel isEqualToString:@"Diffuse"]),
                MTKTextureLoaderOptionGenerateMipmaps : @YES
            };
            surfaces[slot] = [loader newTextureWithContentsOfURL:map options:opts error:&error];
            require(surfaces[slot] != nil, error.localizedDescription ?: filename);
            slot++;
        }
    }
    NSString *models = [resources stringByAppendingPathComponent:@"models"];
    require(loadScene(&mesh, models.fileSystemRepresentation), @"Cannot read boat geometry");
    void (^loadMap)(NSString *, BOOL) = ^void(NSString *name, BOOL srgb) {
        NSURL *url = [NSURL fileURLWithPath:[models stringByAppendingPathComponent:name]];
        NSDictionary *settings =
            @{MTKTextureLoaderOptionSRGB : @(srgb), MTKTextureLoaderOptionGenerateMipmaps : @YES};
        require(slot < SURFACE_COUNT, @"Material slot overflow");
        surfaces[slot] = [loader newTextureWithContentsOfURL:url options:settings error:&error];
        require(surfaces[slot] != nil, error.localizedDescription ?: name);
        ++slot;
    };
    for (NSString *model in @[ @"coast_rocks_05", @"coastal_cliff_02" ])
        for (NSString *channel in @[ @"diff", @"nor_gl", @"arm" ])
            loadMap([NSString stringWithFormat:@"%@_%@_2k.jpg", model, channel],
                    [channel isEqualToString:@"diff"]);
    require(slot == SURFACE_COUNT, @"Material slots missing");
    drops = [dev newBufferWithLength:n * 2 * sizeof(F) options:MTLResourceStorageModePrivate];
    sums = [dev newBufferWithLength:WATER_X * WATER_Y * WATER_Z * WATER_CELL_INTS * sizeof(int32_t)
                            options:MTLResourceStorageModePrivate];
    wake = [dev newBufferWithLength:BOW_DROPS * 2 * sizeof(F) options:MTLResourceStorageModePrivate];
    require(drops && sums && wake, @"Could not allocate particle buffers");
    field = texture(dev, MTLPixelFormatRGBA16Float, WATER_X, WATER_Y, WATER_Z);
    phases = texture(dev, MTLPixelFormatRG16Float, WATER_X, WATER_Y, WATER_Z);
    light = texture(dev, MTLPixelFormatR16Float, WATER_X, WATER_Y, WATER_Z);
    // The spray ray march samples this periodic 3D lattice many times
    // along each camera ray. Let the texture unit interpolate its corners.
    const unsigned side = 64;
    __auto_type lattice = [MTLTextureDescriptor new];
    lattice.textureType = MTLTextureType3D;
    lattice.pixelFormat = MTLPixelFormatR8Unorm;
    lattice.width = lattice.height = lattice.depth = side;
    lattice.usage = MTLTextureUsageShaderRead;
    lattice.storageMode = MTLStorageModeShared;
    mistNoise = [dev newTextureWithDescriptor:lattice];
    require(mistNoise != nil, @"Cannot allocate spray noise");
    NSMutableData *noise = [NSMutableData dataWithLength:side * side * side];
    uint32_t seed = 589172u;
    for (unsigned index = 0; index < noise.length; index++) {
        seed ^= seed << 13;
        seed ^= seed >> 17;
        seed ^= seed << 5;
        ((uint8_t *)noise.mutableBytes)[index] = (uint8_t)(seed >> 24);
    }
    [mistNoise replaceRegion:MTLRegionMake3D(0, 0, 0, side, side, side)
                 mipmapLevel:0
                       slice:0
                   withBytes:noise.bytes
                 bytesPerRow:side
               bytesPerImage:side * side];
    ages = texture(dev, MTLPixelFormatRG32Float, SEA_SIDE, SEA_SIDE, 1);

    for (int i = 0; i < 2; i++)
        foam[i] = texture(dev, MTLPixelFormatRG16Float, WATER_X, WATER_Y, WATER_Z);
    return self;
}
- (void)simulate:(Cmd)cmd ticks:(unsigned)ticks {
    if (needsSeed) {
        foamPass = 0;
        lastPose = frame;
        launchKernel(cmd, seedWater, particles, @[ drops ], @[], &frame, 1);
        id<MTLBlitCommandEncoder> clear = [cmd blitCommandEncoder];
        [clear fillBuffer:sums range:NSMakeRange(0, sums.length) value:0];
        [clear endEncoding];
        launchKernel(cmd, deposit, particles, @[ drops, sums ], @[], &frame, -1);
        launchKernel(cmd, normalizeGrid, waterGrid, @[ sums ], @[ field, phases ], &frame, 1);
        launchKernel(cmd, aerate, waterGrid, @[], @[ field, foam[1], foam[0], light ], &frame, 0);
        launchKernel(cmd, oceanClock, seaGrid, @[], @[ ages ], &frame, 0);
        launchKernel(cmd, bowWake, MTLSizeMake(BOW_DROPS, 1, 1), @[ wake ], @[], &frame, 1);
        needsSeed = NO;
    }
    if (!frame.eye.w) {
        lastPose = frame;
        return;
    }
    frame.count.y = 1;
    Frame goal = frame;
    for (unsigned i = 0; i < ticks; i++) {
        frame = interpolateFrame(lastPose, goal, (float)(i + 1) / ticks, ticks * tick);
        launchKernel(cmd, waterLight, waterGrid, @[], @[ phases, light ], &frame, 0);
        launchKernel(cmd, advanceWater, particles, @[ drops, sums ], @[ field, light ], &frame, 2);
        launchKernel(cmd, normalizeGrid, waterGrid, @[ sums ], @[ field, phases ], &frame, 1);
        launchKernel(cmd, aerate, waterGrid, @[], @[ field, foam[foamPass], foam[1 - foamPass], light ],
                     &frame, 0);
        foamPass = 1 - foamPass;
        launchKernel(cmd, oceanClock, seaGrid, @[], @[ ages ], &frame, 0);
        launchKernel(cmd, bowWake, MTLSizeMake(BOW_DROPS, 1, 1), @[ wake ], @[], &frame, 1);
    }
    lastPose = frame = goal;
}
- (void)buildAS:(Cmd)cmd world:(const World *)w {
    require(buildScene(&mesh, w), @"Scene capacity exceeded");
    slotIndex = 1 - slotIndex;
    triangles = vertexSlots[slotIndex];
    size_t bytes = mesh.world.size * sizeof(Vertex);
    bool allocate = !triangles || triangles.length < bytes;
    if (allocate)
        triangles = vertexSlots[slotIndex] = [dev newBufferWithLength:bytes
                                                              options:MTLResourceStorageModeShared];
    require(triangles != nil, @"No triangle buffer");
    size_t first = allocate ? 0 : mesh.fixed;
    memcpy(((Vertex *)triangles.contents) + first, mesh.world.data + first, bytes - first * sizeof(Vertex));
    __auto_type geo = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    geo.vertexBuffer = triangles;
    geo.vertexStride = sizeof(Vertex);
    geo.vertexFormat = MTLAttributeFormatFloat3;
    geo.triangleCount = mesh.world.size / 3;
    geo.opaque = YES;
    __auto_type desc = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    desc.geometryDescriptors = @[ geo ];
    // Keep the high-quality trace layout across consecutive frames. Rebuild
    // periodically to restore spatial coherence after the boat travels.
    desc.usage = MTLAccelerationStructureUsageRefit;
    MTLAccelerationStructureSizes sizes = [dev accelerationStructureSizesWithDescriptor:desc];
    if (!acceleration || acceleration.size < sizes.accelerationStructureSize) {
        acceleration = [dev newAccelerationStructureWithSize:sizes.accelerationStructureSize];
        previousFaces = 0;
    }
    NSUInteger scratchBytes = MAX(sizes.buildScratchBufferSize, sizes.refitScratchBufferSize);
    if (!scratch || scratch.length < scratchBytes)
        scratch = [dev newBufferWithLength:scratchBytes options:MTLResourceStorageModePrivate];
    require(acceleration && scratch, @"Failed to allocate ray tracing acceleration structure");
    __auto_type e = [cmd accelerationStructureCommandEncoder];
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
- (void)draw:(Cmd)cmd target:(Tex)target {
    __auto_type e = [cmd computeCommandEncoder];
    [e setComputePipelineState:traceScene];
    [e setAccelerationStructure:acceleration atBufferIndex:0];
    [e setBuffer:triangles offset:0 atIndex:1];
    [e setBytes:&frame length:sizeof(frame) atIndex:2];
    [e setTexture:storm atIndex:0];
    [e setTexture:field atIndex:1];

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
    __auto_type passDesc = [MTLRenderPassDescriptor renderPassDescriptor];
    passDesc.colorAttachments[0].texture = target;
    passDesc.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    passDesc.colorAttachments[0].storeAction = MTLStoreActionStore;
    __auto_type r = [cmd renderCommandEncoderWithDescriptor:passDesc];
    [r setRenderPipelineState:tone];
    [r setFragmentTexture:hdr atIndex:0];
    [r drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [r setRenderPipelineState:spray];
    [r setVertexBuffer:drops offset:0 atIndex:0];
    [r setVertexBuffer:wake offset:0 atIndex:2];
    [r setVertexTexture:phases atIndex:0];
    [r setVertexBytes:&frame length:sizeof(frame) atIndex:1];
    [r setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
    [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:n / frame.count.z + BOW_DROPS];
    [r endEncoding];
}

- (double)render:(const World *)w
           ticks:(unsigned)ticks
          target:(Tex)target
        drawable:(id<MTLDrawable>)drawable
          sample:(unsigned)sampleIndex {
    require(target != nil, @"Missing drawable");
    require(!self.failure, self.failure.localizedDescription);
    // The queue serializes writes to the grid and BVH. Only the vertex buffers are
    // written by the CPU, so alternate those and bound the queue to two frames.
    dispatch_semaphore_wait(permits, DISPATCH_TIME_FOREVER);
    if (wave != w->waveID) {
        wave = w->waveID;
        needsSeed = YES;
    }
    if (needsSeed || !hdr || hdr.width != target.width || hdr.height != target.height)
        sampleIndex = 0;
    frame = makeFrame(w, (unsigned)target.width, (unsigned)target.height);
    if (!hdr || hdr.width != target.width || hdr.height != target.height)
        hdr = texture(dev, MTLPixelFormatRGBA16Float, (int)target.width, (int)target.height, 1);
    Cmd cmd = [queue commandBuffer];
    cmd.label = @"Storm Run | swell, boat, BVH, reflections, spray";
    if (!sampleIndex) {
        [self simulate:cmd ticks:ticks];
        [self buildAS:cmd world:w];
    }
    frame.count.y = sampleIndex;
    [self draw:cmd target:target];
    if (drawable)
        [cmd presentDrawable:drawable];
    [cmd addCompletedHandler:^(Cmd c) {
        self.gpuMS = (c.GPUEndTime - c.GPUStartTime) * 1000;
        if (c.error)
            self.failure = c.error;
        dispatch_semaphore_signal(self->permits);
    }];
    if (drawable) {
        [cmd commit];
        return self.gpuMS;
    }
    waitFor(cmd);
    return (cmd.GPUEndTime - cmd.GPUStartTime) * 1000;
}
- (BOOL)gridMatchesRebuild {
    // Verification only. Compare all mass and momentum cells after motion
    // with a fresh, independent scatter of the ten million current particles.
    Cmd cmd = [queue commandBuffer];
    Buf check = [dev newBufferWithLength:sums.length options:MTLResourceStorageModeShared];
    Buf copy = [dev newBufferWithLength:sums.length options:MTLResourceStorageModeShared];
    require(check && copy, @"Missing grid verification buffers");
    __auto_type blit = [cmd blitCommandEncoder];
    [blit copyFromBuffer:sums sourceOffset:0 toBuffer:copy destinationOffset:0 size:sums.length];
    [blit fillBuffer:check range:NSMakeRange(0, sums.length) value:0];
    [blit endEncoding];
    launchKernel(cmd, deposit, particles, @[ drops, check ], @[], &frame, -1);
    waitFor(cmd);
    return !memcmp(check.contents, copy.contents, sums.length);
}
- (NSData *)sampleDrops {
    size_t size = MIN(n, 32768u) * sizeof(F) * 2;
    Buf buf = [dev newBufferWithLength:size options:MTLResourceStorageModeShared];
    Cmd c = [queue commandBuffer];
    __auto_type e = [c blitCommandEncoder];
    [e copyFromBuffer:drops sourceOffset:0 toBuffer:buf destinationOffset:0 size:size];
    [e endEncoding];
    waitFor(c);
    return [NSData dataWithBytes:buf.contents length:size];
}
@end
