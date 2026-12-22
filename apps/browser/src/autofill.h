/*
 * autofill — filling forms with saved addresses and payment cards.
 *
 * A user script (user_script) watches every page: when a field it
 * recognises as part of an address or card form takes focus while empty,
 * it posts a request (message handler AUTOFILL_HANDLER) for the form's
 * visible fields, with where the focused one is; the window answers with a native
 * menu of the saved addresses or cards (menu_for_request:), and the choice
 * is filled in through the script's window.__browser_autofill_fill.  A
 * field is recognised by its HTML autocomplete attribute first, then by
 * its name, id, placeholder and label (recognise_field in the script).
 *
 * Addresses live in the shared database (store.h).  A card's record does
 * too, but its NUMBER is in the macOS Keychain under the card's id
 * (card_number:, set_card_number:for_card:, remove_card_number:), so the
 * shared file and its backups never hold one.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#include "store.h"

/* The name the script posts requests under.                                */
#define AUTOFILL_HANDLER "browser_autofill"

/* The two kinds of form.                                                    */
typedef NS_ENUM(NSInteger, browser_autofill_kind) {
    browser_autofill_address,
    browser_autofill_card,
};

/* Posted when the saved addresses or cards changed.                         */
extern NSString *const browser_autofill_changed;

/*
 * browser_autofill_locate — where to drop a menu for a field or button a
 * page script reported.  The script gives the field's rectangle in its own
 * frame's viewport, in CSS pixels; the web view is flipped and scaled by
 * the zoom.  A field in a frame is moved by where the frame's element sits
 * in the page, which the page is asked for: the one visible frame element
 * whose address has the frame's origin.  A frame that cannot be told apart
 * that way (two alike, one that went elsewhere, one inside another frame)
 * is not placed.
 *
 * Inputs:
 *   view  — the web view
 *   frame — the frame the message came from
 *   body  — the script's message, with "x", "y" and "h"
 *   then  — called on the main thread with the field's lower-left corner in
 *           the view, or the middle of the view's top edge when that is
 *           not known or out of sight; at once for the main frame
 */
void browser_autofill_locate(WKWebView *view, WKFrameInfo *frame, NSDictionary *body, void (^then)(NSPoint at));

@interface browser_autofill : NSObject

/*
 * init_with_store: — the autofill for a store.
 *
 * Inputs:
 *   store — the app's store
 */
- (instancetype)init_with_store:(browser_store *)store;

/* Whether forms are offered a fill when a field takes focus (setting
 * BROWSER_SETTING_AUTOFILL; the Fill commands work regardless).          */
@property (nonatomic, assign) BOOL enabled;

/*
 * user_script — the page script, injected at document end in every frame,
 * in WebKit's client content world: the page cannot see its names, define
 * them first, or post to its message handler.  request_script: and the
 * fill scripts run in that world too.
 *
 * Output:
 *   the script.
 */
+ (WKUserScript *)user_script;

/*
 * request_script: — JavaScript that asks the page to post a request for
 * the form around its focused field (or the first form of that kind),
 * as the Fill commands do.
 *
 * Inputs:
 *   kind — address or card
 *
 * Output:
 *   the JavaScript.
 */
+ (NSString *)request_script:(browser_autofill_kind)kind;

/*
 * menu_for_request:encrypted:fill: — the menu answering a request: one item per
 * saved address or card, "Edit Autofill…" (opens Settings) when there
 * are none.
 *
 * Inputs:
 *   body      — the request the script posted (kind, batch)
 *   encrypted — NO for a page that came over plain HTTP: the menu then
 *               warns before a card
 *   fill      — called with the JavaScript that fills the form when an item
 *               is chosen
 *
 * Output:
 *   the menu, or nil when the request is not one of ours.
 */
- (NSMenu *)menu_for_request:(NSDictionary *)body encrypted:(BOOL)encrypted fill:(void (^)(NSString *script))fill;

/*
 * card_number: — a card's number from the Keychain.
 *
 * Inputs:
 *   card — the card's id
 *
 * Output:
 *   the number, or nil when the Keychain has none (or refused).
 */
+ (NSString *)card_number:(int64_t)card;

/*
 * set_card_number:for_card: — keep a card's number in the Keychain,
 * replacing any.
 *
 * Inputs:
 *   number — the digits
 *   card   — the card's id
 *
 * Output:
 *   YES when stored.
 */
+ (BOOL)set_card_number:(NSString *)number for_card:(int64_t)card;

/*
 * remove_card_number: — forget a card's number.
 *
 * Inputs:
 *   card — the card's id
 */
+ (void)remove_card_number:(int64_t)card;

/*
 * card_number_valid: — is this a card number: 12 to 19 digits (spaces
 * allowed) passing the Luhn check?
 *
 * Inputs:
 *   number — what was typed
 *
 * Output:
 *   the digits alone when valid, else nil.
 */
+ (NSString *)card_number_valid:(NSString *)number;

/*
 * address_summary: — one line naming an address, for menus and lists.
 *
 * Inputs:
 *   a — the address
 *
 * Output:
 *   "Given Family, 1 Street, City" or what of it exists.
 */
+ (NSString *)address_summary:(const browser_address *)a;

/*
 * card_summary: — one line naming a card.
 *
 * Inputs:
 *   c — the card
 *
 * Output:
 *   "Card ending 1234 — Holder, 12/2030".
 */
+ (NSString *)card_summary:(const browser_card *)c;

/*
 * import_firefox_addresses:added:error: — the saved addresses of a
 * Firefox profile (autofill-profiles.json) into the store, those already
 * here (same name, street and postal code) skipped.  Firefox's cards are
 * encrypted with its own key store and cannot be read: none come over.
 *
 * Inputs:
 *   profile — the profile folder
 *   added   — out: how many were added
 *   error   — out: why it failed, or nil
 *
 * Output:
 *   YES on success (no file counts as success with 0 added).
 */
- (BOOL)import_firefox_addresses:(NSString *)profile added:(NSUInteger *)added error:(NSString **)error;

@end
