/*
 * shared_subprocess.h — running another program and collecting what it prints.
 */
#import <Foundation/Foundation.h>

/*
 * shared_subprocess_data — run a program, feed it input, and collect the
 * bytes it prints.
 *
 * Inputs:
 *   launch_path — the executable
 *   args        — its arguments
 *   input       — written to its standard input, which is then closed; may be nil
 *   timeout     — seconds before the program is stopped; 0 for no limit
 *   should_stop — polled while it runs, on another thread; return YES to stop
 *                 it early. May be nil
 *   errors      — set to whatever it wrote to standard error, which is thrown
 *                 away if this is NULL
 *   timed_out   — set to YES if the timeout stopped it; may be NULL
 *   status      — set to its exit status, or -1 if it was stopped by the
 *                 timeout or could not be started; may be NULL
 * Output:
 *   its standard output, or nil if it could not be started. Blocks until the
 *   program exits: call it off the main thread.
 */
NSData *shared_subprocess_data(NSString *launch_path, NSArray<NSString *> *args, NSString *input,
                               NSTimeInterval timeout, BOOL (^should_stop)(void), NSString **errors, BOOL *timed_out,
                               int *status);

/*
 * shared_subprocess_run — the same, for a program that prints text.
 *
 * Output:
 *   its standard output, or nil if it could not be started or printed what is
 *   not UTF-8.
 */
NSString *shared_subprocess_run(NSString *launch_path, NSArray<NSString *> *args, NSString *input,
                         NSTimeInterval timeout, BOOL (^should_stop)(void), NSString **errors, BOOL *timed_out,
                         int *status);

/*
 * shared_subprocess_quote — quote a string as one single-quoted shell word.
 *
 * Inputs:
 *   text — any string
 * Output:
 *   the quoted word.
 */
NSString *shared_subprocess_quote(NSString *text);

/*
 * shared_subprocess_arguments — quote words into one shell argument list.
 *
 * Inputs:
 *   words — the words
 * Output:
 *   the words quoted and separated by spaces; "" for none.
 */
NSString *shared_subprocess_arguments(NSArray<NSString *> *words);

/*
 * shared_admin_run — run a shell command as root, once the user has given an
 * administrator's password in macOS's own panel.  macOS does not ask again
 * for five minutes.  Main thread only (NSAppleScript), which it holds up.
 *
 * Inputs:
 *   command — for /bin/sh; quote what goes into it (shared_subprocess_quote)
 *   prompt  — a sentence for the panel: what it is for
 *   output  — set to what it printed; may be NULL
 *   why     — set to what went wrong, or to nil when the user cancelled
 * Output:
 *   YES if it ran and succeeded.
 */
BOOL shared_admin_run(NSString *command, NSString *prompt, NSString **output, NSString **why);

/*
 * shared_claude_path — find the Claude Code command, in the places it is
 * installed to or, failing those, by asking the user's login shell.
 *
 * Output:
 *   path to the executable, or nil if it is not installed. Can run a program:
 *   call it off the main thread.
 */
NSString *shared_claude_path(void);
