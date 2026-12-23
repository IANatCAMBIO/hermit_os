/*
 * board_view.m — SolitaireBoardView: Microsoft-style Klondike table.
 *
 * Layout (flipped coordinates, top-left origin): stock and waste in the
 * top-left, four foundations top-right, seven tableau columns below. Click
 * the stock to draw; drag face-up cards to move them; double-click a top
 * card to send it to a foundation. Keeps Microsoft's Standard score and a
 * game clock, allows one level of undo, and plays the bouncing-card
 * cascade on a win.
 *
 * Cards are layers from card_images in a layer-hosting child view, all
 * sharing its 53 character masks rather than each owning a view and backing
 * store.
 */
#import <QuartzCore/QuartzCore.h>

#import "board_view.h"
#import "identity.h"
#import "card_images.h"
#import "cascade_view.h"
#import "high_scores.h"

#include "game.h"

static NSString *const draw_count_key = @"draw_count";

/* Spacing derived from the card size so everything scales with the font. */
struct board_metrics {
    CGFloat card_w;
    CGFloat card_h;
    CGFloat margin;
    CGFloat gap;      /* between columns */
    CGFloat row_gap;  /* between top row and tableau */
    CGFloat down_off; /* vertical step for face-down tableau cards */
    CGFloat up_off;   /* vertical step for face-up tableau cards */
    CGFloat fan;      /* horizontal step for the draw-three waste fan */
    CGFloat tableau_y;
};

/*
 * board_metrics — the table's spacing for the current card size.
 *
 * Output:
 *   the metrics; computed once.
 */
static struct board_metrics
board_metrics(void)
{
    static struct board_metrics m;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSSize card = card_size();

        m.card_w = card.width;
        m.card_h = card.height;
        m.margin = round(card.width * 0.18);
        m.gap = round(card.width * 0.2);
        m.row_gap = round(card.height * 0.25);
        m.down_off = round(card.height * 0.08);
        /* The corner index (rank over suit) reaches 29% of the way down a
         * card; the next card starts 2 pt (4 px on Retina) below it. */
        m.up_off = ceil(card.height * 0.29) + 2.0;
        m.fan = round(card.width * 0.4);
        m.tableau_y = m.margin + m.card_h + m.row_gap;
    });
    return m;
}

/* Layer-hosting view for the card layers: flipped like the board, so the
 * layers use the same top-left coordinates, and transparent to the mouse,
 * so every click lands on the board. */
@interface SolitaireTableView : NSView
@end

@implementation SolitaireTableView

/*
 * isFlipped — top-left origin, matching the board's card_rect coordinates.
 *
 * Output:
 *   YES.
 */
- (BOOL)
isFlipped
{
    return YES;
}

/*
 * hitTest: — never takes the mouse; the board handles every click.
 *
 * Inputs:
 *   point — point in the superview's coordinates
 *
 * Output:
 *   always nil.
 */
- (NSView *)
hitTest:(NSPoint)point
{
    return nil;
}

@end

@implementation SolitaireBoardView {
    struct game _game;
    int _draw_count;

    /* One level of undo: the state before the last change, and the score
     * change that change made. */
    struct game _undo_game;
    int _undo_score;
    BOOL _can_undo;

    int _score;
    int _seconds;
    BOOL _started;   /* the clock counts from the first action ... */
    BOOL _won;       /* ... until the game is won */
    NSTimer *_clock; /* exists only while counting and the window has focus */
    int _high_score_place; /* leaderboard place of the last win, 0 if none */
    SolitaireCascadeView *_cascade;
    NSPanel *_deal_panel; /* "Deal again?" after a win */

    NSView *_table; /* layer-hosting view holding the card layers */
    CALayer *_card_layers[CARD_COUNT];

    /* Drag in progress: pile and index of the lowest card picked up. */
    int _drag_pile;
    int _drag_index;
    BOOL _dragging;
    NSPoint _drag_start;
    NSPoint _drag_origins[CARD_COUNT];
}

/*
 * minimum_size — the table's fixed width, and the smallest height that
 * still shows the top row and the first card of every column.
 *
 * Output:
 *   the size in points.
 */
+ (NSSize)
minimum_size
{
    struct board_metrics m = board_metrics();

    return NSMakeSize(2 * m.margin + 7 * m.card_w + 6 * m.gap, m.tableau_y + m.card_h + m.margin);
}

/*
 * initWithFrame: — create the card layers. The owner deals the first game
 * with new_game: once status_label is connected.
 *
 * Inputs:
 *   frame — view frame
 *
 * Output:
 *   the view.
 */
- (instancetype)
initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }
    self.wantsLayer = YES;
    self.clipsToBounds = YES; /* keep felt, dragged cards and the cascade off the status bar */
    self.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    self.autoresizingMask = NSViewHeightSizable;
    [self addTrackingArea:[[NSTrackingArea alloc]
                              initWithRect:NSZeroRect
                                   options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited |
                                           NSTrackingCursorUpdate | NSTrackingActiveInActiveApp |
                                           NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil]];
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ draw_count_key : @3 }];
    _draw_count = [[NSUserDefaults standardUserDefaults] integerForKey:draw_count_key] == 1 ? 1 : 3;
    _table = [[SolitaireTableView alloc] initWithFrame:self.bounds];
    _table.layer = [CALayer layer];
    _table.wantsLayer = YES;
    _table.autoresizingMask = NSViewHeightSizable;
    [self addSubview:_table];
    for (int i = 0; i < CARD_COUNT; i++) {
        _card_layers[i] = card_layer_new();
        [_table.layer addSublayer:_card_layers[i]];
    }
    _drag_pile = -1;
    return self;
}

/*
 * isFlipped — top-left origin, so piles grow downward naturally.
 *
 * Output:
 *   YES.
 */
- (BOOL)
isFlipped
{
    return YES;
}

/*
 * acceptsFirstResponder — the board handles the Game menu actions.
 *
 * Output:
 *   YES.
 */
- (BOOL)
acceptsFirstResponder
{
    return YES;
}

/*
 * acceptsFirstMouse: — a click on an inactive window acts at once, so the
 * game can be played without first focusing its window.
 *
 * Inputs:
 *   event — the mouse-down event
 *
 * Output:
 *   YES.
 */
- (BOOL)
acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

/*
 * slot_rect — where the base card of a pile sits.
 *
 * Inputs:
 *   pile — pile id
 *
 * Output:
 *   the rect in view coordinates.
 */
- (NSRect)
slot_rect:(int)pile
{
    struct board_metrics m = board_metrics();
    int column;
    CGFloat y = m.margin;

    if (pile == PILE_STOCK) {
        column = 0;
    } else if (pile == PILE_WASTE) {
        column = 1;
    } else if (pile_is_foundation(pile)) {
        column = 3 + (pile - PILE_FOUNDATION);
    } else {
        column = pile - PILE_TABLEAU;
        y = m.tableau_y;
    }
    return NSMakeRect(m.margin + column * (m.card_w + m.gap), y, m.card_w, m.card_h);
}

/*
 * card_rect — where card index of a pile is drawn. Tableau columns fan
 * downward at fixed steps; a column longer than the window is cut off at
 * the bottom until the window is made taller. The waste fans the cards of
 * the latest draw rightward in draw-three mode.
 *
 * Inputs:
 *   pile  — pile id
 *   index — position in the pile, 0 = bottom
 *
 * Output:
 *   the rect in view coordinates.
 */
- (NSRect)
card_rect:(int)pile index:(int)index
{
    struct board_metrics m = board_metrics();
    const struct pile *p = &_game.piles[pile];
    NSRect r = [self slot_rect:pile];

    if (pile == PILE_WASTE && _draw_count == 3) {
        int fanned_from = p->count - MAX(_game.waste_fan, 1);

        if (index > fanned_from) {
            r.origin.x += (index - fanned_from) * m.fan;
        }
    } else if (pile_is_tableau(pile)) {
        int down = 0;

        while (down < p->count && !p->cards[down].face_up) {
            down++;
        }

        r.origin.y += MIN(index, down) * m.down_off + MAX(0, index - down) * m.up_off;
    }
    return r;
}

/*
 * layout_cards: — move every card layer to its place, set its picture, and
 * stack the layers in pile order (dragged cards on top).
 *
 * Inputs:
 *   animated — YES to slide cards into place
 */
- (void)
layout_cards:(BOOL)animated
{
    int z = 0;

    [CATransaction begin];
    [CATransaction setAnimationDuration:0.12];
    [CATransaction setDisableActions:!animated];
    for (int pile = 0; pile < PILE_COUNT; pile++) {
        const struct pile *p = &_game.piles[pile];

        for (int i = 0; i < p->count; i++) {
            CALayer *layer = _card_layers[p->cards[i].id];
            BOOL lifted = _dragging && pile == _drag_pile && i >= _drag_index;

            card_layer_show(layer, p->cards[i].face_up ? p->cards[i].id : CARD_BACK);
            layer.frame = [self card_rect:pile index:i];
            layer.zPosition = z++ + (lifted ? CARD_COUNT : 0);
        }
    }
    [CATransaction commit];
}

/*
 * drawRect: — green felt with faint dotted outlines marking every pile slot.
 *
 * Inputs:
 *   dirty — area to redraw
 */
- (void)
drawRect:(NSRect)dirty
{
    [[NSColor colorWithRed:0.0 green:0.45 blue:0.2 alpha:1.0] setFill];
    NSRectFill(NSIntersectionRect(dirty, self.bounds));
    const CGFloat dots[] = { 0.0, 3.0 }; /* zero-length dashes + round caps = dots */

    [[NSColor colorWithWhite:1.0 alpha:0.45] setStroke];
    for (int pile = 0; pile < PILE_COUNT; pile++) {
        NSRect slot = NSInsetRect([self slot_rect:pile], 0.75, 0.75);
        NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:slot xRadius:3.0 yRadius:3.0];

        outline.lineWidth = 1.5;
        outline.lineCapStyle = NSLineCapStyleRound;
        [outline setLineDash:dots count:2 phase:0.0];
        [outline stroke];
    }
}

/*
 * add_score: — change the score, never letting it drop below zero.
 *
 * Inputs:
 *   delta — points to add (negative for a penalty)
 *
 * Output:
 *   the change actually made after clamping.
 */
- (int)
add_score:(int)delta
{
    int old = _score;

    _score = MAX(0, _score + delta);
    return _score - old;
}

/*
 * update_status — show the score and time in the status bar.
 */
- (void)
update_status
{
    self.status_label.stringValue = [NSString stringWithFormat:@"Score: %d   Time: %d", _score, _seconds];
}

/*
 * tick: — one second of game time; every ten seconds costs two points.
 *
 * Inputs:
 *   timer — the game clock
 */
- (void)
tick:(NSTimer *)timer
{
    _seconds++;
    if (_seconds % SCORE_TIME_PERIOD == 0) {
        [self add_score:SCORE_TIME_PENALTY];
    }
    [self update_status];
}

/*
 * sync_clock — run the clock timer only while the game is under way and
 * its window has focus; otherwise remove it, so a game left in the
 * background costs no wakeups at all.
 */
- (void)
sync_clock
{
    BOOL run = _started && !_won && self.window.isKeyWindow;

    if (run && _clock == nil) {
        _clock = [NSTimer timerWithTimeInterval:1.0 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
        _clock.tolerance = 0.1;
        [[NSRunLoop mainRunLoop] addTimer:_clock forMode:NSRunLoopCommonModes];
    } else if (!run && _clock != nil) {
        [_clock invalidate];
        _clock = nil;
    }
}

/*
 * viewDidMoveToWindow — follow the window gaining and losing focus, to
 * start and stop the clock.
 */
- (void)
viewDidMoveToWindow
{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;

    [center removeObserver:self];
    if (self.window != nil) {
        [center addObserver:self selector:@selector(focus_changed:) name:NSWindowDidBecomeKeyNotification object:self.window];
        [center addObserver:self selector:@selector(focus_changed:) name:NSWindowDidResignKeyNotification object:self.window];
    }
}

/*
 * focus_changed: — the window became or stopped being the key window.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
focus_changed:(NSNotification *)note
{
    [self sync_clock];
}

/*
 * commit_from:score: — after a draw, flip or move has changed the game:
 * remember the earlier state for undo, score the change, start the clock
 * on the first action, redraw, and check for a win (which stops it).
 *
 * Inputs:
 *   before — the game as it was before the change
 *   delta  — Standard points for the change
 */
- (void)
commit_from:(const struct game *)before score:(int)delta
{
    _undo_game = *before;
    _undo_score = [self add_score:delta];
    _can_undo = YES;
    _started = YES;
    [self layout_cards:YES];
    if (game_is_won(&_game)) {
        _won = YES;
        _can_undo = NO;
        [self add_score:score_time_bonus(_seconds)];
        _high_score_place = high_scores_record(_score, _draw_count);
        [self start_cascade];
    }
    [self sync_clock];
    [self update_status];
}

/*
 * apply_move — make a move if legal, with undo and scoring.
 *
 * Inputs:
 *   from, index, to — as for game_move
 *
 * Output:
 *   YES if the move was legal and made.
 */
- (BOOL)
apply_move:(int)from index:(int)index to:(int)to
{
    struct game before = _game;

    if (!game_move(&_game, from, index, to)) {
        return NO;
    }
    [self commit_from:&before score:score_for_move(from, to)];
    return YES;
}

/*
 * start_cascade — the win animation: the foundations' cards leave one at a
 * time, kings first, taking each foundation in turn, while the "Deal
 * again?" panel asks about the next game.
 */
- (void)
start_cascade
{
    int cards[CARD_COUNT];
    NSRect frames[CARD_COUNT];
    int count = 0;

    for (int level = 12; level >= 0; level--) {
        for (int f = PILE_FOUNDATION; f < PILE_TABLEAU; f++) {
            if (level < _game.piles[f].count) {
                cards[count] = _game.piles[f].cards[level].id;
                frames[count++] = [self card_rect:f index:level];
            }
        }
    }

    __weak SolitaireBoardView *weak_self = self;

    _cascade = [[SolitaireCascadeView alloc] initWithFrame:self.bounds
                                                    cards:cards
                                                   frames:frames
                                                    count:count
                                                 launched:^(int card) {
                                                     SolitaireBoardView *board = weak_self;

                                                     [CATransaction begin];
                                                     [CATransaction setDisableActions:YES];
                                                     board->_card_layers[card].hidden = YES;
                                                     [CATransaction commit];
                                                 }];
    [self addSubview:_cascade];
    [self offer_new_deal];
}

/*
 * offer_new_deal — Microsoft's "Deal again?" question, in a small floating
 * utility panel centred over the table so the cascade plays on behind it.
 * A win that made the leaderboard is noted. Yes deals a new game (which
 * also clears the cascade); No just closes the panel.
 */
- (void)
offer_new_deal
{
    NSTextField *question = [NSTextField labelWithString:@"Deal again?"];
    NSButton *yes = [NSButton buttonWithTitle:@"Yes" target:self action:@selector(deal_again:)];
    NSButton *no = [NSButton buttonWithTitle:@"No" target:self action:@selector(close_deal_panel)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[ no, yes ]];
    NSStackView *content = [NSStackView stackViewWithViews:@[ question ]];

    question.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    if (_high_score_place > 0) {
        [content addArrangedSubview:[NSTextField labelWithString:[NSString stringWithFormat:
                                                                      @"New high score: %d, #%d on the leaderboard.",
                                                                      _score, _high_score_place]]];
    }
    yes.keyEquivalent = @"\r";
    no.keyEquivalent = @"\033"; /* Escape */
    [content addArrangedSubview:buttons];
    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.alignment = NSLayoutAttributeCenterX;
    content.spacing = 12.0;
    content.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *container = [[NSView alloc] initWithFrame:NSZeroRect];

    [container addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:24.0],
        [content.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-24.0],
        [content.topAnchor constraintEqualToAnchor:container.topAnchor constant:16.0],
        [content.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-16.0],
    ]];

    [self close_deal_panel];
    _deal_panel = [[NSPanel alloc] initWithContentRect:NSZeroRect
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskUtilityWindow
                                               backing:NSBackingStoreBuffered
                                                 defer:YES];
    _deal_panel.title = @SOLITAIRE_APP_NAME;
    _deal_panel.releasedWhenClosed = NO;
    _deal_panel.contentView = container;
    [_deal_panel setContentSize:container.fittingSize];

    NSRect table = [self.window convertRectToScreen:[self convertRect:self.bounds toView:nil]];
    NSRect frame = _deal_panel.frame;

    frame.origin = NSMakePoint(round(NSMidX(table) - NSWidth(frame) / 2), round(NSMidY(table) - NSHeight(frame) / 2));
    [_deal_panel setFrame:frame display:NO];
    [_deal_panel makeKeyAndOrderFront:nil];
}

/*
 * deal_again: — the panel's Yes button.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
deal_again:(id)sender
{
    [self new_game:nil];
}

/*
 * close_deal_panel — dismiss the "Deal again?" panel, if it is open.
 */
- (void)
close_deal_panel
{
    [_deal_panel close];
    _deal_panel = nil;
}

/*
 * pile_at:index: — the pile and card under a point.
 * Searches each pile from its top card down, so the visible card wins.
 *
 * Inputs:
 *   point — point in view coordinates
 *   index — receives the card's position in its pile, or -1 if the point
 *           is on an empty slot
 *
 * Output:
 *   the pile id, or -1 if the point hits neither a card nor a slot.
 */
- (int)
pile_at:(NSPoint)point index:(int *)index
{
    for (int pile = 0; pile < PILE_COUNT; pile++) {
        for (int i = _game.piles[pile].count - 1; i >= 0; i--) {
            if (NSPointInRect(point, [self card_rect:pile index:i])) {
                *index = i;
                return pile;
            }
        }
        if (NSPointInRect(point, [self slot_rect:pile])) {
            *index = -1;
            return pile;
        }
    }
    return -1;
}

/*
 * drop_target — the legal destination the dragged cards overlap most.
 *
 * Output:
 *   a pile id, or -1 if no legal pile is touched.
 */
- (int)
drop_target
{
    NSRect lead = _card_layers[_game.piles[_drag_pile].cards[_drag_index].id].frame;
    CGFloat best_area = 0.0;
    int best = -1;

    for (int pile = PILE_FOUNDATION; pile < PILE_COUNT; pile++) {
        int count = _game.piles[pile].count;
        NSRect zone = [self slot_rect:pile];

        if (count > 0) {
            zone = NSUnionRect(zone, [self card_rect:pile index:count - 1]);
        }

        NSRect overlap = NSIntersectionRect(zone, lead);
        CGFloat area = NSWidth(overlap) * NSHeight(overlap);

        if (area > best_area && game_can_move(&_game, _drag_pile, _drag_index, pile)) {
            best_area = area;
            best = pile;
        }
    }
    return best;
}

/*
 * mouseDown: — during or after the win cascade, a click ends the cascade.
 * Otherwise: click the stock to draw (or recycle the waste); click a
 * face-down card on top of a column to turn it over; double-click a top
 * card to send it to a foundation; press a face-up card to start a
 * possible drag, gripping it (closed-hand cursor) at once. As in Microsoft Solitaire's hidden cheat, a
 * Control-Shift click on the stock turns a single card even in
 * draw-three mode.
 *
 * Inputs:
 *   event — the mouse-down event
 */
- (void)
mouseDown:(NSEvent *)event
{
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    int index;
    int pile = [self pile_at:point index:&index];

    NSEventModifierFlags cheat = NSEventModifierFlagControl | NSEventModifierFlagShift;
    struct game before = _game;

    _drag_pile = -1;
    if (_won) {
        [_cascade stop];
        return;
    }
    if (pile == PILE_STOCK) {
        int count = (event.modifierFlags & cheat) == cheat ? 1 : _draw_count;

        if (game_draw(&_game, count)) {
            int delta = _game.recycles > before.recycles ? score_for_recycle(_game.recycles, _draw_count) : 0;

            [self commit_from:&before score:delta];
        }
        return;
    }
    if (pile < 0 || index < 0) {
        return;
    }
    if (!_game.piles[pile].cards[index].face_up) {
        if (index == _game.piles[pile].count - 1 && game_flip(&_game, pile)) {
            [self commit_from:&before score:SCORE_FLIP];
        }
        return;
    }
    if (event.clickCount == 2 && index == _game.piles[pile].count - 1) {
        int foundation = game_foundation_for(&_game, pile);

        if (foundation >= 0) {
            [self apply_move:pile index:index to:foundation];
        }
        return;
    }
    if ([self can_lift:pile index:index]) {
        _drag_pile = pile;
        _drag_index = index;
        _drag_start = point;
        [NSCursor.closedHandCursor set];
    }
}

/*
 * can_lift:index: — whether a card can be picked up and dragged: any
 * face-up card in a tableau column (with the cards on it), or the top card
 * of the waste or a foundation.
 *
 * Inputs:
 *   pile  — pile id
 *   index — position in the pile
 *
 * Output:
 *   YES if pressing there starts a drag.
 */
- (BOOL)
can_lift:(int)pile index:(int)index
{
    const struct pile *p = &_game.piles[pile];

    return pile != PILE_STOCK && index >= 0 && p->cards[index].face_up &&
           (pile_is_tableau(pile) || index == p->count - 1);
}

/*
 * update_cursor: — set the cursor for what is under the mouse: a closed
 * hand while a card is held (pressed or dragged), a pointing hand over the deck and over a face-down
 * card waiting to be turned, an open hand over a card that can be dragged,
 * and the arrow everywhere else (and once the game is won).
 *
 * Inputs:
 *   event — any mouse event carrying the pointer location
 */
- (void)
update_cursor:(NSEvent *)event
{
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    int index;
    int pile = [self pile_at:point index:&index];
    NSCursor *cursor = NSCursor.arrowCursor;

    if (_drag_pile >= 0) {
        cursor = NSCursor.closedHandCursor;
    } else if (_won || pile < 0) {
        cursor = NSCursor.arrowCursor;
    } else if (pile == PILE_STOCK ||
               (pile_is_tableau(pile) && index >= 0 && index == _game.piles[pile].count - 1 &&
                !_game.piles[pile].cards[index].face_up)) {
        cursor = NSCursor.pointingHandCursor;
    } else if ([self can_lift:pile index:index]) {
        cursor = NSCursor.openHandCursor;
    }
    [cursor set];
}

/*
 * mouseMoved: — keep the cursor in step with what is under it.
 *
 * Inputs:
 *   event — the mouse-moved event
 */
- (void)
mouseMoved:(NSEvent *)event
{
    [self update_cursor:event];
}

/*
 * cursorUpdate: — AppKit asks for the cursor when the mouse enters the
 * table or the window becomes active.
 *
 * Inputs:
 *   event — the cursor-update event
 */
- (void)
cursorUpdate:(NSEvent *)event
{
    [self update_cursor:event];
}

/*
 * mouseExited: — back to the arrow when the mouse leaves the table.
 *
 * Inputs:
 *   event — the mouse-exited event
 */
- (void)
mouseExited:(NSEvent *)event
{
    [NSCursor.arrowCursor set];
}

/*
 * mouseDragged: — lift the picked-up cards above everything and follow
 * the mouse.
 *
 * Inputs:
 *   event — the drag event
 */
- (void)
mouseDragged:(NSEvent *)event
{
    if (_drag_pile < 0) {
        return;
    }

    const struct pile *p = &_game.piles[_drag_pile];
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];

    if (!_dragging) {
        _dragging = YES;
        for (int i = _drag_index; i < p->count; i++) {
            _drag_origins[i] = _card_layers[p->cards[i].id].frame.origin;
        }
        [self layout_cards:NO];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i = _drag_index; i < p->count; i++) {
        CALayer *layer = _card_layers[p->cards[i].id];
        NSRect frame = layer.frame;

        frame.origin.x = _drag_origins[i].x + point.x - _drag_start.x;
        frame.origin.y = _drag_origins[i].y + point.y - _drag_start.y;
        layer.frame = frame;
    }
    [CATransaction commit];
}

/*
 * mouseUp: — drop dragged cards on the best legal pile, or slide them back.
 * Every click ends here, so this also refreshes the cursor for whatever the
 * click changed (a drawn card, a turned card, a finished drag).
 *
 * Inputs:
 *   event — the mouse-up event
 */
- (void)
mouseUp:(NSEvent *)event
{
    if (_dragging) {
        int target = [self drop_target];
        int from = _drag_pile;
        int index = _drag_index;

        _dragging = NO;
        _drag_pile = -1;
        if (target < 0 || ![self apply_move:from index:index to:target]) {
            [self layout_cards:YES];
        }
    }
    _drag_pile = -1;
    [self update_cursor:event];
}

/*
 * new_game: — shuffle and deal a fresh game: score and clock back to zero,
 * no undo, any win cascade and "Deal again?" panel cleared away.
 *
 * Inputs:
 *   sender — menu item or nil
 */
- (IBAction)
new_game:(id)sender
{
    uint8_t order[CARD_COUNT];
    [self close_deal_panel];
    [_cascade stop];
    [_cascade removeFromSuperview];
    _cascade = nil;
    game_shuffle(order);
    game_deal(&_game, order);
    _can_undo = NO;
    _started = NO;
    _won = NO;
    [self sync_clock];
    _score = 0;
    _seconds = 0;
    _dragging = NO;
    _drag_pile = -1;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (int i = 0; i < CARD_COUNT; i++) {
        _card_layers[i].hidden = NO;
    }
    [CATransaction commit];
    [self layout_cards:NO];
    [self update_status];
}

/*
 * undo: — take back the last draw, flip or move, and its points. Only one
 * step: a second undo does nothing until another change is made.
 *
 * Inputs:
 *   sender — menu item or nil
 */
- (IBAction)
undo:(id)sender
{
    if (!_can_undo) {
        return;
    }
    _game = _undo_game;
    [self add_score:-_undo_score];
    _can_undo = NO;
    [self layout_cards:YES];
    [self update_status];
}

/*
 * set_draw_count: — switch between Draw One and Draw Three, remembered
 * across launches. As in Microsoft Solitaire, changing it deals a new
 * game, since the scoring differs.
 *
 * Inputs:
 *   count — 1 or 3
 */
- (void)
set_draw_count:(int)count
{
    if (count == _draw_count) {
        return;
    }
    _draw_count = count;
    [[NSUserDefaults standardUserDefaults] setInteger:count forKey:draw_count_key];
    [self new_game:nil];
}

/*
 * draw_one: — Game ▸ Draw One.
 *
 * Inputs:
 *   sender — menu item
 */
- (IBAction)
draw_one:(id)sender
{
    [self set_draw_count:1];
}

/*
 * draw_three: — Game ▸ Draw Three.
 *
 * Inputs:
 *   sender — menu item
 */
- (IBAction)
draw_three:(id)sender
{
    [self set_draw_count:3];
}

/*
 * validateMenuItem: — enable Undo only when there is something to undo and
 * tick the current draw mode.
 *
 * Inputs:
 *   item — menu item being validated
 *
 * Output:
 *   whether the item is enabled.
 */
- (BOOL)
validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(undo:)) {
        return _can_undo;
    }
    if (item.action == @selector(draw_one:)) {
        item.state = _draw_count == 1 ? NSControlStateValueOn : NSControlStateValueOff;
    } else if (item.action == @selector(draw_three:)) {
        item.state = _draw_count == 3 ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return YES;
}

@end
