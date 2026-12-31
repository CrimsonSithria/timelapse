#pragma once
#import <MetalKit/MetalKit.h>
#include "Engine.h"
typedef id<MTLTexture> Tex;
typedef id<MTLBuffer> Buf;
typedef id<MTLCommandBuffer> Cmd;
typedef id<MTLComputePipelineState> Pipeline;
static const MTLPixelFormat outputFormat = MTLPixelFormatBGRA8Unorm_sRGB;
@interface Renderer : NSObject
@property(atomic) double gpuMS;
@property(atomic, strong) NSError *failure;
- (instancetype)initWithDevice:(id<MTLDevice>)d resources:(NSString *)resources;
- (void)reset;
- (Tex)offscreen:(int)width height:(int)height;
- (double)render:(const World *)w
           ticks:(unsigned)ticks
          target:(Tex)target
        drawable:(id<MTLDrawable>)drawable
          sample:(unsigned)sampleIndex;
- (BOOL)gridMatchesRebuild;
- (NSData *)sampleDrops;
- (NSUInteger)triangleCount;
- (void)drain;
@end
int verifyGame(Renderer *renderer, NSString *dir, bool stress, bool clip);
void drawGameHUD(World *w, void *bgra, size_t width, size_t height);
