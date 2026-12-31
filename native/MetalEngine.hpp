#pragma once
#import <MetalKit/MetalKit.h>
#include "World.hpp"
#include "Sizes.h"
namespace tl {
using Tex = id<MTLTexture>;
using Buf = id<MTLBuffer>;
using Cmd = id<MTLCommandBuffer>;
using Pipeline = id<MTLComputePipelineState>;
constexpr MTLPixelFormat outputFormat = MTLPixelFormatBGRA8Unorm_sRGB;

class MetalEngine {
    id<MTLDevice> dev;
    id<MTLCommandQueue> queue;
    id<MTLLibrary> lib;
    Pipeline seedWater, deposit, normalizeGrid, advanceWater, waterLight, aerate, oceanClock;
    Pipeline seedFlame, burn, divergence, jacobi, projectFlow, traceScene;
    id<MTLRenderPipelineState> tone, spray;
    id<MTLAccelerationStructure> acceleration = nil;
    Buf drops, sums, triangles, scratch;
    Tex surfaces[SURFACE_COUNT];
    Tex field, phases, light, mistNoise, ages, env, storm, hdr, foam[2], gas[2], velocity, flow, div,
        pressure[2];
    Geometry mesh;
    static constexpr unsigned n = WATER_PARTICLES;
    unsigned pass = 0, foamPass = 0;
    size_t previousFaces = 0;
    unsigned refits = 0;
    bool needsSeed = true;
    Frame frame{}, lastPose{};
    Tex texture(MTLPixelFormat format, int w, int h, int depth = 1);
    void scatter(Cmd cmd);
    std::vector<uint16_t> readVolume(Tex volume, MTLSize size, unsigned channels);
    void fireTick(Cmd cmd);
    void buildAS(Cmd cmd, const World &world);
    void simulate(Cmd cmd, int ticks);
    void draw(Cmd cmd, Tex output);
    void dispatch(Cmd cmd, Pipeline kernel, MTLSize size, std::initializer_list<Buf> buffers,
                  std::initializer_list<Tex> textures, int frameSlot = -1);

  public:
    MetalEngine(id<MTLDevice> device, NSString *resources);
    void reset() {
        needsSeed = true;
        previousFaces = 0;
    }
    double render(const World &w, unsigned ticks, Tex target, id<MTLDrawable> drawable = nil,
                  unsigned sampleIndex = 0);
    unsigned count() const { return n; }
    size_t triangleCount() const { return mesh.vertices.size() / 3; }
    bool gridMatchesRebuild();
    std::vector<F> sampleDrops();
    std::vector<uint16_t> readGas();
    std::vector<uint16_t> readFoam();
    Tex offscreen(int width, int height);
};
} // namespace tl
