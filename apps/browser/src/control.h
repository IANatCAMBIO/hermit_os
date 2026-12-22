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
 * listed in docs/USER_GUIDE.md and the skill (skill/SKILL.md); the handlers in
 * control.m are the one source.
 *
 * Requests are read and answered on a background queue; every handler
 * runs on the main thread, where the windows live.
 */

#import <WebKit/WebKit.h>

@class browser_context;

/* The socket's name in browser_run_dir().                                   */
#define BROWSER_CONTROL_SOCKET "browser.sock"

/* The name the console script posts the page's console lines under (the
 * window keeps them: browser_window.h console_entries).                     */
extern NSString *const browser_console_handler;

/* Posted on the main thread when the session log (browser_control
 * session_log) gains a request or is cleared from view; the object is the
 * controller.                                                               */
extern NSNotificationName const browser_control_log_changed;

/*
 * browser_control_entry — one request automation made, as the session log
 * keeps it: when it arrived, who sent it (the client identity a tab's
 * banner shows), what it asked, the tab it named (0 for none) and the
 * status it was answered with.
 */
@interface browser_control_entry : NSObject
@property (nonatomic, readonly) NSDate    *time;
@property (nonatomic, readonly) NSString  *agent;
@property (nonatomic, readonly) NSString  *method;
@property (nonatomic, readonly) NSString  *path;
@property (nonatomic, readonly) NSUInteger tab_id;
@property (nonatomic, readonly) NSInteger  status;

/*
 * log_line — the entry as one line of a .log file: an ISO 8601 time with
 * milliseconds and zone, the agent, the request, the status and the tab.
 *
 * Output:
 *   e.g. "2026-12-22T09:48:06.123-05:00 Claude Code c544c7d9 (claude, pid
 *   47526): GET /tabs/3/outline -> 200 (tab 3)", no newline.
 */
- (NSString *)log_line;
@end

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

/* Every request answered since launch, oldest first: what Export Log
 * writes.  Kept in memory only, for this session.                          */
@property (nonatomic, readonly) NSArray<browser_control_entry *> *session_log;

/* The part of session_log the Automation popover shows: what came after
 * its last Clear, oldest first.                                             */
@property (nonatomic, readonly) NSArray<browser_control_entry *> *shown_log;

/*
 * clear_shown_log — the popover's Clear: shown_log empties, session_log
 * keeps everything for Export.  Posts browser_control_log_changed.
 */
- (void)clear_shown_log;

/*
 * log_text — session_log as the text of a .log file: a line per request
 * (browser_control_entry log_line), oldest first.
 *
 * Output:
 *   the text, ending with a newline; empty with no requests.
 */
- (NSString *)log_text;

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
