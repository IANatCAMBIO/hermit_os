/*
 * control — automation: Browser driven from outside, by Claude Code or any
 * local program, over HTTP on a Unix socket in the data directory
 * (BROWSER_CONTROL_SOCKET, browser_paths.h; a directory too deep for a
 * socket path moves it to the temporary folder: socket_path says).  Off
 * by default; Settings ▸
 * General switches it on (BROWSER_SETTING_CONTROL).  The socket is made
 * owner-only, so only the user's own processes reach it; while it is on,
 * everything the user can see or do in the browser is reachable through
 * it, cookies and history included, so it is a deliberate choice.
 *
 * The protocol is plain HTTP/1.1 (http.h): one request per connection,
 * JSON in and out (or text, HTML, PNG where that is the natural answer),
 * so `curl --unix-socket` is the whole client.  Every tab has a number
 * (browser_window.h tab_id); /tabs lists them.  A tab's page is read as
 * an outline (its headings, text, links and controls, each control with
 * a reference, @N) or as its main text, acted on by reference or CSS
 * selector, pictured, and asked anything in JavaScript.  The routes are
 * listed in USER_GUIDE.md and the skill (skill/SKILL.md); the handlers in
 * control.m are the one source.
 *
 * Requests are read and answered on a background queue; every handler
 * runs on the main thread, where the windows live.
 */

#import <WebKit/WebKit.h>

@class browser_context;

/* The socket's name in the data directory.                                  */
#define BROWSER_CONTROL_SOCKET "control.sock"

/* The name the console script posts the page's console lines under (the
 * window keeps them: browser_window.h console_entries).                     */
extern NSString *const browser_console_handler;

@interface browser_control : NSObject

/*
 * init_with_context: — the controller, not yet listening.
 *
 * Inputs:
 *   context — the app's store and windows' context (held weakly)
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_context:(browser_context *)context;

/*
 * start — listen when the setting says so.  Once, at launch.
 */
- (void)start;

/*
 * stop — stop listening and remove the socket.  At quit, and when the
 * setting is switched off.
 */
- (void)stop;

/* The setting: automation allowed.  Writing it stores the setting, posts
 * browser_store_changed_note, and starts or stops listening.              */
@property (nonatomic, assign) BOOL enabled;

/* Where the socket is (whether or not it is listening).                     */
@property (nonatomic, readonly) NSString *socket_path;

/* Listening now.                                                            */
@property (nonatomic, readonly) BOOL listening;

/*
 * user_scripts — the scripts every tab installs while automation is on
 * (none while it is off, so everyday browsing pays nothing for them): the
 * outline and action script, in the client world where a page cannot
 * reach it, and the console script, in the page's world where the console
 * is; both in the main frame only.
 *
 * Output:
 *   the scripts.
 */
+ (NSArray<WKUserScript *> *)user_scripts;

/*
 * inject_into: — run user_scripts' two scripts in a page already loaded,
 * for automation switched on while it was open (each script does nothing
 * when it is already there).
 *
 * Inputs:
 *   view — the tab's web view
 */
+ (void)inject_into:(WKWebView *)view;

@end
