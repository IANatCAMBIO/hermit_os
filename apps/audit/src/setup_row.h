/*
 * setup_row.h — a step of the setup checklist, as Settings shows it: a mark,
 * the step and how it is, and a button when there is something to do.
 */
#import <Cocoa/Cocoa.h>

#import "setup.h"

@interface setup_row : NSView

/*
 * init — a row, empty until it is shown a step.
 *
 * Output: the row.
 */
- (instancetype)init;

/*
 * show: — show a step.
 *
 * Inputs:
 *   step — the step
 */
- (void)show:(setup_step *)step;

/* Called when the button is clicked, with the step shown. */
@property (nonatomic, copy) void (^clicked)(setup_step *step);

@end
