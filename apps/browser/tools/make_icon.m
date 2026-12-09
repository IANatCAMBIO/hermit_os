/*
 * make_icon — draw Browser's icon: a globe with meridians and parallels on
 * a rounded square, as a 1024 px PNG.  The Makefile renders the iconset
 * from it, so the artwork is code, not a binary in the repository.
 *
 *   make_icon <output.png>
 *
 * Output: exit status 0 when the file was written, 1 otherwise.
 */

#import <Cocoa/Cocoa.h>

/* The canvas and the artwork's geometry, in pixels.                         */
static const CGFloat canvas    = 1024.0;
static const CGFloat inset     = 100.0;     /* the rounded square, in from the edge */
static const CGFloat radius    = 180.0;     /* its corners                            */
static const CGFloat globe_r   = 300.0;     /* the globe                              */
static const CGFloat line_w    = 22.0;      /* meridians and parallels                */

/*
 * draw — the artwork into the current graphics context.
 */
static void
draw(void)
{
    NSRect square = NSMakeRect(inset, inset, canvas - 2 * inset, canvas - 2 * inset);
    NSBezierPath *plate = [NSBezierPath bezierPathWithRoundedRect:square xRadius:radius yRadius:radius];
    NSGradient *sky = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.10 green:0.42 blue:0.86 alpha:1]
                                                    endingColor:[NSColor colorWithSRGBRed:0.04 green:0.20 blue:0.52 alpha:1]];
    [sky drawInBezierPath:plate angle:-90];

    NSPoint c = NSMakePoint(canvas / 2, canvas / 2);
    NSRect  globe = NSMakeRect(c.x - globe_r, c.y - globe_r, 2 * globe_r, 2 * globe_r);
    [[NSColor colorWithSRGBRed:0.93 green:0.96 blue:1.0 alpha:1] setStroke];
    NSBezierPath *outline = [NSBezierPath bezierPathWithOvalInRect:globe];
    outline.lineWidth = line_w * 1.3;
    [outline stroke];

    /* Meridians: ellipses narrowing toward the centre line.                 */
    for (CGFloat k = 1.0 / 3; k < 1.0; k += 1.0 / 3) {
        NSBezierPath *m = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - globe_r * k, c.y - globe_r, 2 * globe_r * k, 2 * globe_r)];
        m.lineWidth = line_w;
        [m stroke];
    }
    NSBezierPath *axis = [NSBezierPath bezierPath];
    [axis moveToPoint:NSMakePoint(c.x, c.y - globe_r)];
    [axis lineToPoint:NSMakePoint(c.x, c.y + globe_r)];
    axis.lineWidth = line_w;
    [axis stroke];

    /* Parallels: the equator and two each side.                             */
    for (CGFloat lat = -2; lat <= 2; lat += 1) {
        CGFloat y    = c.y + lat * globe_r / 3;
        CGFloat half = sqrt(globe_r * globe_r - (y - c.y) * (y - c.y));
        NSBezierPath *p = [NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(c.x - half, y)];
        [p lineToPoint:NSMakePoint(c.x + half, y)];
        p.lineWidth = line_w;
        [p stroke];
    }
}

/*
 * main — render and write.
 *
 * Inputs:
 *   argc, argv — the output path
 *
 * Output:
 *   0 on success, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    if (argc != 2) {
        fprintf(stderr, "usage: make_icon <output.png>\n");
        return 1;
    }
    @autoreleasepool {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
            initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)canvas pixelsHigh:(NSInteger)canvas bitsPerSample:8
                     samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
                         bytesPerRow:0 bitsPerPixel:0];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = context;
        draw();
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        if (![png writeToFile:@(argv[1]) atomically:YES]) {
            fprintf(stderr, "make_icon: cannot write %s\n", argv[1]);
            return 1;
        }
    }
    return 0;
}
