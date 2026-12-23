/*
 * scan_progress.h — a tool panel for a long scan: a moving bar, a line saying
 * where it has reached, and Cancel. The scan's own thread reports to it.
 */
#import <Cocoa/Cocoa.h>

@interface scan_progress : NSObject

/* YES once the user has pressed Cancel or closed the panel. Any thread. */
@property (readonly) BOOL cancelled;

/*
 * init_with_headline: — the panel, not yet shown.
 *
 * Inputs:
 *   headline — what is being done
 *   symbol   — SF Symbol shown above it
 * Output:
 *   the progress.
 */
- (instancetype)init_with_headline:(NSString *)headline symbol:(NSString *)symbol;

/*
 * show_over: — show it.
 *
 * Inputs:
 *   parent — window to centre over; nil = the screen
 */
- (void)show_over:(NSWindow *)parent;

/*
 * set_status: — replace the line. Main thread.
 *
 * Inputs:
 *   status — the text
 */
- (void)set_status:(NSString *)status;

/*
 * report: — say which path the scan has reached. Any thread, as often as it
 * likes: the line is only redrawn a few times a second.
 *
 * Inputs:
 *   where — the path, in filesystem representation
 * Output:
 *   YES to carry on, NO once cancelled.
 */
- (BOOL)report:(const char *)where;

/*
 * close — take the panel down; the work is over. Main thread.
 */
- (void)close;

@end
