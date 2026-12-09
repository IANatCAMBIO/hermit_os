/*
 * websites_pane — Settings ▸ Websites, as Safari's: pick a kind of choice
 * (camera, microphone, screen sharing, pop-up windows, page zoom, the
 * content blocker) and see every site with a choice of its own, change it
 * or forget it, and set what every other site gets.  The choices are
 * browser_site rows (store.h); the prompts that fill them are the browser
 * window's.
 */

#import <Cocoa/Cocoa.h>

#import "ui_util.h"

@interface browser_websites_pane : NSObject <NSTableViewDataSource, NSTableViewDelegate>

/*
 * init_with_context: — the pane's controls, built once.
 *
 * Inputs:
 *   context — the app's store and blocker
 *
 * Output:
 *   the pane.
 */
- (instancetype)init_with_context:(browser_context *)context;

/*
 * rows — the pane's rows, top to bottom, for Settings' stack.
 *
 * Output:
 *   the views.
 */
- (NSArray<NSView *> *)rows;

/*
 * refresh — reread the sites and the defaults from the store.
 */
- (void)refresh;

@end
