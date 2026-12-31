
#import <Cocoa/Cocoa.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 2)
            return 1;
        NSString *folder = @(argv[1]);
        for (NSNumber *number in @[ @16, @32, @128, @256, @512 ])
            for (int scale = 1; scale <= 2; scale++) {
                int base = number.intValue;
                int px = base * scale;
                NSBitmapImageRep *image =
                    [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                            pixelsWide:px
                                                            pixelsHigh:px
                                                         bitsPerSample:8
                                                       samplesPerPixel:4
                                                              hasAlpha:YES
                                                              isPlanar:NO
                                                        colorSpaceName:NSDeviceRGBColorSpace
                                                           bytesPerRow:0
                                                          bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                [NSGraphicsContext
                    setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:image]];
                NSAffineTransform *t = [NSAffineTransform transform];
                [t scaleBy:(CGFloat)px / 1024];
                [t concat];
                NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(80, 80, 864, 864)
                                                                     xRadius:188
                                                                     yRadius:188];
                NSColor *dark = [NSColor colorWithSRGBRed:.019 green:.07 blue:.11 alpha:1];
                NSColor *blue = [NSColor colorWithSRGBRed:.08 green:.32 blue:.38 alpha:1];
                [[[NSGradient alloc] initWithStartingColor:dark endingColor:blue] drawInBezierPath:tile
                                                                                             angle:77];
                [NSGraphicsContext saveGraphicsState];
                [tile addClip];
                NSAffineTransform *skew = [NSAffineTransform transform];
                [skew setTransformStruct:(NSAffineTransformStruct){1, 0, .14, 1, -72, 0}];
                [skew concat];
                [[NSColor colorWithSRGBRed:1 green:.73 blue:.18 alpha:1] setFill];
                for (float y = 238; y <= 710; y += 472)
                    NSRectFill(NSMakeRect(260, y, 504, 76));
                for (int i = -1; i <= 1; i += 2) {
                    NSBezierPath *path = [NSBezierPath bezierPath];
                    [path moveToPoint:NSMakePoint(512 - 241 * i, 673)];
                    [path lineToPoint:NSMakePoint(512 - 103 * i, 673)];
                    [path lineToPoint:NSMakePoint(512 + 241 * i, 351)];
                    [path lineToPoint:NSMakePoint(512 + 103 * i, 351)];
                    [path closePath];
                    [path fill];
                }
                [NSGraphicsContext restoreGraphicsState];
                [NSGraphicsContext restoreGraphicsState];
                NSString *file =
                    [NSString stringWithFormat:@"icon_%dx%d%@.png", base, base, scale == 2 ? @"@2x" : @""];
                NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                if (![png writeToFile:[folder stringByAppendingPathComponent:file] atomically:YES])
                    return 1;
            }
    }
}
