/*
 * connection_inspector.h — what is known of the connection or the program
 * selected.  A connection's place on the map and Claude's summary of it are
 * looked up only when their buttons are clicked.
 */
#import "connection_list.h"

@interface connection_inspector : NSView

/*
 * init — the pane, with nothing in it.
 *
 * Output:
 *   the view.
 */
- (instancetype)init;

/*
 * show: — show a row, or the one shown as it is now.
 *
 * Inputs:
 *   row — a connection or a program; nil for none, which also lets go of the
 *         map
 */
- (void)show:(id<connection_row>)row;

@end
