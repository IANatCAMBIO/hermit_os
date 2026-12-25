/*
 * watch_window.h — the one window: what the camera sees, over a status bar
 * saying what the watcher is doing and what it has caught.
 */
#import <Cocoa/Cocoa.h>

#import "watcher.h"

@interface watch_window : NSWindowController

/*
 * init_with_watcher: — build the window and listen to the watcher.
 *
 * Inputs:
 *   watcher — the watcher; its blocks are set here
 *
 * Output:
 *   the controller, its window not yet shown.
 */
- (instancetype)init_with_watcher:(santa_watcher *)watcher;

@end

/*
 * watch_window_install_commands — install the app's command table, once,
 * before the window or the menu bar is built.
 */
void watch_window_install_commands(void);
