/*
 * shared_menu_bar.h — an app that lives in the menu bar and keeps its main
 * window there (Shepherd, Drives).
 *
 * The item is there as long as the app runs.  The main window's Minimize and
 * Close hide the window into it, and with no window open the app leaves the
 * Dock and ⌘Tab.  A click shows or hides the window; a right or ⌃ click
 * opens a menu.  What the item shows is the app's: it sets the button's
 * image, title and tooltip.
 *
 * Main thread only.
 */

#import <Cocoa/Cocoa.h>

/* A main window that Minimize closes instead: closed, it waits in the menu
 * bar.  Its controller keeps it (releasedWhenClosed is NO). */
@interface shared_menu_bar_window : NSWindow
@end

@interface shared_menu_bar_item : NSObject

/* The item's button, to give an image, a title and a tooltip. */
@property (nonatomic, readonly) NSStatusBarButton *button;

/*
 * init_with_window:commands: — put the item in the menu bar.  Needs the
 * commands installed, for its menu, which ends with Quit.
 *
 * Inputs:
 *   window   — the main window
 *   commands — the menu's commands (shared_command_add_items)
 *
 * Output: the item.
 */
- (instancetype)init_with_window:(NSWindow *)window commands:(NSArray<NSString *> *)commands;

/*
 * show_window — bring the main window to the front of every app, back from
 * the menu bar if it is hidden there.
 */
- (void)show_window;

@end
