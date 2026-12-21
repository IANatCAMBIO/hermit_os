/*
 * vault — filling sign-in forms and one-time codes from Vault.
 *
 * Vault runs Browser's plugin (vault_plugin/), which answers on a local
 * socket (vault_protocol.h).  While the setting is on, a user script
 * puts a small fill button beside every sign-in and one-time-code field.
 * Only a click on one asks Vault which entries are for that site: the one
 * there is fills that field at once, several are offered in a menu, and
 * with none the menu says why.  Nothing is ever submitted.
 *
 * Nothing opens by itself: a menu popped up by a field's focus would
 * swallow what is being typed (a password manager's auto-type, above all).
 * Edit ▸ Fill from Vault offers the same entries in the same menu, and
 * fills the user name and password together.
 *
 * Only HTTPS is served, and the site asked about is the page's, as WebKit
 * reports it, never one the page names.  A field in a frame is served when
 * the frame is HTTPS and part of the page's own site (browser_vault_same_site):
 * many sign-in forms are, client.schwab.com's among them.  A frame from
 * anywhere else (an advertisement, a widget) is not.  Values go from the
 * socket into the field's frame, if it still has the origin it had when
 * the entries were offered, and are kept nowhere.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#include "store.h"

/* The name the script posts under, in WebKit's client content world.      */
#define VAULT_HANDLER "browser_vault"

@interface browser_vault : NSObject

/*
 * init_with_store: — the integration's setting over a store.
 *
 * Inputs:
 *   store — the app's store
 */
- (instancetype)init_with_store:(browser_store *)store;

/* Whether the integration is on (BROWSER_SETTING_VAULT; off until the
 * user turns it on).  Off, no page gets the script and Vault is never
 * contacted.  Writing it posts browser_store_changed_note, on which every
 * tab follows.                                                             */
@property (nonatomic, assign) BOOL enabled;

/*
 * user_script — the page script, for every frame, at document end, in
 * the client world.  It uses helpers of autofill's script, which must be
 * added before it.
 *
 * Output:
 *   the script.
 */
+ (WKUserScript *)user_script;

@end

/*
 * browser_vault_same_site — are two hosts one site: the same, or both a
 * domain or under it, where nobody but its owner can register names
 * (vault_is_shared_suffix)?  "client.schwab.com" and
 * "sws-gateway-nr.schwab.com" are; "a.github.io" and "b.github.io", or two
 * IP addresses that differ, are not.
 *
 * Inputs:
 *   a, b — the hosts, as WebKit reports them
 *
 * Output:
 *   YES when they are one site.
 */
BOOL browser_vault_same_site(NSString *a, NSString *b);

/*
 * browser_vault_tab — the integration in one tab.  Main thread only.
 */
@interface browser_vault_tab : NSObject

/*
 * init_with_vault:web_view: — for a tab's web view.
 *
 * Inputs:
 *   vault  — the setting
 *   web_view — the tab's web view, held weakly
 */
- (instancetype)init_with_vault:(browser_vault *)vault web_view:(WKWebView *)web_view;

/*
 * message:frame: — the page script's message: a fill button was clicked,
 * the command found its field, or a field took focus.  While the
 * integration is off, only takes the buttons out of the frame.
 *
 * Inputs:
 *   body  — {"kind": "login", "otp" or "focus", "field": "username",
 *           "password", "otp" or "all" (the command), "x", "y", "w", "h"}:
 *           the button's or field's rectangle in its frame's viewport
 *   frame — where it came from
 */
- (void)message:(NSDictionary *)body frame:(WKFrameInfo *)frame;

/*
 * fill — the Fill from Vault command: offer a menu for the focused
 * field, in the page or in the frame that has the focus, or the page's
 * first sign-in or code field.
 */
- (void)fill;

/*
 * cancel — drop answers still on their way: the page is going, or the
 * tab is.
 */
- (void)cancel;

/*
 * setting_changed — the integration was switched: put the fill buttons in
 * the open page, or take them out.  A frame in it gets them when it next
 * loads, and loses them at the first click or focus in it.
 */
- (void)setting_changed;

@end
