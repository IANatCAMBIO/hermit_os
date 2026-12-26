/*
 * graph_view.m — a small graph over time.
 */
#import "graph_view.h"

#import "shared_ui.h"

#include "look.h"

@implementation graph_view {
    NSString *_title;
    NSArray<NSString *> *_names;
    const shared_color_t *_colours;
    NSString *(^_format)(double value);
    NSMutableArray<NSArray<NSNumber *> *> *_samples;    /* oldest first */
    CGFloat _mouse_x;                                   /* below 0: not over the graph */
}

/*
 * init_with_title:names:colours:format: — see graph_view.h.
 */
- (instancetype)
init_with_title:(NSString *)title names:(NSArray<NSString *> *)names colours:(const shared_color_t *)colours
format:(NSString *(^)(double value))format
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }
    _title = [title copy];
    _names = [names copy];
    _colours = colours;
    _format = [format copy];
    _samples = [NSMutableArray array];
    _mouse_x = -1;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [self.heightAnchor constraintEqualToConstant:look_graph_h].active = YES;
    [self addTrackingArea:[[NSTrackingArea alloc]
                              initWithRect:NSZeroRect
                                   options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                           NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil]];
    return self;
}

/*
 * add: — see graph_view.h.
 */
- (void)
add:(NSArray<NSNumber *> *)values
{
    [_samples addObject:values];
    if (_samples.count > look_samples_max) {
        [_samples removeObjectAtIndex:0];
    }
    self.needsDisplay = YES;
}

/*
 * mouseMoved: — show the values of the moment under the mouse.
 *
 * Inputs:
 *   event — the event
 */
- (void)
mouseMoved:(NSEvent *)event
{
    _mouse_x = [self convertPoint:event.locationInWindow fromView:nil].x;
    self.needsDisplay = YES;
}

/*
 * mouseExited: — show the values now again.
 *
 * Inputs:
 *   event — the event
 */
- (void)
mouseExited:(NSEvent *)event
{
    _mouse_x = -1;
    self.needsDisplay = YES;
}

/* ── Drawing ────────────────────────────────────────────────────────────── */

/*
 * text_attributes — how the graph's text looks.
 *
 * Inputs:
 *   colour — its colour
 *
 * Output: the attributes.
 */
static NSDictionary *
text_attributes(NSColor *colour)
{
    return @{ NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:look_graph_font
                                                                     weight:NSFontWeightRegular],
              NSForegroundColorAttributeName : colour };
}

/*
 * round_top — the top of the scale: 1, 2 or 5 and noughts.
 *
 * Inputs:
 *   highest — the highest value shown
 *
 * Output: the least such number that is no lower, and at least 10.
 */
static double
round_top(double highest)
{
    double unit = pow(10, floor(log10(fmax(highest, 10))));
    double steps = fmax(highest, 10) / unit;

    return unit * (steps <= 1 ? 1 : steps <= 2 ? 2 : steps <= 5 ? 5 : 10);
}

/*
 * plot — where the lines go.
 *
 * Output: the rectangle.
 */
- (NSRect)
plot
{
    return NSMakeRect(0, 1, NSWidth(self.bounds) - look_graph_scale_w, NSHeight(self.bounds) - look_graph_title_h - 1);
}

/*
 * x_of: — where a sample is: the newest at the right edge.
 *
 * Inputs:
 *   index — the sample
 *
 * Output: its x.
 */
- (CGFloat)
x_of:(NSInteger)index
{
    NSRect plot = [self plot];
    CGFloat step = NSWidth(plot) / (look_samples_max - 1);

    return NSMaxX(plot) - ((NSInteger)_samples.count - 1 - index) * step;
}

/*
 * pointed_sample — the sample whose values are shown.
 *
 * Output: the one nearest the mouse, or the newest; -1 if there is none.
 */
- (NSInteger)
pointed_sample
{
    NSInteger newest = (NSInteger)_samples.count - 1;
    CGFloat step = NSWidth([self plot]) / (look_samples_max - 1);

    if (_mouse_x < 0 || newest < 0) {
        return newest;
    }
    return MAX(0, MIN(newest, newest - (NSInteger)lround((NSMaxX([self plot]) - _mouse_x) / step)));
}

/*
 * drawRect: — the title and values, the scale, the lines.
 *
 * Inputs:
 *   dirty — not used: it is all drawn
 */
- (void)
drawRect:(NSRect)dirty
{
    NSRect plot = [self plot];
    NSInteger shown = [self pointed_sample];
    double top = 0;

    for (NSArray<NSNumber *> *sample in _samples) {
        for (NSNumber *value in sample) {
            top = fmax(top, value.doubleValue);
        }
    }
    top = round_top(top);
    [self draw_title:shown];

    /* The scale: the top, the middle and nothing. */
    for (int i = 0; i <= 2; i++) {
        CGFloat y = NSMinY(plot) + NSHeight(plot) * i / 2;
        CGFloat text_y = MIN(y - look_graph_font / 2 - 2, NSMaxY(plot) - look_graph_font);

        [NSColor.separatorColor setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(plot), y - (i == 2), NSWidth(plot), 1),
                                 NSCompositingOperationSourceOver);
        [_format(top * i / 2) drawAtPoint:NSMakePoint(NSMaxX(plot) + 6, MAX(0, text_y))
                           withAttributes:text_attributes(NSColor.secondaryLabelColor)];
    }
    if (_mouse_x >= 0 && shown >= 0) {
        [NSColor.tertiaryLabelColor setFill];
        NSRectFillUsingOperation(NSMakeRect([self x_of:shown], NSMinY(plot), 1, NSHeight(plot)),
                                 NSCompositingOperationSourceOver);
    }
    for (NSUInteger line = 0; line < _names.count && _samples.count > 1; line++) {
        NSBezierPath *path = [NSBezierPath bezierPath];

        for (NSInteger i = 0; i < (NSInteger)_samples.count; i++) {
            double value = _samples[(NSUInteger)i][line].doubleValue;
            NSPoint point = NSMakePoint([self x_of:i], NSMinY(plot) + NSHeight(plot) * value / top);

            i == 0 ? [path moveToPoint:point] : [path lineToPoint:point];
        }
        path.lineWidth = look_graph_line;
        path.lineJoinStyle = NSLineJoinStyleRound;
        [shared_ui_color(_colours[line]) setStroke];
        [path stroke];
    }
}

/*
 * draw_title: — the title, then each line's dot, name and value.
 *
 * Inputs:
 *   shown — the sample whose values to give, or -1
 */
- (void)
draw_title:(NSInteger)shown
{
    CGFloat y = NSHeight(self.bounds) - look_graph_title_h + 5;
    NSAttributedString *title = [[NSAttributedString alloc]
        initWithString:_title
            attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:look_graph_font],
                          NSForegroundColorAttributeName : NSColor.labelColor }];
    CGFloat x = title.size.width + look_activity_inset;

    [title drawAtPoint:NSMakePoint(0, y)];
    for (NSUInteger line = 0; line < _names.count; line++) {
        NSString *value = shown >= 0 ? _format(_samples[(NSUInteger)shown][line].doubleValue) : @"–";
        NSAttributedString *text = [[NSAttributedString alloc]
            initWithString:[NSString stringWithFormat:@"%@  %@", _names[line], value]
                attributes:text_attributes(NSColor.labelColor)];

        [shared_ui_color(_colours[line]) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y + 3, look_graph_key, look_graph_key)] fill];
        [text drawAtPoint:NSMakePoint(x + look_graph_key + 5, y)];
        x += look_graph_key + 5 + text.size.width + look_activity_inset;
    }
}

/* ── Accessibility ──────────────────────────────────────────────────────── */

/*
 * isAccessibilityElement — VoiceOver reads the graph as one thing.
 *
 * Output: YES.
 */
- (BOOL)
isAccessibilityElement
{
    return YES;
}

/*
 * accessibilityRole — an image.
 *
 * Output: the role.
 */
- (NSAccessibilityRole)
accessibilityRole
{
    return NSAccessibilityImageRole;
}

/*
 * accessibilityLabel — the title and the values now.
 *
 * Output: e.g. "Processor: Drives 2%, macOS File Provider 11%".
 */
- (NSString *)
accessibilityLabel
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];

    for (NSUInteger line = 0; line < _names.count && _samples.count > 0; line++) {
        [parts addObject:[NSString stringWithFormat:@"%@ %@", _names[line],
                                                    _format(_samples.lastObject[line].doubleValue)]];
    }
    return [NSString stringWithFormat:@"%@: %@", _title, [parts componentsJoinedByString:@", "]];
}

@end
