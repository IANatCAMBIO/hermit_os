/*
 * settings_window — Browser's Settings: General (the home page, the
 * search engine, the page's address in the title bar, and the identity
 * sites see: the browser's own, Chrome, Firefox, Edge or a custom
 * User-Agent string), the toolbar's buttons, the content blocker (its
 * switch and its filter lists), the plugins, autofill, each site's
 * permissions (websites_pane.h) and the stored cookies (cookies_pane.h),
 * each a section of the apps' one Settings window (shared_settings.h).
 * Every control writes its setting as it changes; there is no OK.  One
 * window, kept by the app delegate; closing hides it.
 */

#import <Cocoa/Cocoa.h>

#import "shared_settings.h"
#import "ui_util.h"

@interface browser_settings_window : shared_settings_window

/*
 * init_with_context: — the window, built and hidden.
 *
 * Inputs:
 *   context — the app's store, blocker and plugins
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_context:(browser_context *)context;

/*
 * show — bring the window up, its controls reread.
 */
- (void)show;

@end
