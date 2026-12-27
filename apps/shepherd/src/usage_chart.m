/*
 * usage_chart.m — a graph of the tokens used on each of the last days.
 */
#import "usage_chart.h"

#import "shared_look.h"
#import "shared_ui.h"

#include "look.h"

@interface usage_chart () <NSViewToolTipOwner>
@end

@implementation usage_chart

/*
 * init — see usage_chart.h.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self != nil) {
        _days = @[];
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self.heightAnchor constraintEqualToConstant:look_chart_h].active = YES;
    }
    return self;
}

/*
 * setDays: — see usage_chart.h.
 */
- (void)
setDays:(NSArray<usage_day *> *)days
{
    _days = [days copy];
    self.needsDisplay = YES;
}

/*
 * band_width — the width a day has.
 *
 * Output: the width.
 */
- (CGFloat)
band_width
{
    return MIN(look_chart_band_w, NSWidth(self.bounds) / look_chart_days);
}

/*
 * setFrameSize: — the hover text is wherever the days are.
 *
 * Inputs:
 *   size — the new size
 */
- (void)
setFrameSize:(NSSize)size
{
    [super setFrameSize:size];
    [self removeAllToolTips];
    [self addToolTipRect:NSMakeRect(0, 0, [self band_width] * look_chart_days, size.height - look_chart_title_h)
                   owner:self userData:NULL];
}

/*
 * text_of: — a day and its exact number, in words.
 *
 * Inputs:
 *   day — the day
 *
 * Output: e.g. "Sunday, Dec 27: 24,609 tokens".
 */
static NSString *
text_of(usage_day *day)
{
    return [NSString stringWithFormat:@"%@: %@ tokens",
                                      shared_ui_format_date((int64_t)day.date.timeIntervalSince1970, @"EEEE, MMM d"),
                                      token_exact_text(day.tokens)];
}

/*
 * view:stringForToolTip:point:userData: — the hover text.
 *
 * Inputs:
 *   view, tag, data — not used: there is one
 *   point           — where the mouse is
 *
 * Output: that of the day there.
 */
- (NSString *)
view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data
{
    NSUInteger index = (NSUInteger)MAX(0, point.x / [self band_width]);

    return index < _days.count ? text_of(_days[index]) : @"";
}

/* ── Drawing ────────────────────────────────────────────────────────────── */

/*
 * draw_text — a line of text, centred.
 *
 * Inputs:
 *   text   — the text
 *   x, y   — the middle of its foot
 *   bold   — whether it is to stand out
 *   colour — its colour
 */
static void
draw_text(NSString *text, CGFloat x, CGFloat y, BOOL bold, NSColor *colour)
{
    NSFontWeight weight = bold ? NSFontWeightSemibold : NSFontWeightRegular;
    NSDictionary *look = @{ NSFontAttributeName : [NSFont systemFontOfSize:shared_look_ui_font weight:weight],
                            NSForegroundColorAttributeName : colour };

    [text drawAtPoint:NSMakePoint(x - [text sizeWithAttributes:look].width / 2, y) withAttributes:look];
}

/*
 * drawRect: — the title, the bars from one line up, and their numbers and
 * days.  Every bar has its number, so there is no scale beside them.
 *
 * Inputs:
 *   dirty — not used: it is all drawn
 */
- (void)
drawRect:(NSRect)dirty
{
    CGFloat band = [self band_width], foot = look_chart_line_h;
    CGFloat room = NSHeight(self.bounds) - look_chart_title_h - 2 * look_chart_line_h;
    int64_t most = 1;

    [[NSString stringWithFormat:@"Tokens used per day, past %d days", look_chart_days]
           drawAtPoint:NSMakePoint(0, NSHeight(self.bounds) - look_chart_line_h)
        withAttributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:shared_look_ui_font],
                          NSForegroundColorAttributeName : NSColor.labelColor }];
    for (usage_day *day in _days) {
        most = MAX(most, day.tokens);
    }
    for (NSUInteger i = 0; i < _days.count; i++) {
        usage_day *day = _days[i];
        BOOL today = i == _days.count - 1;
        CGFloat middle = band * ((CGFloat)i + 0.5);
        /* Any use at all can be seen. */
        CGFloat height = day.tokens > 0 ? MAX(1, room * (CGFloat)day.tokens / (CGFloat)most) : 0;
        NSRect bar = NSMakeRect(middle - look_chart_bar_w / 2, foot, look_chart_bar_w, height);

        if (height > 0) {
            /* Round at the top only: the round foot is cut off below the line. */
            NSRect whole = NSMakeRect(NSMinX(bar), foot - 2 * look_chart_radius, look_chart_bar_w,
                                      height + 2 * look_chart_radius);

            [NSGraphicsContext saveGraphicsState];
            NSRectClip(bar);
            [NSColor.controlAccentColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:whole xRadius:look_chart_radius yRadius:look_chart_radius] fill];
            [NSGraphicsContext restoreGraphicsState];
        }
        draw_text(token_text(day.tokens), middle, NSMaxY(bar) + 2, today, NSColor.labelColor);
        draw_text(today ? @"Today" : shared_ui_format_date((int64_t)day.date.timeIntervalSince1970, @"EEE d"), middle,
                  0, today, today ? NSColor.labelColor : NSColor.secondaryLabelColor);
    }
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(NSMakeRect(0, foot - 1, band * look_chart_days, 1), NSCompositingOperationSourceOver);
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
 * accessibilityLabel — every day and its number.
 *
 * Output: the text.
 */
- (NSString *)
accessibilityLabel
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];

    for (usage_day *day in _days) {
        [parts addObject:text_of(day)];
    }
    return [@"Tokens used per day. " stringByAppendingString:[parts componentsJoinedByString:@", "]];
}

@end
