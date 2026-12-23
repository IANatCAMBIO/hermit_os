/*
 * shared_favorites.m — see shared_favorites.h.
 */

#import "shared_favorites.h"

#import "shared_look.h"
#include "shared_order.h"

/* What the bar says while nothing is a favorite.                            */
static NSString *const empty_hint =
    @"No favorites yet — right-click a tag or a view in the sidebar and choose Add to Favorites";

/* ── The buttons ────────────────────────────────────────────────────────── */

/*
 * place_favorites — shared_place_favorites, leaving one button where it
 * is: the one being dragged, which follows the mouse instead.
 *
 * Inputs:
 *   buttons  — left to right
 *   skip     — the button not to move, or nil
 *   animated — slide or put
 *
 * Output: the row's width, padding included.
 */
static CGFloat
place_favorites(NSArray<shared_favorite_button *> *buttons, shared_favorite_button *skip, BOOL animated)
{
    __block CGFloat x = shared_look_favorites_pad;
    CGFloat         y = (shared_look_favorites_bar_h - shared_look_favorite_btn_h) / 2.0;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = animated ? shared_look_favorite_slide_s : 0.0;
        for (shared_favorite_button *button in buttons) {
            NSRect frame = NSMakeRect(x, y, NSWidth(button.frame), shared_look_favorite_btn_h);
            if (button != skip) {
                if (animated) button.animator.frame = frame; else button.frame = frame;
            }
            x += NSWidth(frame) + shared_look_favorite_gap;
        }
    } completionHandler:nil];
    return x - shared_look_favorite_gap + shared_look_favorites_pad;
}

/*
 * shared_place_favorites — the row, every button placed.
 * Inputs/output are documented in shared_favorites.h.
 */
CGFloat
shared_place_favorites(NSArray<shared_favorite_button *> *buttons, BOOL animated)
{
    return place_favorites(buttons, nil, animated);
}

/*
 * favorites_in — a strip's favorite buttons, left to right.
 *
 * Inputs:
 *   strip — the view holding them
 *
 * Output: the buttons, by their frames' left edges.
 */
static NSMutableArray<shared_favorite_button *> *
favorites_in(NSView *strip)
{
    NSMutableArray<shared_favorite_button *> *found = [NSMutableArray array];
    for (NSView *view in strip.subviews) {
        if ([view isKindOfClass:shared_favorite_button.class]) [found addObject:(shared_favorite_button *)view];
    }
    [found sortUsingComparator:^NSComparisonResult(shared_favorite_button *a, shared_favorite_button *b) {
        return [@(NSMinX(a.frame)) compare:@(NSMinX(b.frame))];
    }];
    return found;
}

/*
 * slot_edge — where a button's slot in a row starts or ends: the x its
 * left edge would have, or its middle, were the row placed now.
 *
 * Inputs:
 *   buttons — the row, left to right
 *   slot    — the button's index in it
 *   middle  — YES for the slot's middle, NO for its left edge
 *
 * Output: the x, in the strip's coordinates.
 */
static CGFloat
slot_edge(NSArray<shared_favorite_button *> *buttons, NSUInteger slot, BOOL middle)
{
    CGFloat x = shared_look_favorites_pad;
    for (NSUInteger i = 0; i < slot; i++) x += NSWidth(buttons[i].frame) + shared_look_favorite_gap;
    return middle ? x + NSWidth(buttons[slot].frame) / 2.0 : x;
}

@implementation shared_favorite_button

/*
 * init_with_title:tag_id: — the button for a tag.
 * Inputs/output are documented in shared_favorites.h.
 */
- (instancetype)
init_with_title:(NSString *)title tag_id:(int64_t)tag_id
{
    NSFont  *font = [NSFont systemFontOfSize:shared_look_ui_font];
    CGFloat  w    = MAX(shared_look_favorite_btn_min_w,
                        ceil([title sizeWithAttributes:@{ NSFontAttributeName: font }].width) +
                            shared_look_favorite_text_pad);

    self = [super initWithFrame:NSMakeRect(0, 0, w, shared_look_favorite_btn_h)];
    if (self == nil) return nil;
    self.title         = title;
    self.bezelStyle    = NSBezelStyleAccessoryBar;
    self.buttonType    = NSButtonTypeToggle;
    self.imagePosition = NSNoImage;
    self.font          = font;
    _tag_id            = tag_id;
    return self;
}

/*
 * setState: — mark the button for redrawing: the lit background follows.
 *
 * Inputs:
 *   state — the new state
 */
- (void)
setState:(NSControlStateValue)state
{
    [super setState:state];
    [self setNeedsDisplay:YES];
}

/*
 * drawRect: — the lit background (rounded, inside the bezel) under the
 * button's own drawing.
 *
 * Inputs:
 *   dirty — the area to draw
 */
- (void)
drawRect:(NSRect)dirty
{
    if (self.state == NSControlStateValueOn) {
        [[NSColor.labelColor colorWithAlphaComponent:0.12] setFill];
        NSRect inner = [self.cell drawingRectForBounds:self.bounds];
        NSRect lit   = NSMakeRect(NSMinX(self.bounds), NSMinY(inner), NSWidth(self.bounds), NSHeight(inner));
        [[NSBezierPath bezierPathWithRoundedRect:lit xRadius:4.0 yRadius:4.0] fill];
    }
    [super drawRect:dirty];
}

/*
 * menuForEvent: — the bar's menu for this button, from context_menu.
 *
 * Inputs:
 *   event — the right or control mouse-down (unused)
 *
 * Output: the menu, or nil without a context_menu.
 */
- (NSMenu *)
menuForEvent:(NSEvent *)event
{
    return self.context_menu != nil ? self.context_menu(self) : nil;
}

/*
 * mouseDown: — a click, or a drag along the strip.  The button tracks the
 * mouse itself (NSButton's own tracking would take every event until the
 * release): while the press has moved less than shared_look_drag_slop it
 * highlights as a pressed button does, and a release inside it is a
 * click.  Once it has moved further the button follows the mouse along
 * the strip, scrolling it at the edges, and swaps slots with a neighbour
 * whenever its leading edge passes that neighbour's middle: the neighbour
 * slides into the vacated slot.  On release it slides into its slot and
 * `reordered` gets the row.  A reload of the strip in the middle, which
 * takes the button off it, ends the drag.  A control-click is the menu, as
 * for any view.
 *
 * Inputs:
 *   event — the mouse-down
 */
- (void)
mouseDown:(NSEvent *)event
{
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [super mouseDown:event];
        return;
    }

    NSView   *strip  = self.superview;
    NSWindow *window = self.window;
    NSMutableArray<shared_favorite_button *> *row = favorites_in(strip);
    NSUInteger slot     = [row indexOfObjectIdenticalTo:self];
    NSPoint    start    = [strip convertPoint:event.locationInWindow fromView:nil];
    CGFloat    home     = NSMinX(self.frame);
    BOOL       dragging = NO;

    if (slot == NSNotFound) {
        [super mouseDown:event];
        return;
    }
    [self highlight:YES];
    for (;;) {
        NSEvent *next = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                            untilDate:NSDate.distantFuture
                                               inMode:NSEventTrackingRunLoopMode
                                              dequeue:YES];
        if (next == nil || self.superview != strip) return;
        NSPoint at = [strip convertPoint:next.locationInWindow fromView:nil];

        if (next.type == NSEventTypeLeftMouseUp) {
            if (dragging) {
                place_favorites(row, nil, YES);
                if (self.reordered != nil) self.reordered(row);
            } else {
                [self highlight:NO];
                if (NSPointInRect(at, self.frame)) {
                    self.state = NSControlStateValueOn;
                    [self sendAction:self.action to:self.target];
                }
            }
            return;
        }
        if (!dragging) {
            if (fabs(at.x - start.x) < shared_look_drag_slop) {
                [self highlight:NSPointInRect(at, self.frame)];
                continue;
            }
            dragging = YES;
            [self highlight:NO];
            [strip addSubview:self positioned:NSWindowAbove relativeTo:nil];   /* over the others */
        }
        [strip autoscroll:next];

        NSRect frame   = self.frame;
        frame.origin.x = MAX(0.0, MIN(home + at.x - start.x, NSWidth(strip.bounds) - NSWidth(frame)));
        self.frame     = frame;

        /* Swap with the neighbour whose middle the leading edge has passed,
         * as often as it has. */
        NSUInteger was = slot;
        while (slot + 1 < row.count && NSMaxX(frame) > slot_edge(row, slot + 1, YES)) {
            [row exchangeObjectAtIndex:slot withObjectAtIndex:slot + 1];
            slot++;
        }
        while (slot > 0 && NSMinX(frame) < slot_edge(row, slot - 1, YES)) {
            [row exchangeObjectAtIndex:slot withObjectAtIndex:slot - 1];
            slot--;
        }
        if (slot != was) place_favorites(row, self, YES);
    }
}

@end

/* ── The bar ────────────────────────────────────────────────────────────── */

/*
 * favorites_scroll — a scroll view that turns a vertical wheel gesture into
 * a horizontal one, so a two-finger swipe moves the strip without a visible
 * scroller.
 */
@interface favorites_scroll : NSScrollView
@end

@implementation favorites_scroll

/*
 * scrollWheel: — pan horizontally when the vertical delta dominates;
 * otherwise AppKit's own handling.
 *
 * Inputs:
 *   event — the wheel event
 */
- (void)
scrollWheel:(NSEvent *)event
{
    CGFloat dx = event.scrollingDeltaX, dy = event.scrollingDeltaY;
    if (fabs(dy) <= fabs(dx)) {
        [super scrollWheel:event];
        return;
    }
    NSPoint origin = self.contentView.bounds.origin;
    CGFloat max_x  = NSWidth(self.documentView.frame) - NSWidth(self.contentView.bounds);
    origin.x -= dy * (event.hasPreciseScrollingDeltas ? 1.0 : 10.0);
    origin.x  = MAX(0.0, MIN(origin.x, MAX(0.0, max_x)));
    [self.contentView scrollToPoint:origin];
    [self reflectScrolledClipView:self.contentView];
}

@end

@interface shared_favorites_bar ()
@property (nonatomic, strong) NSScrollView *scroll;
@property (nonatomic, strong) NSView       *strip;
@property (nonatomic, strong) NSTextField  *hint;
@property (nonatomic, assign) CGFloat       content_w;   /* buttons and padding */
@end

@implementation shared_favorites_bar

/*
 * initWithFrame: — the bar, with no favorite yet.
 *
 * Inputs:
 *   frame — its frame
 *
 * Output: the bar.
 */
- (instancetype)
initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self == nil) return nil;

    _strip  = [[NSView alloc] initWithFrame:NSZeroRect];
    _scroll = [[favorites_scroll alloc] initWithFrame:NSZeroRect];
    _scroll.drawsBackground = NO;
    _scroll.documentView    = _strip;
    _hint = [NSTextField labelWithString:empty_hint];
    _hint.font      = [NSFont systemFontOfSize:shared_look_ui_font];
    _hint.textColor = NSColor.secondaryLabelColor;

    /* Wider than tall, so the box is a horizontal rule.                     */
    NSBox *rule = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 100, 1)];
    rule.boxType = NSBoxSeparator;

    self.clipsToBounds = YES;
    for (NSView *view in @[_scroll, _hint, rule]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.heightAnchor constraintEqualToConstant:shared_look_favorites_bar_h],
        [_scroll.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [rule.topAnchor constraintEqualToAnchor:_scroll.bottomAnchor],
        [rule.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1.0],
        [_hint.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2 * shared_look_favorites_pad],
        [_hint.centerYAnchor constraintEqualToAnchor:_scroll.centerYAnchor],
    ]];
    return self;
}

/*
 * layout — keep the strip at least as wide as the bar, and the scroll
 * position inside it.
 */
- (void)
layout
{
    [super layout];
    CGFloat shown = NSWidth(self.scroll.bounds);
    NSRect  frame = NSMakeRect(0, 0, MAX(self.content_w, shown), shared_look_favorites_bar_h);
    if (!NSEqualRects(self.strip.frame, frame)) self.strip.frame = frame;
    NSClipView *clip = self.scroll.contentView;
    CGFloat     most = MAX(0.0, NSWidth(frame) - shown);
    if (clip.bounds.origin.x > most) {
        [clip scrollToPoint:NSMakePoint(most, clip.bounds.origin.y)];
        [self.scroll reflectScrolledClipView:clip];
    }
}

/*
 * light_selected — light the selected row's button, and no other.
 */
- (void)
light_selected
{
    for (shared_favorite_button *button in self.strip.subviews) {
        button.state = button.tag_id == self.selected ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

/*
 * setSelected: — documented at the property.
 *
 * Inputs:
 *   selected — the row
 */
- (void)
setSelected:(int64_t)selected
{
    _selected = selected;
    [self light_selected];
}

/*
 * clicked: — a favorite was clicked.  The app may leave the selection as it
 * is, and the click has lit the button by itself: light what is selected.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
clicked:(shared_favorite_button *)sender
{
    if (self.chosen != nil) self.chosen(sender.tag_id);
    [self light_selected];
}

/*
 * dragged: — a button was dragged into place: tell the app the row's order.
 *
 * Inputs:
 *   row — the buttons, left to right
 */
- (void)
dragged:(NSArray<shared_favorite_button *> *)row
{
    int64_t *idents = calloc(row.count + 1, sizeof *idents);
    if (idents == NULL || self.reordered == nil) {
        free(idents);
        return;
    }
    for (NSUInteger i = 0; i < row.count; i++) idents[i] = row[i].tag_id;
    char *order = shared_order_text(idents, (int)row.count);
    self.reordered(order);
    free(order);
    free(idents);
}

/*
 * show_titles:idents:order: — see shared_favorites.h.
 */
- (void)
show_titles:(NSArray<NSString *> *)titles idents:(NSArray<NSNumber *> *)idents order:(const char *)order
{
    for (NSView *view in self.strip.subviews.copy) [view removeFromSuperview];

    NSUInteger count = titles.count;
    int64_t   *plain = calloc(count + 1, sizeof *plain);
    for (NSUInteger i = 0; plain != NULL && i < count; i++) plain[i] = idents[i].longLongValue;
    int *permutation = plain != NULL ? shared_order_permutation(plain, (int)count, order) : NULL;

    __weak shared_favorites_bar *weak_self = self;
    NSMutableArray<shared_favorite_button *> *row = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger at = permutation != NULL ? (NSUInteger)permutation[i] : i;
        shared_favorite_button *button = [[shared_favorite_button alloc] init_with_title:titles[at]
                                                                                  tag_id:idents[at].longLongValue];
        button.target       = self;
        button.action       = @selector(clicked:);
        button.reordered    = ^(NSArray<shared_favorite_button *> *now) { [weak_self dragged:now]; };
        button.context_menu = ^NSMenu *(shared_favorite_button *asked) {
            shared_favorites_bar *bar = weak_self;
            return bar.context_menu != nil ? bar.context_menu(asked.tag_id) : nil;
        };
        [row addObject:button];
        [self.strip addSubview:button];
    }
    free(permutation);
    free(plain);

    self.content_w    = shared_place_favorites(row, NO);
    self.hint.hidden  = count > 0;
    self.needsLayout  = YES;
    [self light_selected];
}

@end
