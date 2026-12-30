/*
 * shared_claude.m — a question to Claude Code.
 */
#import "shared_claude.h"

#import "shared_subprocess.h"
#import "shared_ui.h"

static const int rounds_max        = 4;    /* tries when the sign-in reads as absent */
static const NSTimeInterval round_pause    = 8.0;   /* seconds between those tries */
static const NSTimeInterval answer_timeout = 600.0;

/*
 * parse_json — parse JSON text.
 *
 * Inputs:
 *   text — the text; may be nil, or hold what cannot be written as UTF-8
 * Output:
 *   the value, or nil if there is none.
 */
static id
parse_json(NSString *text)
{
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];

    return data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

/*
 * quoted — a short excerpt of a program's output, for showing the user
 * when it said something unexpected.
 *
 * Inputs:
 *   text — the output; may be nil or empty
 * Output:
 *   the excerpt on its own lines, or "" when there is nothing to show.
 */
static NSString *
quoted(NSString *text)
{
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

    if (trimmed.length == 0) {
        return @"";
    }
    if (trimmed.length > 400) {
        trimmed = [[trimmed substringToIndex:400] stringByAppendingString:@"\u2026"];
    }
    return [@"\n\n" stringByAppendingString:trimmed];
}

/*
 * shared_claude_json_array — pull the JSON array out of a model's reply.
 *
 * The reply is asked for as a bare array, but a model may wrap it in a code
 * fence or put a sentence either side, and a reply cut short by a timeout or
 * an output limit loses its closing bracket. All three are recovered here, so
 * that a usable answer is not thrown away over its packaging.
 *
 * Inputs:
 *   answer — what the program printed
 * Output:
 *   the parsed array, or nil if there is no usable array in it.
 */
NSArray *
shared_claude_json_array(NSString *answer)
{
    NSRange open = [answer rangeOfString:@"["];
    NSRange close = [answer rangeOfString:@"]" options:NSBackwardsSearch];
    NSRange last_object;
    NSString *body;
    id parsed;

    if (open.location == NSNotFound) {
        return nil;
    }
    if (close.location != NSNotFound && close.location > open.location) {
        body = [answer substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
        parsed = parse_json(body);
        if ([parsed isKindOfClass:NSArray.class]) {
            return parsed;
        }
    }

    /* Truncated: keep everything up to the last complete entry and close it. */
    last_object = [answer rangeOfString:@"}" options:NSBackwardsSearch];
    if (last_object.location == NSNotFound || last_object.location < open.location) {
        return nil;
    }
    body = [[answer substringWithRange:NSMakeRange(open.location,
                                                   last_object.location - open.location + 1)]
               stringByAppendingString:@"]"];
    parsed = parse_json(body);
    return [parsed isKindOfClass:NSArray.class] ? parsed : nil;
}

/*
 * log_dir — the directory the diagnostic log is written to.
 *
 * Output:
 *   ~/Library/Logs/<app>, created if needed, or nil if it could not be.
 */
static NSString *
log_dir(void)
{
    NSString *dir = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs"]
                        stringByAppendingPathComponent:shared_ui_app_name()];

    if (![NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:NULL]) {
        return nil;
    }
    return dir;
}

/*
 * log_write — record a diagnostic report for a question that failed.
 *
 * The whole report is kept, not the trimmed version the alert shows, because
 * the useful part of a failure is usually the part too long to put in a
 * dialog. Each run replaces the previous report rather than appending, so the
 * file stays small and always describes the run the user just saw fail.
 *
 * Inputs:
 *   report — the text to write
 * Output:
 *   the file's path, or nil if it could not be written.
 */
static NSString *
log_write(NSString *report)
{
    NSString *dir = log_dir();
    NSString *path;

    if (dir == nil) {
        return nil;
    }
    path = [dir stringByAppendingPathComponent:@"claude-review.log"];
    if (![report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        return nil;
    }
    return path;
}

/*
 * credential_probe — repeat the keychain read Claude Code performs.
 *
 * Claude Code does not read the keychain itself: it runs
 * "security find-generic-password" and treats any failure as having no
 * sign-in at all, which it then reports as "Not logged in". Running the same
 * command from here says whether that read is what failed. Only the length of
 * what came back is recorded — never the credential.
 *
 * Output:
 *   a one-line description of the result.
 */
static NSString *
credential_probe(void)
{
    int status = -1;
    NSString *problems = nil;
    NSString *secret = shared_subprocess_run(@"/usr/bin/security",
                                   @[ @"find-generic-password", @"-a", @"claude-code-user",
                                      @"-w", @"-s", @"Claude Code-credentials" ],
                                   nil, 60.0, nil, &problems, NULL, &status);

    return [NSString stringWithFormat:@"exit %d, %lu bytes returned%@", status,
                                      (unsigned long)secret.length,
                                      problems.length > 0
                                          ? [NSString stringWithFormat:@", stderr: %@", problems] : @""];
}

/*
 * signed_in — ask Claude Code whether it is signed in on this Mac.
 *
 * "claude auth status" reports the stored sign-in without making an API
 * request, so it costs nothing and distinguishes the two quite different
 * failures that both surface as "Not logged in": no usable credential here,
 * or a credential the server refused.
 *
 * Inputs:
 *   claude — path to the Claude Code executable
 *   report — appended with the raw answer, for the diagnostic log; may be nil
 * Output:
 *   YES if it reports a sign-in, NO otherwise.
 */
static BOOL
signed_in(NSString *claude, NSMutableString *report)
{
    int status = -1;
    NSString *answer = shared_subprocess_run(claude, @[ @"auth", @"status" ], nil, 120.0, nil, NULL, NULL, &status);
    NSDictionary *parsed = nil;

    [report appendFormat:@"\n\n--- claude auth status (exit %d) ---\n%@", status, answer ?: @"(nothing)"];
    if (status != 0 || answer == nil) {
        return NO;
    }
    parsed = parse_json(answer);
    return [parsed isKindOfClass:NSDictionary.class] && [parsed[@"loggedIn"] boolValue];
}

/*
 * signin_hint — when Claude Code says it is not signed in, work out why
 * and say what to do about it.
 *
 * Claude Code prints "Not logged in" for two unrelated things. One is having
 * no credential to use. The other is having one the server then refused,
 * which is what happens when the short-lived access token has expired and
 * renewing it did not work — renewing writes to the login keychain, which a
 * program started by another application may not be allowed to do, while the
 * same program started from a terminal is. "claude auth status" tells the two
 * apart: it reads the stored sign-in without making a request, so it still
 * succeeds in the second case.
 *
 * Inputs:
 *   claude — path to the Claude Code executable
 *   trace  — what the attempts printed, searched for Claude Code's own wording
 *   report — appended with what this checked, for the diagnostic log
 * Output:
 *   the advice, with a blank line before it, or "" when this is some other
 *   failure.
 */
static NSString *
signin_hint(NSString *claude, NSString *trace, NSMutableString *report)
{
    if ([trace rangeOfString:@"Not logged in" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [trace rangeOfString:@"/login"].location == NSNotFound) {
        return @"";
    }
    [report appendFormat:@"\nkeychain read: %@\n", credential_probe()];
    if (!signed_in(claude, report)) {
        return @"\n\nClaude Code has no sign-in it can use on this Mac. Run \"claude\" in Terminal and "
                "sign in, then try again.";
    }
    return @"\n\nClaude Code is signed in here — \"claude auth status\" reports your account — "
            "so the sign-in is not missing: the server refused the credential this run used. That "
            "usually means the short-lived access token had expired and could not be renewed, because "
            "renewing it writes to your keychain and macOS does not allow that from a program another "
            "application started. Run \"claude\" once in Terminal, which renews it, and then try "
            "again.";
}

/*
 * pause_unless_stopped — wait, but give up early if told to stop.
 *
 * Inputs:
 *   seconds     — how long to wait
 *   should_stop — polled while waiting; may be nil
 * Output:
 *   YES if the wait completed, NO if told to stop during it.
 */
static BOOL
pause_unless_stopped(NSTimeInterval seconds, BOOL (^should_stop)(void))
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];

    while ([until timeIntervalSinceNow] > 0) {
        if (should_stop != nil && should_stop()) {
            return NO;
        }
        [NSThread sleepForTimeInterval:0.25];
    }
    return should_stop == nil || !should_stop();
}

/*
 * ask — put a question to Claude Code.
 *
 * Inputs:
 *   role, prompt, should_stop, error — as for shared_claude_ask
 *   model   — which Claude; nil for the user's own choice
 *   timeout — seconds to wait for an answer
 *   read    — given what it printed, which may be nil, and its exit status;
 *             gives the answer in it, or nil if there is none
 *
 * Output:
 *   the answer, or nil on failure.
 */
static id
ask(NSString *role, NSString *prompt, NSString *model, NSTimeInterval timeout, BOOL (^should_stop)(void),
    id (^read)(NSString *printed, int status), NSString **error)
{
    NSString *claude = shared_claude_path();
    NSString *answer, *problems = nil;
    BOOL timed_out = NO;
    id parsed = nil;

    if (claude == nil) {
        *error = [NSString stringWithFormat:@"Claude Code is not installed, or %@ could not find it. Install it from "
                                             "claude.com/claude-code, then try again.", shared_ui_app_name()];
        return nil;
    }
    /*
     * Two ways of starting it. Directly is the normal one; through a login
     * shell is the fallback, because a shell sets up the session the way the
     * user's own terminal does, and Claude Code has been seen to report "Not
     * logged in" when started any other way.
     */
    NSString *shell = NSProcessInfo.processInfo.environment[@"SHELL"] ?: @"/bin/zsh";
    /*
     * No tools, and a replacement system prompt: this is a programmatic call
     * into the user's own Claude Code, and the question may quote names from
     * anywhere. --safe-mode leaves out their CLAUDE.md, hooks, plugins and
     * MCP servers, set up for their work and not for this. --bare would too,
     * but it stops Claude Code reading the keychain, which is where the
     * sign-in lives.
     */
    NSArray<NSString *> *direct = [@[ @"-p", @"--safe-mode", @"--tools", @"", @"--no-session-persistence",
                                      @"--system-prompt", role ]
        arrayByAddingObjectsFromArray:model != nil ? @[ @"--model", model ] : @[]];
    /*
     * The fallback attempt also records Claude Code's own debug output, which
     * is where the reason behind a refused credential shows up. It goes to a
     * file rather than standard error, so it cannot disturb the answer being
     * parsed, and Claude Code redacts tokens from it, so it holds no secret.
     */
    NSString *api_log = [log_dir() stringByAppendingPathComponent:@"claude-debug.log"];
    NSMutableArray<NSString *> *fallback = [direct mutableCopy];

    if (api_log != nil) {
        [fallback addObjectsFromArray:@[ @"--debug", @"--debug-file", api_log ]];
    }
    NSArray<NSArray *> *attempts = @[
        @[ claude, direct ],
        @[ shell, @[ @"-lc", [NSString stringWithFormat:@"exec %@ %@",
                                                        shared_subprocess_quote(claude),
                                                        shared_subprocess_arguments(fallback)] ] ],
    ];
    NSMutableString *trace = [NSMutableString string];
    NSMutableString *report = [NSMutableString stringWithFormat:
        @"%@ \u2014 a question to Claude Code failed\n%@\n\nclaude: %@\nHOME: %@\n"
         "user: %@\nenvironment variables: %lu\n",
        shared_ui_app_name(), NSDate.date, claude, NSHomeDirectory(), NSUserName(),
        (unsigned long)NSProcessInfo.processInfo.environment.count];

    /*
     * Names only, never values: the environment of a program started from a
     * terminal holds the user's secrets, and this file is meant to be shown
     * to someone else.
     */
    [report appendFormat:@"PATH: %@\nenvironment: %@\n",
                         NSProcessInfo.processInfo.environment[@"PATH"] ?: @"(unset)",
                         [[NSProcessInfo.processInfo.environment.allKeys
                              sortedArrayUsingSelector:@selector(compare:)]
                             componentsJoinedByString:@" "]];

    /*
     * Claude Code intermittently reports no sign-in at all -- authMethod
     * "none" -- for a second or two at a time, with its keychain entry
     * present and readable throughout; measured on the machine this was
     * built on, from a plain terminal as well as from here, and not traceable
     * to how it is started. It costs nothing to sit out: that failure happens
     * before any request is made, so a retry spends no tokens. Only that one
     * failure is retried. A malformed answer would cost a full request to ask
     * again, and is not transient, so it is reported instead.
     */
    for (int round = 0; round < rounds_max && parsed == nil; round++) {
        if (round > 0) {
            [report appendFormat:@"\n--- no sign-in seen; waiting %gs and trying again "
                                  "(round %d of %d) ---\n", round_pause, round + 1, rounds_max];
            if (!pause_unless_stopped(round_pause, should_stop)) {
                *error = @"Stopped.";
                return nil;
            }
        }
        for (NSArray *attempt in attempts) {
            int status = -1;

            answer = shared_subprocess_run(attempt[0], attempt[1], prompt, timeout,
                                 should_stop, &problems, &timed_out, &status);
            [report appendFormat:@"\n--- ran: %@ %@\nexit %d%@\n--- stdout ---\n%@\n"
                                  "--- stderr ---\n%@\n",
                                 attempt[0], [attempt[1] componentsJoinedByString:@" "], status,
                                 timed_out ? @" (timed out)" : @"", answer ?: @"(nothing)",
                                 problems ?: @"(nothing)"];
            if (should_stop != nil && should_stop()) {
                *error = @"Stopped.";
                return nil;
            }
            if (timed_out) {
                NSString *log = log_write(report);

                *error = [NSString stringWithFormat:@"Claude Code had not answered after %g min, "
                                                     "so %@ stopped waiting.%@%@",
                                                    timeout / 60.0, shared_ui_app_name(), quoted(problems),
                                                    log != nil ? [NSString stringWithFormat:
                                                        @"\n\nWhat it printed was written to %@", log]
                                                               : @""];
                return nil;
            }
            parsed = read(answer, status);
            if (parsed != nil) {
                break;
            }
            [trace setString:[NSString stringWithFormat:@"\n\nRan: %@%@%@", attempt[0],
                                                        quoted(answer), quoted(problems)]];
        }
        /* Anything but the transient no-sign-in failure is final. */
        if (parsed == nil &&
            [trace rangeOfString:@"Not logged in" options:NSCaseInsensitiveSearch].location == NSNotFound) {
            break;
        }
    }
    if (parsed == nil) {
        NSString *hint = signin_hint(claude, trace, report);
        NSString *log = log_write(report);

        *error = [NSString stringWithFormat:@"Claude Code did not give the answer %@ asked for.%@%@%@", shared_ui_app_name(), hint, trace,
                                            log != nil ? [NSString stringWithFormat:
                                                @"\n\nThe full exchange was written to %@", log]
                                                       : @""];
        return nil;
    }
    return parsed;
}

/*
 * shared_claude_ask — see shared_claude.h.
 */
NSArray *
shared_claude_ask(NSString *role, NSString *prompt, BOOL (^should_stop)(void), NSString **error)
{
    return ask(role, prompt, nil, answer_timeout, should_stop, ^id(NSString *printed, int status) {
        return shared_claude_json_array(printed);
    }, error);
}

/*
 * shared_claude_text — see shared_claude.h.
 */
NSString *
shared_claude_text(NSString *role, NSString *prompt, NSString *model, NSTimeInterval timeout, NSString **error)
{
    return ask(role, prompt, model, timeout, nil, ^id(NSString *printed, int status) {
        NSString *text =
            [printed stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

        /* It prints what went wrong too, but then does not exit with 0. */
        return status == 0 && text.length > 0 ? text : nil;
    }, error);
}
