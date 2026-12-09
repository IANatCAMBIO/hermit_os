/*
 * make_icon.m — build-time tool: writes the app icon set (the ace of spades
 * card, upright and centred with a soft shadow) as PNGs for iconutil. Each
 * size is rendered from the font with card_render, never scaled from a
 * bitmap, so every size is sharp.
 *
 * Usage: make_icon <output.iconset directory>
 */
#import <AppKit/AppKit.h>

#import "card_images.h"

#define ACE_OF_SPADES 0
#define CARD_SHARE 0.86 /* card height as a share of the icon canvas */

/*
 * write_icon — render one icon image and save it as a PNG.
 *
 * Inputs:
 *   pixels — width and height of the image
 *   path   — file to write
 *
 * Output:
 *   YES on success, NO if the file could not be written.
 */
static BOOL
write_icon(NSInteger pixels, NSString *path)
{
    NSSize card = card_size();
    CGFloat height = pixels * CARD_SHARE;
    CGFloat width = height * card.width / card.height;
    NSRect rect = NSMakeRect((pixels - width) / 2, (pixels - height) / 2, width, height);
    NSBitmapImageRep *ace = card_render(ACE_OF_SPADES, height / card.height);
    NSBitmapImageRep *icon = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                      pixelsWide:pixels
                                                                      pixelsHigh:pixels
                                                                   bitsPerSample:8
                                                                 samplesPerPixel:4
                                                                        hasAlpha:YES
                                                                        isPlanar:NO
                                                                  colorSpaceName:NSDeviceRGBColorSpace
                                                                     bytesPerRow:0
                                                                    bitsPerPixel:0];
    NSShadow *shadow = [[NSShadow alloc] init];

    shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.35];
    shadow.shadowBlurRadius = pixels * 0.02;
    shadow.shadowOffset = NSMakeSize(0, -pixels * 0.01);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:icon];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [shadow set];
    [ace drawInRect:rect];
    [NSGraphicsContext restoreGraphicsState];
    return [[icon representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

/*
 * main — write every size iconutil expects into the given .iconset.
 *
 * Inputs:
 *   argv[1] — output directory (created if missing)
 *
 * Output:
 *   0 on success, 1 on bad usage or a failed write.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: make_icon <output.iconset>\n");
            return 1;
        }

        NSString *dir = @(argv[1]);
        const int points[] = { 16, 32, 128, 256, 512 };

        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        for (size_t i = 0; i < sizeof(points) / sizeof(points[0]); i++) {
            for (int scale = 1; scale <= 2; scale++) {
                NSString *name = [NSString stringWithFormat:@"icon_%dx%d%@.png", points[i], points[i], scale == 2 ? @"@2x" : @""];

                if (!write_icon(points[i] * scale, [dir stringByAppendingPathComponent:name])) {
                    fprintf(stderr, "make_icon: cannot write %s\n", name.UTF8String);
                    return 1;
                }
            }
        }
    }
    return 0;
}
