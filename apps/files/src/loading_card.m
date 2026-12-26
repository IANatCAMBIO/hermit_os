/*
 * loading_card.m — see loading_card.h.
 */
#import "loading_card.h"

static const CGFloat card_padding = 14.0;
static const CGFloat card_gap     = 8.0;
static const CGFloat card_radius  = 8.0;
static const CGFloat card_margin  = 16.0;   /* least room left at the pane's edges */

@interface loading_card ()
@property (nonatomic, strong) NSProgressIndicator *spinner;
@property (nonatomic, strong) NSTextField         *label;
@end

@implementation loading_card

/*
 * init_over: — see loading_card.h.
 */
- (instancetype)
init_over:(NSView *)view
{
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;

    self.boxType            = NSBoxCustom;
    self.titlePosition      = NSNoTitle;
    self.cornerRadius       = card_radius;
    self.fillColor          = NSColor.windowBackgroundColor;
    self.borderColor        = NSColor.separatorColor;
    self.contentViewMargins = NSZeroSize;
    self.hidden             = YES;

    self.spinner = [[NSProgressIndicator alloc] init];
    self.spinner.style       = NSProgressIndicatorStyleSpinning;
    self.spinner.controlSize = NSControlSizeSmall;

    self.label = [NSTextField labelWithString:@""];
    self.label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    /* A long folder name is cut short; it never widens the pane. */
    [self.label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *row = [NSStackView stackViewWithViews:@[self.spinner, self.label]];
    row.spacing      = card_gap;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [self.contentView addSubview:row];
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:self];

    NSLayoutConstraint *fits = [self.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor
                                                                          constant:-2 * card_margin];
    fits.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor  constraintEqualToAnchor:self.leadingAnchor  constant:card_padding],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-card_padding],
        [row.topAnchor      constraintEqualToAnchor:self.topAnchor      constant:card_padding],
        [row.bottomAnchor   constraintEqualToAnchor:self.bottomAnchor   constant:-card_padding],
        [self.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [self.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
        fits,
    ]];
    return self;
}

/*
 * show_text: — see loading_card.h.
 */
- (void)
show_text:(NSString *)text
{
    self.hidden = text == nil;
    if (text) {
        self.label.stringValue = text;
        [self.spinner startAnimation:nil];
    } else {
        [self.spinner stopAnimation:nil];
    }
}

/*
 * hitTest: — the card takes no clicks: they reach the list beneath it.
 *
 * Inputs:
 *   point — unused
 *
 * Output: nil.
 */
- (NSView *)
hitTest:(NSPoint)point
{
    return nil;
}

@end
