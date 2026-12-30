/*
 * shared_subprocess.m — running another program and collecting what it prints.
 */
#import "shared_subprocess.h"

#import <CoreServices/CoreServices.h>

#include <fcntl.h>
#include <signal.h>

/* A program told to stop has this long before it is killed, in seconds. */
static const NSTimeInterval stop_grace = 3.0;

/*
 * shared_subprocess_environment — this process's environment with Claude Code's
 * own session variables taken out.
 *
 * The app may itself have been started from inside a Claude Code session —
 * from a terminal running one, or by that session — in which case it inherits
 * CLAUDECODE, CLAUDE_CODE_SESSION_ID, the messaging socket and the rest. A
 * claude launched with those set takes itself for a nested child of that
 * session and will not use the signed-in account: it answers "Not logged in"
 * however well signed in the user is. Clearing them makes the subprocess an
 * ordinary top-level run whatever launched the app.
 *
 * An ANTHROPIC_* variable that is set but empty goes too, for the reason
 * given at that test. One with a value is the user's own API configuration
 * and is passed through untouched.
 *
 * Output:
 *   the environment to give a subprocess.
 */
static NSDictionary<NSString *, NSString *> *
shared_subprocess_environment(void)
{
    NSMutableDictionary<NSString *, NSString *> *environment =
        [NSProcessInfo.processInfo.environment mutableCopy];

    BOOL stripped = NO;

    for (NSString *name in environment.allKeys) {
        if ([name isEqualToString:@"CLAUDECODE"] || [name isEqualToString:@"CLAUDE_PID"] ||
            [name hasPrefix:@"CLAUDE_CODE_"]) {
            [environment removeObjectForKey:name];
            stripped = YES;
            continue;
        }
        /*
         * An ANTHROPIC_* variable set to nothing is worse than absent. Claude
         * Code takes the presence of ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN
         * as "use an API key", stops consulting the keychain, then finds no
         * key to use and reports "Not logged in" with authMethod "none" --
         * measured, not guessed: an empty value reproduces that exactly,
         * while a wrong-but-present key reports "api_key" instead. An empty
         * value cannot be a usable setting for any of them, so it goes.
         */
        if ([name hasPrefix:@"ANTHROPIC_"] &&
            [environment[name] stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) {
            [environment removeObjectForKey:name];
            stripped = YES;
        }
    }
    /*
     * With nothing to take out, nothing is put in: nil leaves the subprocess
     * to inherit the environment as it stands. Handing NSTask a dictionary
     * replaces the environment wholesale with this process's idea of it,
     * which is not always the whole of what a child would otherwise have
     * had — not a difference worth risking when there is nothing to strip.
     */
    return stripped ? environment : nil;
}

/*
 * stop_task — ask a program to end, and kill it if it does not. Blocks for up
 * to stop_grace.
 *
 * Inputs:
 *   task — the running program
 */
static void
stop_task(NSTask *task)
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:stop_grace];

    [task terminate];
    while (task.isRunning && deadline.timeIntervalSinceNow > 0) {
        [NSThread sleepForTimeInterval:0.1];
    }
    if (task.isRunning) {
        kill(task.processIdentifier, SIGKILL);
    }
}

/*
 * shared_subprocess_data — see shared_subprocess.h.
 */
NSData *
shared_subprocess_data(NSString *launch_path, NSArray<NSString *> *args, NSString *input,
                       NSTimeInterval timeout, BOOL (^should_stop)(void), NSString **errors, BOOL *timed_out,
                       int *status)
{
    NSTask *task = [[NSTask alloc] init];
    NSPipe *output = [NSPipe pipe];
    NSPipe *problems = errors != NULL ? [NSPipe pipe] : nil;
    NSPipe *feed = input != nil ? [NSPipe pipe] : nil;
    NSError *error = nil;
    dispatch_group_t collecting = dispatch_group_create();
    dispatch_semaphore_t exited = dispatch_semaphore_create(0);
    __block NSData *problem_data = nil;
    __block BOOL killed = NO;
    NSData *data;

    task.executableURL = [NSURL fileURLWithPath:launch_path];
    task.arguments = args;
    NSDictionary<NSString *, NSString *> *environment = shared_subprocess_environment();

    if (environment != nil) {
        task.environment = environment;
    }
    task.standardOutput = output;
    task.standardError = problems ?: NSFileHandle.fileHandleWithNullDevice;
    task.standardInput = feed ?: NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:&error]) {
        if (errors != NULL) {
            *errors = error.localizedDescription;
        }
        if (status != NULL) {
            *status = -1;
        }
        return nil;
    }
    /*
     * Standard error is drained on its own queue: left unread it fills its
     * pipe and stops the program, which would look like a hang.
     */
    if (problems != nil) {
        dispatch_group_async(collecting, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            problem_data = [problems.fileHandleForReading readDataToEndOfFile];
        });
    }
    /*
     * A watchdog on its own queue, so neither a program that never answers nor
     * one the user has stopped waiting for can hold everything open. It polls
     * when there is a Cancel, which has to take effect while the program is
     * still running, not once it finishes.
     */
    if (timeout > 0 || should_stop != nil) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSDate *deadline = timeout > 0 ? [NSDate dateWithTimeIntervalSinceNow:timeout] : NSDate.distantFuture;

            while (task.isRunning) {
                NSTimeInterval left = deadline.timeIntervalSinceNow;

                if (left <= 0 || (should_stop != nil && should_stop())) {
                    killed = left <= 0;
                    stop_task(task);
                    return;
                }
                left = should_stop != nil ? MIN(left, 0.25) : left;
                dispatch_semaphore_wait(exited, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(left * NSEC_PER_SEC)));
            }
        });
    }
    /*
     * The input goes out on its own queue. A pipe holds only so much, so a
     * prompt bigger than that would block here until the program drained it,
     * while the program could be blocked writing output nobody is reading
     * yet — a deadlock that only shows up once the prompt grows. A program
     * that exits without reading it all must be an error here, not a SIGPIPE
     * that ends this app.
     */
    if (feed != nil) {
        fcntl(feed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1);
        dispatch_group_async(collecting, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [feed.fileHandleForWriting writeData:[input dataUsingEncoding:NSUTF8StringEncoding] error:NULL];
            [feed.fileHandleForWriting closeAndReturnError:NULL];
        });
    }
    data = [output.fileHandleForReading readDataToEndOfFile];
    dispatch_group_wait(collecting, DISPATCH_TIME_FOREVER);
    [task waitUntilExit];
    dispatch_semaphore_signal(exited);

    if (errors != NULL) {
        *errors = [[[NSString alloc] initWithData:problem_data ?: [NSData data]
                                         encoding:NSUTF8StringEncoding]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    if (timed_out != NULL) {
        *timed_out = killed;
    }
    if (status != NULL) {
        *status = killed ? -1 : task.terminationStatus;
    }
    return data;
}

/*
 * shared_subprocess_run — see shared_subprocess.h.
 */
NSString *
shared_subprocess_run(NSString *launch_path, NSArray<NSString *> *args, NSString *input,
                      NSTimeInterval timeout, BOOL (^should_stop)(void), NSString **errors, BOOL *timed_out,
                      int *status)
{
    NSData *data = shared_subprocess_data(launch_path, args, input, timeout, should_stop, errors, timed_out, status);

    return data != nil ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

/*
 * shared_subprocess_quote — quote a string as one single-quoted shell word.
 *
 * Inputs:
 *   text — any string
 * Output:
 *   the quoted word, with embedded single quotes escaped.
 */
NSString *
shared_subprocess_quote(NSString *text)
{
    return [NSString stringWithFormat:@"'%@'", [text stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

/*
 * shared_subprocess_arguments — quote a list of words into one shell argument list.
 *
 * Inputs:
 *   words — the words, each quoted as a single shell word
 * Output:
 *   the words quoted and separated by spaces; "" for an empty list.
 */
NSString *
shared_subprocess_arguments(NSArray<NSString *> *words)
{
    NSMutableArray<NSString *> *quoted = [NSMutableArray arrayWithCapacity:words.count];

    for (NSString *word in words) {
        [quoted addObject:shared_subprocess_quote(word)];
    }
    return [quoted componentsJoinedByString:@" "];
}

/*
 * script_quote — a string as AppleScript writes one.
 *
 * Inputs:
 *   text — the string
 * Output:
 *   it, in double quotes.
 */
static NSString *
script_quote(NSString *text)
{
    return [NSString stringWithFormat:@"\"%@\"",
        [[text stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
            stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
}

/*
 * shared_admin_run — see shared_subprocess.h.
 */
BOOL
shared_admin_run(NSString *command, NSString *prompt, NSString **output, NSString **why)
{
    NSString *source = [NSString stringWithFormat:@"do shell script %@ with prompt %@ with administrator privileges "
                                                   "without altering line endings",
                                                  script_quote(command), script_quote(prompt)];
    NSDictionary *error = nil;
    NSAppleEventDescriptor *printed = [[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&error];

    if (output != NULL) {
        *output = printed.stringValue;
    }
    if (printed == nil) {
        *why = [error[NSAppleScriptErrorNumber] intValue] == userCanceledErr
            ? nil : error[NSAppleScriptErrorMessage] ?: @"macOS did not say why.";
    }
    return printed != nil;
}

/*
 * shared_claude_path — find the Claude Code command.
 *
 * A launched .app inherits only /usr/bin:/bin:/usr/sbin:/sbin, and Claude Code
 * installs itself outside all four, so the usual places are tried first and
 * the user's login shell asked only if none of them has it.
 *
 * Output:
 *   path to the executable, or nil if it is not installed.
 */
NSString *
shared_claude_path(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        @"~/.claude/local/claude", @"~/.local/bin/claude", @"/opt/homebrew/bin/claude",
        @"/usr/local/bin/claude", @"~/.bun/bin/claude", @"/opt/local/bin/claude",
    ];
    NSString *shell = NSProcessInfo.processInfo.environment[@"SHELL"] ?: @"/bin/sh";
    NSString *found;

    for (NSString *candidate in candidates) {
        NSString *path = candidate.stringByExpandingTildeInPath;

        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    /* A login shell knows about version managers, which put it anywhere. */
    found = [shared_subprocess_run(shell, @[ @"-lc", @"command -v claude" ], nil, 20.0, nil, NULL, NULL, NULL)
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    found = [found componentsSeparatedByString:@"\n"].firstObject;
    return found.length > 0 && [fm isExecutableFileAtPath:found] ? found : nil;
}
