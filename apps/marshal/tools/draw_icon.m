/*
 * draw_icon.m — draws Marshal's icon, a brass marshal's badge: a five-pointed
 * star in a ring, on a transparent background.
 *
 *   make icon      (writes resources/app_icon.png)
 */
#import <Cocoa/Cocoa.h>

static const CGFloat size_px = 1024.0;
static const CGFloat centre  = 512.0;
static const CGFloat tip_r   = 400.0;   /* the star's points, from the centre  */
static const CGFloat notch_r = 172.0;   /* its inner corners                   */
static const CGFloat ball_r  = 40.0;    /* the ball at each point              */
static const CGFloat ring_r  = 338.0;   /* the ring's middle                   */
static const CGFloat ring_w  = 74.0;
static const CGFloat boss_r  = 122.0;   /* the disc in the middle              */

/*
 * rgb — a colour.
 *
 * Inputs:
 *   hex — 0xRRGGBB
 *
 * Output:
 *   the colour.
 */
static NSColor *
rgb(unsigned hex)
{
    return [NSColor colorWithSRGBRed:((hex >> 16) & 255) / 255.0 green:((hex >> 8) & 255) / 255.0
                                blue:(hex & 255) / 255.0 alpha:1.0];
}

/*
 * at — a point by its angle and distance from the badge's centre.
 *
 * Inputs:
 *   step   — the angle, in tenths of a turn, clockwise from the top
 *   radius — the distance
 *
 * Output:
 *   the point.
 */
static NSPoint
at(int step, CGFloat radius)
{
    CGFloat angle = M_PI / 2 - step * M_PI / 5;

    return NSMakePoint(centre + radius * cos(angle), centre + radius * sin(angle));
}

/*
 * disc — a circle around a point.
 *
 * Inputs:
 *   middle — the point
 *   radius — the circle's
 *
 * Output:
 *   the path.
 */
static NSBezierPath *
disc(NSPoint middle, CGFloat radius)
{
    return [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(middle.x - radius, middle.y - radius, 2 * radius,
                                                             2 * radius)];
}

/*
 * metal — fill a shape as brass lit from the top left, with a dark edge.
 *
 * Inputs:
 *   path  — the shape
 *   light — its colour at the top left
 *   dark  — and at the bottom right
 *   edge  — the edge's width
 */
static void
metal(NSBezierPath *path, unsigned light, unsigned dark, CGFloat edge)
{
    [[[NSGradient alloc] initWithStartingColor:rgb(light) endingColor:rgb(dark)] drawInBezierPath:path angle:-50];
    path.lineWidth = edge;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [rgb(0x3b2406) setStroke];
    [path stroke];
}

/*
 * draw_star — the star: ten facets, each point's left one light and its
 * right one dark, as a cut one's are.
 */
static void
draw_star(void)
{
    NSBezierPath *outline = [NSBezierPath bezierPath];

    for (int i = 0; i < 10; i++) {
        NSPoint point = at(i, i % 2 == 0 ? tip_r : notch_r);

        if (i == 0) {
            [outline moveToPoint:point];
        } else {
            [outline lineToPoint:point];
        }
    }
    [outline closePath];
    metal(outline, 0xf6d778, 0xa8700f, 26);
    for (int i = 0; i < 10; i += 2) {
        for (int side = -1; side <= 1; side += 2) {
            NSBezierPath *facet = [NSBezierPath bezierPath];
            NSPoint notch = at(i + side, notch_r);
            /* The light comes from the top left. */
            CGFloat lit = (centre - notch.x + (notch.y - centre)) / (2 * notch_r) - side * 0.25;

            [facet moveToPoint:NSMakePoint(centre, centre)];
            [facet lineToPoint:at(i, tip_r)];
            [facet lineToPoint:notch];
            [facet closePath];
            [[rgb(0xb0760f) blendedColorWithFraction:MAX(0.0, MIN(1.0, 0.5 + lit * 0.55)) ofColor:rgb(0xffeaa0)]
                setFill];
            [facet fill];
        }
    }
}

/*
 * draw_badge — the whole badge, back to front.
 */
static void
draw_badge(void)
{
    NSShadow *shadow = [[NSShadow alloc] init];
    NSBezierPath *ring = disc(NSMakePoint(centre, centre), ring_r + ring_w / 2);
    NSBezierPath *keyhole;

    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.45];
    shadow.shadowBlurRadius = 26;
    shadow.shadowOffset = NSMakeSize(0, -14);
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    CGContextBeginTransparencyLayer(NSGraphicsContext.currentContext.CGContext, NULL);

    [ring appendBezierPath:disc(NSMakePoint(centre, centre), ring_r - ring_w / 2)];
    ring.windingRule = NSWindingRuleEvenOdd;
    metal(ring, 0xf3cf6a, 0x8a5608, 16);
    for (int i = 0; i < 60; i++) {   /* the studs around the ring */
        CGFloat angle = i * M_PI / 30;

        [rgb(i % 2 == 0 ? 0x6d4407 : 0xffe9a3) setFill];
        [disc(NSMakePoint(centre + ring_r * cos(angle), centre + ring_r * sin(angle)), 8) fill];
    }
    draw_star();
    for (int i = 0; i < 10; i += 2) {
        metal(disc(at(i, tip_r), ball_r), 0xffeeb0, 0x96600a, 16);
    }
    metal(disc(NSMakePoint(centre, centre), boss_r), 0xffe9a0, 0x9a640c, 16);
    metal(disc(NSMakePoint(centre, centre), boss_r - 26), 0x3f6fa8, 0x16304f, 10);

    /* What the badge guards: a keyhole. */
    keyhole = [NSBezierPath bezierPath];
    [keyhole moveToPoint:NSMakePoint(centre - 13, centre + 10)];
    [keyhole lineToPoint:NSMakePoint(centre - 28, centre - 52)];
    [keyhole lineToPoint:NSMakePoint(centre + 28, centre - 52)];
    [keyhole lineToPoint:NSMakePoint(centre + 13, centre + 10)];
    [keyhole closePath];
    [rgb(0xffe9a0) setFill];
    [keyhole fill];
    [disc(NSMakePoint(centre, centre + 22), 30) fill];

    CGContextEndTransparencyLayer(NSGraphicsContext.currentContext.CGContext);
    [NSGraphicsContext restoreGraphicsState];
}

/*
 * main — draw the icon into a PNG.
 *
 * Inputs:
 *   argc, argv — the file to write
 *
 * Output:
 *   0, or 1 if it could not be written.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        NSBitmapImageRep *bitmap;

        if (argc != 2) {
            fprintf(stderr, "usage: draw_icon <file.png>\n");
            return 1;
        }
        bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size_px
                                                         pixelsHigh:(NSInteger)size_px bitsPerSample:8
                                                    samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                     colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0
                                                       bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        draw_badge();
        [NSGraphicsContext restoreGraphicsState];
        if (![[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:@(argv[1])
                                                                                        atomically:YES]) {
            fprintf(stderr, "draw_icon: could not write %s\n", argv[1]);
            return 1;
        }
    }
    return 0;
}
