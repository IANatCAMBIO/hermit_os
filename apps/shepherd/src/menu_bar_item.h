/*
 * menu_bar_item.h — Shepherd in the menu bar: a sign for what the running
 * sessions are up to, and the tokens used today or, if Settings says so, the
 * app's icon.
 *
 * It is there as long as Shepherd runs.  The main window's Minimize and
 * Close hide the window into it, and with no window open Shepherd leaves the
 * Dock and ⌘Tab, as Vault does.  A click shows or hides the window; a right
 * or ⌃ click opens a menu.
 */
#import <Cocoa/Cocoa.h>

#import "instances.h"

@interface menu_bar_item : NSObject

/*
 * init_with_window: — put the item in the menu bar.  Needs the commands
 * installed, for its menu.
 *
 * Inputs:
 *   window — the main window
 *
 * Output: the item.
 */
- (instancetype)init_with_window:(NSWindow *)window;

/*
 * show_instances: — bring the sign up to date.
 *
 * Inputs:
 *   instances — what is running
 */
- (void)show_instances:(NSArray<instance_record *> *)instances;

/*
 * show_window — bring the main window to the front of every app, back from
 * the menu bar if it is hidden there.
 */
- (void)show_window;

@end
