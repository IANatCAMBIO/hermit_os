/*
 * cookies_pane — Settings ▸ Cookies: every cookie the browser keeps (the
 * default website data store's; a private window's are its own and gone
 * when it closes), its site, name, value and expiry, searchable; one
 * opens in full with a double-click, and any can be removed.  The list
 * follows the store while the pane is in a window.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#import "ui_util.h"

@interface browser_cookies_pane : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate,
                                            WKHTTPCookieStoreObserver>

/*
 * init — the pane's controls, built once, watching the cookie store.
 *
 * Output:
 *   the pane.
 */
- (instancetype)init;

/*
 * rows — the pane's rows, top to bottom, for Settings' stack.
 *
 * Output:
 *   the views.
 */
- (NSArray<NSView *> *)rows;

/*
 * refresh — reread the cookies (when the pane is in a window; otherwise
 * on its next refresh).
 */
- (void)refresh;

@end
