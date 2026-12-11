/*
 * session — the open tabs, kept on disk while the app runs and reopened at
 * the next launch, whether the app quit or crashed.
 *
 * The session file (BROWSER_SESSION_FILE in the data directory,
 * browser_paths.h) holds every ordinary window front to back: its frame,
 * its tabs in tab-bar order and which one is selected, and for each tab
 * its address, title and WebKit's back-forward state (interactionState),
 * so Back and Forward work again after a restore.  Private tabs are never
 * written.
 *
 *   {"version": 1,
 *    "windows": [{"frame": "{{x, y}, {w, h}}", "selected": 0,
 *                 "tabs": [{"url": "...", "title": "...", "state": "<base64>"}]}]}
 *
 * save_if_changed runs on the app's poll (browser_look_poll_s): it builds
 * the file's bytes on the main thread (the windows are AppKit's) and, only
 * when they differ from the last written, writes them atomically on a
 * background queue, so a crash loses at most the last second.  A quit
 * (finish) writes the tabs as they stand before the windows close.
 */

#import <Cocoa/Cocoa.h>

#import "browser_window.h"

@interface browser_session : NSObject

/*
 * init_with_path: — a session kept in a file.
 *
 * Inputs:
 *   path — the session file
 *
 * Output:
 *   the session; nothing is read or written yet.
 */
- (instancetype)init_with_path:(NSString *)path;

/*
 * restore_with_context: — reopen the last session's windows in their places, front window last (and key).  Each window's
 * selected tab loads now; the others show their titles and load when first
 * selected (browser_window restore_session_entry:now:).
 *
 * Inputs:
 *   context — the app's store, blocker and plugins
 *
 * Output:
 *   the front window's selected tab, or nil when there was nothing to
 *   restore (no file, an unreadable file, no tabs).
 */
- (browser_window *)restore_with_context:(browser_context *)context;

/*
 * save_if_changed — write the open tabs when they differ from what was
 * last written.  Does nothing after finish.
 */
- (void)save_if_changed;

/*
 * finish — the app is quitting: write the tabs and wait for the write,
 * then stop saving, so the windows closing after this do not empty it.
 */
- (void)finish;

@end
