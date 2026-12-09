/*
 * cascade_view.m — SolitaireCascadeView: a transparent overlay above the
 * board. Each frame stamps the moving card into a bitmap that is never
 * cleared, which is what leaves the trail.
 */
#import "cascade_view.h"
#import "card_images.h"

#define FRAME_RATE 60.0
#define GRAVITY 0.6      /* points per frame per frame, downward */
#define BOUNCE 0.75      /* share of vertical speed kept after a bounce */

@implementation SolitaireCascadeView {
    int _cards[CARD_COUNT];     /* card ids in launch order */
    NSRect _frames[CARD_COUNT]; /* where each starts */
    int _count;
    void (^_launched)(int card);
    NSBitmapImageRep *_trail;
    NSTimer *_timer;
    NSUInteger _next;  /* index in _cards of the card now moving */
    NSRect _rect;      /* moving card, in this view's flipped coordinates */
    NSPoint _velocity;
}

/*
 * initWithFrame:cards:frames:count:launched: — start the animation.
 *
 * Inputs:
 *   frame    — the board's bounds; the overlay covers the whole table
 *   cards    — card ids in launch order
 *   frames   — each card's starting rect on its foundation
 *   count    — number of cards, at most CARD_COUNT
 *   launched — called as each card leaves, so the board can hide it there
 *
 * Output:
 *   the view, already animating.
 */
- (instancetype)
initWithFrame:(NSRect)frame
        cards:(const int *)cards
       frames:(const NSRect *)frames
        count:(int)count
     launched:(void (^)(int card))launched
{
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }
    _count = MIN(count, CARD_COUNT);
    memcpy(_cards, cards, sizeof(_cards[0]) * (size_t)_count);
    memcpy(_frames, frames, sizeof(_frames[0]) * (size_t)_count);
    _launched = [launched copy];

    CGFloat scale = card_image_scale();

    _trail = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                     pixelsWide:(NSInteger)(NSWidth(frame) * scale)
                                                     pixelsHigh:(NSInteger)(NSHeight(frame) * scale)
                                                  bitsPerSample:8
                                                samplesPerPixel:4
                                                       hasAlpha:YES
                                                       isPlanar:NO
                                                 colorSpaceName:NSDeviceRGBColorSpace
                                                    bytesPerRow:0
                                                   bitsPerPixel:0];
    _trail.size = frame.size;
    [self launch_next];
    _timer = [NSTimer timerWithTimeInterval:1.0 / FRAME_RATE
                                     target:self
                                   selector:@selector(step:)
                                   userInfo:nil
                                    repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
    return self;
}

/*
 * isFlipped — same top-left coordinates as the board.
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
 * hitTest: — the overlay never takes the mouse; the board does.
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

/*
 * launch_next — lift the next card off its foundation (uncovering the one
 * beneath) and throw it sideways with a random speed.
 */
- (void)
launch_next
{
    CGFloat speed = 2.0 + arc4random_uniform(50) / 10.0;

    _rect = _frames[_next];
    _velocity = NSMakePoint(arc4random_uniform(2) ? speed : -speed, -(CGFloat)arc4random_uniform(80) / 10.0);
    _launched(_cards[_next]);
}

/*
 * step: — advance the moving card one frame, bounce it off the bottom,
 * stamp it into the trail, and move on to the next card once it is gone.
 *
 * Inputs:
 *   timer — the frame timer
 */
- (void)
step:(NSTimer *)timer
{
    CGFloat height = NSHeight(self.bounds);

    _velocity.y += GRAVITY;
    _rect.origin.x += _velocity.x;
    _rect.origin.y += _velocity.y;
    if (NSMaxY(_rect) > height) {
        _rect.origin.y = height - NSHeight(_rect);
        _velocity.y = -_velocity.y * BOUNCE;
    }
    if (NSMaxX(_rect) < 0 || NSMinX(_rect) > NSWidth(self.bounds)) {
        if (++_next == (NSUInteger)_count) {
            [self stop];
            return;
        }
        [self launch_next];
    }

    NSRect unflipped = _rect;

    unflipped.origin.y = height - NSMaxY(_rect);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:_trail];
    card_draw(NSGraphicsContext.currentContext.CGContext, _cards[_next], unflipped);
    [NSGraphicsContext restoreGraphicsState];
    [self setNeedsDisplayInRect:NSInsetRect(_rect, -fabs(_velocity.x) - 1, -fabs(_velocity.y) - 1)];
}

/*
 * drawRect: — the accumulated trail.
 *
 * Inputs:
 *   dirty — area to redraw
 */
- (void)
drawRect:(NSRect)dirty
{
    [_trail drawInRect:self.bounds fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
              fraction:1.0 respectFlipped:YES hints:nil];
}

/*
 * stop — end the animation early (or at its natural end). The trail stays
 * on screen until the view is removed.
 */
- (void)
stop
{
    [_timer invalidate];
    _timer = nil;
    _launched = nil;
}

@end
