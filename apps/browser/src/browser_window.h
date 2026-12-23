/*
 * browser_window — one tab: a window with a toolbar (back, forward,
 * reload; the address item, which holds the certificate lock before the
 * field and the bookmark star at its end; the content blocker's shield,
 * whose popover reports the page; and a ⋯ menu for reader mode,
 * downloads, the Library and tab sorting), the
 * bookmarks bar as a title-bar accessory, a Find bar, the WKWebView and
 * a status bar.  Tabs are macOS window tabs: every tab is one of these
 * windows, grouped under one tab bar by the system (tabbingMode), so the
 * tab bar, its drag-to-reorder, ⌘⇧[ ] and the Window menu's tab commands
 * are AppKit's.
 *
 * A window is ordinary or private.  Private tabs share one in-memory
 * website data store (cookies, caches) that goes when the last of them
 * closes, record no history, and group under their own tab bar.
 *
 * Window-scope commands (commands.h) reach the key window's controller
 * through run_command: and validateUserInterfaceItem:.  The controller
 * releases itself when its window closes.
 *
 * For automation (control.h) every tab has a number, keeps the page's
 * console output, tells who asks when a load finishes, and exposes a
 * dialog the page put up so it can be answered without the mouse.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#import "blocker_popover.h"
#import "ui_util.h"

@interface browser_window : NSWindowController <NSUserInterfaceValidations>

/*
 * init_with_context:private:data_store:configuration: — a tab.  Nothing is
 * loaded until load_url:, show_home or show_start_page.
 *
 * Inputs:
 *   context       — the app's store, blocker and plugins
 *   is_private    — YES for a private tab
 *   data_store    — the website data store to share (a private group's);
 *                   nil for the default (ordinary) or a new one (private)
 *   configuration — a configuration WebKit handed over for a popup
 *                   (createWebViewWithConfiguration), which must be used as
 *                   it is; nil to build one
 *
 * Output:
 *   the controller, its window built but not shown.
 */
- (instancetype)init_with_context:(browser_context *)context
                          private:(BOOL)is_private
                       data_store:(WKWebsiteDataStore *)data_store
                    configuration:(WKWebViewConfiguration *)configuration;

/*
 * open_window_with_context:private: — a new window (its own tab group),
 * shown and made key.
 *
 * Inputs:
 *   context    — the app's store, blocker and plugins
 *   is_private — YES for a private window
 *
 * Output:
 *   its controller.
 */
+ (browser_window *)open_window_with_context:(browser_context *)context private:(BOOL)is_private;

/*
 * all_windows — every open tab, in opening order.
 *
 * Output:
 *   the controllers (a copy).
 */
+ (NSArray<browser_window *> *)all_windows;

/*
 * window_with_id: — the open tab with a number (tab_id).
 *
 * Inputs:
 *   tab_id — the number
 *
 * Output:
 *   the controller, or nil when no open tab has it.
 */
+ (browser_window *)window_with_id:(NSUInteger)tab_id;

/* The tab's number: from 1 up in opening order, never reused in a run.    */
@property (nonatomic, assign, readonly) NSUInteger tab_id;

/*
 * front_window — the tab to act on from the app's menus: the key window's
 * when that is a tab, else the main window's, else the most recently
 * opened visible ordinary tab, else any.
 *
 * Output:
 *   the controller, or nil when no tab is open.
 */
+ (browser_window *)front_window;

/* The tab's web view.                                                       */
@property (nonatomic, strong, readonly) WKWebView *web_view;

/* The app's store, blocker and plugins, as given at init.                   */
@property (nonatomic, strong, readonly) browser_context *context;

/* The current page's host, lower case, or nil without one (a local file).   */
@property (nonatomic, copy, readonly) NSString *current_host;

/* What the current page loaded and what the blocker stopped, from its
 * commit on (blocker_popover.h).                                            */
@property (nonatomic, strong, readonly) browser_page_report *page_report;

/*
 * reload_when_blocker_ready — reload the page the next time the content
 * blocker's rules change with nothing left compiling (adblock.h busy):
 * call it before the change that should show, which always posts.
 */
- (void)reload_when_blocker_ready;

/*
 * start_element_picker — the element picker: until a click or Esc, the
 * element under the mouse is outlined, as the Web Inspector does, with
 * the selector that would hide it; a click hides it, on this page at once
 * and on the site's pages from then on (adblock.h hide_selector:on_site:).
 * The selector is the element's id, else its tag and class names, else its
 * name attribute, else its place under the nearest ancestor with one of
 * those.  The page itself and its body cannot be picked.
 */
- (void)start_element_picker;

/* YES for a private tab.                                                    */
@property (nonatomic, assign, readonly) BOOL is_private;

/* The current page's URL as text, or @"" before the first load.            */
@property (nonatomic, readonly) NSString *current_url;

/* Reader mode is showing the page's main text (the reader-mode command). */
@property (nonatomic, assign, readonly) BOOL reader_on;

/*
 * load_url: — go to a URL.
 *
 * Inputs:
 *   url — the URL
 */
- (void)load_url:(NSURL *)url;

/*
 * load_input: — go where the address bar's text says (url_input.h): a URL,
 * a host, or a search.
 *
 * Inputs:
 *   text — what was typed
 */
- (void)load_input:(NSString *)text;

/*
 * show_home — go to the home page (Settings ▸ General); the start page
 * (show_start_page) when that is empty.
 */
- (void)show_home;

/*
 * show_start_page — what a new tab or window shows: the bundled, static
 * new_tab.html, loaded as a string with no base URL so the page's address
 * is about:blank (the address field stays empty, no history is recorded,
 * nothing is fetched), then the keyboard in the address field with its
 * text selected, ready for an address or a search.
 */
- (void)show_start_page;

/*
 * open_tab_with_url: — a new tab beside this one, in this window's tab
 * group (and privacy), showing a URL.
 *
 * Inputs:
 *   url      — the URL, or nil for the start page (show_start_page)
 *   in_front — YES to make it the key tab, NO to open it behind
 *
 * Output:
 *   the new tab's controller.
 */
- (browser_window *)open_tab_with_url:(NSURL *)url in_front:(BOOL)in_front;

/*
 * add_tab: — a new tab beside this one, in this window's tab group (and
 * privacy), showing nothing yet.
 *
 * Inputs:
 *   in_front — YES to make it the key tab, NO to open it behind
 *
 * Output:
 *   the new tab's controller.
 */
- (browser_window *)add_tab:(BOOL)in_front;

/*
 * session_entry — what the session file keeps of this tab (session.h):
 * its address, title and WebKit's back-forward state; for a restored tab
 * not yet selected, what it was restored with.
 *
 * Output:
 *   {"url": string ("" for none), "title": string, "state": NSData, absent
 *   when the tab has no page}.
 */
- (NSDictionary<NSString *, id> *)session_entry;

/*
 * restore_session_entry:now: — give the tab what session_entry gave
 * before a crash.  Now: its page loads at once, Back and Forward as they
 * were.  Otherwise, so a window of many tabs does not load them all at
 * once, its tab shows the saved title, current_url answers the saved
 * address, and the page loads when the tab is first selected.
 *
 * Inputs:
 *   entry — {"url", "title", "state"} as session_entry gives
 *   now   — YES to load it now
 */
- (void)restore_session_entry:(NSDictionary<NSString *, id> *)entry now:(BOOL)now;

/*
 * focus_address — put the cursor in the address field with its text
 * selected (Open Location).
 */
- (void)focus_address;

/*
 * run_command: — the action of every window-scope command item.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)run_command:(id)sender;

/*
 * show_status: — a message in the status bar until the next one or the
 * mouse leaves a link.
 *
 * Inputs:
 *   message — the text; empty clears
 */
- (void)show_status:(NSString *)message;

/*
 * show_passing_status: — a message in the status bar that is held for a
 * moment, then fades out (shared_ui_status_show), for news that needs no
 * answer: what automation did outside any one tab.  A hover or the next
 * message replaces it.
 *
 * Inputs:
 *   message — the text
 */
- (void)show_passing_status:(NSString *)message;

/* automation_agent — who is driving this tab over the control socket
 * (control.h): the name the client gave and the process it runs under.
 * Set, a red banner across the top of the tab, above the page, names it,
 * so the user can tell which agent it is.  Only a tab a request acted on
 * (a /tabs/{id} route, or the tab POST /tabs opened) gets it; it stays until
 * automation is switched off (store_changed: sets it nil) or another
 * agent takes over the tab.  nil (the default) hides the notice.          */
@property (nonatomic, copy) NSString *automation_agent;

/* A load is asked for or under way and has not finished: from load_url:
 * (or a navigation WebKit started) to the page, the error page or a
 * cancelled load.                                                           */
@property (nonatomic, readonly) BOOL load_pending;

/*
 * when_loaded: — run a block when the pending load finishes (the page, or
 * the error page for one that could not be reached), when it is cancelled
 * or the tab closes first, or at once when none is pending.  Blocks run
 * once, in order, on the main thread.
 *
 * Inputs:
 *   block — takes YES for a page, NO for anything else
 */
- (void)when_loaded:(void (^)(BOOL ok))block;

/* What the page wrote to the console and the errors it raised since its
 * load committed, oldest first, at most browser_look_console_keep: each
 * {"level", "text", "source", "line", "time"}.                              */
@property (nonatomic, readonly) NSArray<NSDictionary<NSString *, id> *> *console_entries;

/*
 * clear_console — forget the console entries.
 */
- (void)clear_console;

/* The dialog the page has up, waiting for an answer, or nil: {"kind":
 * "alert" | "confirm" | "prompt" | "auth" | "permission" | "redirect", "message",
 * "host", and for a prompt "default", for auth "realm", for a permission
 * (camera, microphone, screen) "device", for a redirect "to", the host.}   */
@property (nonatomic, readonly) NSDictionary<NSString *, id> *pending_dialog;

/*
 * answer_dialog: — answer the pending dialog as the user would with the
 * panel: it closes and the page gets the answer.
 *
 * Inputs:
 *   answer — {"accept": bool (OK / Sign In, else Cancel), "text" (a
 *            prompt's answer), "user" and "password" (auth), "remember"
 *            (a permission or a redirect: store the answer as the site's own)}
 *
 * Output:
 *   YES when a dialog was answered, NO when none was pending.
 */
- (BOOL)answer_dialog:(NSDictionary<NSString *, id> *)answer;

@end
