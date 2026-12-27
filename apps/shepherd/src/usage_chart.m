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
 * Output: the width; > 0 also without days.
 */
- (CGFloat)
band_width
{
    return MIN(look_chart_band_w, NSWidth(self.bounds) / MAX(1, _days.count));
}

/*
 * setFrameSize: — the hover text is over the whole graph; beside the days it is
 * empty, and nothing is shown.
 *
 * Inputs:
 *   size — the new size
 */
- (void)
setFrameSize:(NSSize)size
{
    [super setFrameSize:size];
    [self removeAllToolTips];
    [self addToolTipRect:self.bounds owner:self userData:NULL];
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
 * Output: that of the day there; @"" for none.
 */
- (NSString *)
view:(NSView *)view stringForToolTip:(NSToolTipTag)tag point:(NSPoint)point userData:(void *)data
{
    NSUInteger index = (NSUInteger)MAX(0, point.x / [self band_width]);

    return index < _days.count ? text_of(_days[index]) : @"";
}

/* ── Drawing ────────────────────────────────────────────────────────────── */

/*
 * text_look — how a line of text looks.
 *
 * Inputs:
 *   bold   — whether it is to stand out
 *   colour — its colour
 *
 * Output: its attributes.
 */
static NSDictionary *
text_look(BOOL bold, NSColor *colour)
{
    NSFontWeight weight = bold ? NSFontWeightSemibold : NSFontWeightRegular;

    return @{ NSFontAttributeName : [NSFont systemFontOfSize:shared_look_ui_font weight:weight],
              NSForegroundColorAttributeName : colour };
}

/*
 * draw_text: — a line of text, centred, but never past the graph's sides.
 *
 * Inputs:
 *   text   — the text
 *   foot   — the middle of its foot
 *   bold   — whether it is to stand out
 *   colour — its colour
 */
- (void)
draw_text:(NSString *)text at:(NSPoint)foot bold:(BOOL)bold colour:(NSColor *)colour
{
    NSDictionary *look = text_look(bold, colour);
    CGFloat width = [text sizeWithAttributes:look].width;
    CGFloat x = MAX(0, MIN(foot.x - width / 2, NSWidth(self.bounds) - width));

    [text drawAtPoint:NSMakePoint(x, foot.y) withAttributes:look];
}

/*
 * name_of: — what a day is called under its bar.
 *
 * Inputs:
 *   index — the day's place in days
 *
 * Output: e.g. "Sun 27"; "Today" for the last.
 */
- (NSString *)
name_of:(NSUInteger)index
{
    return index == _days.count - 1
               ? @"Today"
               : shared_ui_format_date((int64_t)_days[index].date.timeIntervalSince1970, @"EEE d");
}

/*
 * texts_fit — whether every day has room for its number and its name.
 *
 * Output: YES if so.
 */
- (BOOL)
texts_fit
{
    NSDictionary *look = text_look(YES, NSColor.labelColor);
    CGFloat widest = 0;

    for (NSUInteger i = 0; i < _days.count; i++) {
        widest = MAX(widest, [token_text(_days[i].tokens) sizeWithAttributes:look].width);
        widest = MAX(widest, [[self name_of:i] sizeWithAttributes:look].width);
    }
    return widest + look_chart_text_gap <= [self band_width];
}

/*
 * drawRect: — the bars from one line up, and their numbers and days.  The
 * highest bar always has its number, so there is no scale beside them.
 *
 * Inputs:
 *   dirty — not used: it is all drawn
 */
- (void)
drawRect:(NSRect)dirty
{
    CGFloat band = [self band_width], foot = look_chart_line_h;
    CGFloat room = NSHeight(self.bounds) - 2 * look_chart_line_h;
    CGFloat bar_w = MIN(look_chart_bar_w, band * look_chart_bar_share);
    BOOL fit = [self texts_fit];
    NSUInteger highest = 0;

    for (NSUInteger i = 1; i < _days.count; i++) {
        highest = _days[i].tokens > _days[highest].tokens ? i : highest;
    }
    for (NSUInteger i = 0; i < _days.count; i++) {
        usage_day *day = _days[i];
        NSUInteger ago = _days.count - 1 - i;
        BOOL today = ago == 0;
        CGFloat middle = band * ((CGFloat)i + 0.5);
        /* Any use at all can be seen. */
        CGFloat height = day.tokens > 0 ? MAX(1, room * (CGFloat)day.tokens / (CGFloat)_days[highest].tokens) : 0;
        NSRect bar = NSMakeRect(middle - bar_w / 2, foot, bar_w, height);

        if (height > 0) {
            /* Round at the top only: the round foot is cut off below the line. */
            NSRect whole = NSMakeRect(NSMinX(bar), foot - 2 * look_chart_radius, bar_w,
                                      height + 2 * look_chart_radius);

            [NSGraphicsContext saveGraphicsState];
            NSRectClip(bar);
            [NSColor.controlAccentColor setFill];
            [[NSBezierPath bezierPathWithRoundedRect:whole xRadius:look_chart_radius yRadius:look_chart_radius] fill];
            [NSGraphicsContext restoreGraphicsState];
        }
        if (fit || i == highest) {
            [self draw_text:token_text(day.tokens) at:NSMakePoint(middle, NSMaxY(bar) + 2) bold:today
                     colour:NSColor.labelColor];
        }
        if (fit || ago % 7 == 0) {
            [self draw_text:[self name_of:i] at:NSMakePoint(middle, 0) bold:today
                     colour:today ? NSColor.labelColor : NSColor.secondaryLabelColor];
        }
    }
    [NSColor.separatorColor setFill];
    NSRectFillUsingOperation(NSMakeRect(0, foot - 1, band * (CGFloat)_days.count, 1), NSCompositingOperationSourceOver);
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
