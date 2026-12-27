/*
 * connections_window.h — the main window: which programs are connected to
 * other machines, where to, and how much moves.  The list begins when the
 * window opens and is let go of when it closes; nothing is read while it is
 * closed.
 */
#import <Cocoa/Cocoa.h>

@interface connections_window : NSWindowController

/*
 * init — the window, hidden.
 *
 * Output:
 *   the controller.
 */
- (instancetype)init;

@end
