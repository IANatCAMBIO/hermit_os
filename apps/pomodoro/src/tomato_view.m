/*
 * tomato_view.m — see tomato_view.h.
 */
#import "tomato_view.h"

/* The drawing is made in its own units, y up, and scaled to the view.  The
 * tomato is a ball, a little squashed, seen from slightly above; what is on
 * it is placed by longitude and latitude, and so follows its curve. */
static const CGFloat art_w = 100.0, art_h = 98.0;
static const NSPoint middle = { 50.0, 44.0 };
static const CGFloat half_w = 46.0, half_h = 42.0;
static const double tilt = 15.0 * M_PI / 180.0;
static const CGFloat ink_w = 2.5, fine_ink_w = 1.6;
static const uint32_t ink = 0x2a120c, cream = 0xf7e6c4;

/* Latitudes, in degrees: the seam is the equator. */
static const double mark_low = 9.0, mark_short = 20.0, mark_long = 28.0;
static const double pointer_low = -27.0, pointer_high = -11.0, pointer_half = 8.0;
static const double leaf_tip = 60.0, leaf_notch = 76.0;
static const int leaf_count = 7;

static const double mark_step = 9.0;            /* degrees between two marks: one second */
static const int marks_in_view = 10;            /* to either side of the pointer         */
static const CGFloat mark_w = 4.0;
static const NSTimeInterval frame_s = 1.0 / 20.0;

/*
 * color — a colour of the artwork: the same in light and dark, as the icon.
 *
 * Inputs:
 *   rgb — 0xRRGGBB
 *
 * Output:
 *   the colour.
 */
static NSColor *
color(uint32_t rgb)
{
    return [NSColor colorWithSRGBRed:(rgb >> 16 & 0xff) / 255.0 green:(rgb >> 8 & 0xff) / 255.0
                                blue:(rgb & 0xff) / 255.0 alpha:1];
}

/*
 * on_ball — where a point of the ball's surface is in the drawing.  One round
 * the back is put on the outline, where the surface goes out of sight.
 *
 * Inputs:
 *   longitude — degrees, 0 at the front, growing to the right
 *   latitude  — degrees, 0 at the seam, growing upwards
 *
 * Output:
 *   the point.
 */
static NSPoint
on_ball(double longitude, double latitude)
{
    double lon = longitude * M_PI / 180, lat = latitude * M_PI / 180;
    double x = cos(lat) * sin(lon), height = sin(lat), front = cos(lat) * cos(lon);
    double y = height * cos(tilt) - front * sin(tilt);

    if (height * sin(tilt) + front * cos(tilt) < 0) {
        double out = hypot(x, y);

        x /= out;
        y /= out;
    }
    return NSMakePoint(middle.x + half_w * x, middle.y + half_h * y);
}

/*
 * seam — the line the upper half turns on.
 *
 * Output:
 *   the path.
 */
static NSBezierPath *
seam(void)
{
    NSBezierPath *path = [NSBezierPath bezierPath];

    [path moveToPoint:on_ball(-90, 0)];
    for (int longitude = -85; longitude <= 90; longitude += 5) {
        [path lineToPoint:on_ball(longitude, 0)];
    }
    path.lineWidth = fine_ink_w;
    return path;
}

/*
 * leaves — the leaves, lying on the top: a ring of points with round notches.
 *
 * Output:
 *   the path.
 */
static NSBezierPath *
leaves(void)
{
    NSBezierPath *path = [NSBezierPath bezierPath];

    for (int longitude = 0; longitude < 360; longitude += 2) {
        double off_tip = fabs(sin(longitude * leaf_count / 2.0 * M_PI / 180));
        NSPoint point = on_ball(longitude, leaf_notch - (leaf_notch - leaf_tip) * pow(1 - off_tip, 1.4));

        if (longitude == 0) {
            [path moveToPoint:point];
        } else {
            [path lineToPoint:point];
        }
    }
    [path closePath];
    path.lineJoinStyle = NSLineJoinStyleRound;
    path.lineWidth = 2 * fine_ink_w;            /* the inner half is painted over */
    return path;
}

/*
 * draw_marks — the marks on the front.  The mark for a second is at the
 * pointer when that many are left; those for more are to its left.
 *
 * Inputs:
 *   left — the seconds left
 */
static void
draw_marks(double left)
{
    int first = MAX(0, (int)ceil(left) - marks_in_view);

    [color(cream) set];
    for (int second = first; second < left + marks_in_view; second++) {
        double longitude = (left - second) * mark_step;
        double high = second % 2 == 0 ? mark_long : mark_short;
        NSBezierPath *mark = [NSBezierPath bezierPath];

        [mark moveToPoint:on_ball(longitude, mark_low)];
        [mark lineToPoint:on_ball(longitude, (mark_low + high) / 2)];
        [mark lineToPoint:on_ball(longitude, high)];
        mark.lineCapStyle = NSLineCapStyleRound;
        mark.lineJoinStyle = NSLineJoinStyleRound;
        mark.lineWidth = MAX(mark_w * cos(longitude * M_PI / 180), 0.4);
        [mark stroke];
    }
}

/*
 * draw_stalk — the stalk, in profile: drawn before the tomato, which hides
 * its foot.
 */
static void
draw_stalk(void)
{
    NSBezierPath *stalk = [NSBezierPath bezierPath];

    [stalk moveToPoint:NSMakePoint(middle.x, middle.y + half_h - 4)];
    [stalk curveToPoint:NSMakePoint(middle.x + 2.5, middle.y + half_h + 5.5)
          controlPoint1:NSMakePoint(middle.x, middle.y + half_h + 1)
          controlPoint2:NSMakePoint(middle.x + 1, middle.y + half_h + 4)];
    stalk.lineCapStyle = NSLineCapStyleRound;
    [color(ink) set];
    stalk.lineWidth = 4 + 2 * fine_ink_w;
    [stalk stroke];
    [color(0x3b7a28) set];
    stalk.lineWidth = 4;
    [stalk stroke];
}

@implementation tomato_view {
    NSTimer *_frames;               /* nil unless turning */
}

/*
 * dealloc — stop the frames.
 */
- (void)
dealloc
{
    [_frames invalidate];
}

/*
 * setTurning: — start or stop turning.  Nothing is drawn while the window
 * is out of sight.
 *
 * Inputs:
 *   turning — see tomato_view.h
 */
- (void)
setTurning:(BOOL)turning
{
    __weak tomato_view *weak_self = self;

    self.needsDisplay = YES;
    if (turning == _turning) {
        return;
    }
    _turning = turning;
    [_frames invalidate];
    _frames = nil;
    if (turning) {
        _frames = [NSTimer timerWithTimeInterval:frame_s repeats:YES block:^(NSTimer *timer) {
            if ((weak_self.window.occlusionState & NSWindowOcclusionStateVisible) != 0) {
                weak_self.needsDisplay = YES;
            }
        }];
        _frames.tolerance = frame_s / 5;
        [NSRunLoop.mainRunLoop addTimer:_frames forMode:NSRunLoopCommonModes];
    }
}

/*
 * drawRect: — the whole tomato.
 *
 * Inputs:
 *   dirty — ignored; it is small
 */
- (void)
drawRect:(NSRect)dirty
{
    double left = _seconds_left == nil ? 0 : _seconds_left();
    NSAffineTransform *to_view = [NSAffineTransform transform];
    CGFloat fit = MIN(self.bounds.size.width / art_w, self.bounds.size.height / art_h);
    NSBezierPath *body = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(middle.x - half_w, middle.y - half_h,
                                                                           2 * half_w, 2 * half_h)];
    NSBezierPath *star = leaves(), *pointer = [NSBezierPath bezierPath];
    NSGradient *skin = [[NSGradient alloc] initWithColors:@[ color(0xf0553c), color(0xd42a1e), color(0x9c1512) ]];

    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        left = ceil(left);          /* a step each second instead of a glide */
    }
    [to_view translateXBy:(self.bounds.size.width - art_w * fit) / 2 yBy:0];
    [to_view scaleBy:fit];
    [to_view concat];

    draw_stalk();
    [skin drawInBezierPath:body angle:-50];
    draw_marks(left);
    [pointer moveToPoint:on_ball(-pointer_half, pointer_low)];
    [pointer lineToPoint:on_ball(pointer_half, pointer_low)];
    [pointer lineToPoint:on_ball(0, pointer_high)];
    [pointer closePath];
    [pointer fill];             /* in the marks' colour */

    [color(ink) set];
    [seam() stroke];
    body.lineWidth = ink_w;
    [body stroke];
    [star stroke];
    [color(0x4f9a34) set];
    [star fill];
}

@end
