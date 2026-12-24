/*
 * terminal.h — Claude Code in Terminal: opening it, and finding the tab an
 * instance runs in.
 */
#import <Foundation/Foundation.h>

/*
 * terminal_open_claude — open a Terminal window with Claude Code in a folder.
 * When Claude Code quits, the window stays, with a shell in that folder.
 *
 * Inputs:
 *   folder     — the folder; it must exist
 *   session_id — the session to resume, or nil for a new one
 *   done       — called on the main thread with nil, or why it could not be
 */
void terminal_open_claude(NSString *folder, NSString *session_id, void (^done)(NSString *problem));

/*
 * terminal_script — the shell script such a window runs.
 *
 * Inputs:
 *   folder, session_id — terminal_open_claude's
 *
 * Output: the script; its first act is to delete itself.
 */
NSString *terminal_script(NSString *folder, NSString *session_id);

/*
 * terminal_show_tty — bring the Terminal tab on a tty to the front.  macOS
 * asks the user once whether Shepherd may control Terminal.  Main thread.
 *
 * Inputs:
 *   tty     — the device, "/dev/ttys001"
 *   problem — set when it could not be
 *
 * Output: YES on success.
 */
BOOL terminal_show_tty(NSString *tty, NSString **problem);
