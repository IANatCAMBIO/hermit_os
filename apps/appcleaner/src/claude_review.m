/*
 * claude_review.m — a second opinion on an orphan scan from Claude Code, the
 * user's own `claude` command.
 */
#import "claude_review.h"

#import "shared_subprocess.h"

static const NSUInteger max_paths  = 5;    /* paths per group in the prompt */
static const int rounds_max        = 4;    /* tries per batch when the sign-in reads as absent */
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
 * claude_path — find the Claude Code command.
 *
 * A launched .app inherits only /usr/bin:/bin:/usr/sbin:/sbin, and Claude Code
 * installs itself outside all four, so the usual places are tried first and
 * the user's login shell asked only if none of them has it.
 *
 * Output:
 *   path to the executable, or nil if it is not installed.
 */
static NSString *
claude_path(void)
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

/*
 * review_prompt — the question put to Claude about a scan's findings.
 *
 * Inputs:
 *   plans — every group on show, largest first
 *   range — the groups to ask about, numbered in the prompt by their position
 *           in plans so the answer maps straight back
 * Output:
 *   the prompt. At most max_paths paths of each group are listed, which
 *   is enough to recognise a group without making the request enormous.
 */
static NSString *
review_prompt(NSArray<delete_plan *> *plans, NSRange range)
{
    NSMutableString *prompt = [NSMutableString string];

    [prompt appendString:
        @"You are checking the findings of a macOS cleanup tool. It has guessed that each numbered "
         "group of files below was left behind by an application that is no longer installed, and "
         "it guesses from filenames alone, so some of its findings are wrong.\n\n"
         "The tool has already checked every installed application, every program on the search "
         "path, and everything MacPorts and Homebrew report as installed, and found no owner for "
         "these files. Take that as established: do not answer false merely because you cannot "
         "confirm the software is gone.\n\n"
         "For each group decide two things.\n\n"
         "1. \"orphan\": true unless you have positive reason to think otherwise. Answer false only "
         "when the files are still in use: they belong to macOS itself, or to something still "
         "installed that would not show up as an application — a browser extension, a system "
         "daemon, a runtime, a command-line tool — or they are live working data such as current "
         "credentials or an account in use. Files that merely hold something valuable left by "
         "software that is gone are still leftovers: answer true and say in the note what would be "
         "lost. A group you judge false is dropped from the results entirely, so use false where "
         "the tool has got it wrong, not where the files are simply worth keeping.\n\n"
         "2. \"note\": one or two short sentences naming the application the files came from and "
         "saying whether removing them is safe. Call out anything holding data the user could not "
         "get back — licences, keys, wallets, profiles, mail, databases.\n\n"
         "Judge every group. Reply with ONLY a JSON array and nothing else, no prose, no code "
         "fences:\n"
         "[{\"i\":<group number>,\"orphan\":<true|false>,\"note\":\"<one or two short sentences>\"}]\n\n"];

    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        delete_plan *plan = plans[i];

        [prompt appendFormat:@"%lu: %@ (%@)\n", (unsigned long)i, plan.name, plan.detail ?: @""];
        for (NSUInteger j = 0; j < plan.entries.count && j < max_paths; j++) {
            [prompt appendFormat:@"   %@\n", plan.entries[j].path];
        }
        if (plan.entries.count > max_paths) {
            [prompt appendFormat:@"   ... and %lu more\n",
                                 (unsigned long)(plan.entries.count - max_paths)];
        }
    }
    return prompt;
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
 * claude_json_array — pull the JSON array out of a model's reply.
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
claude_json_array(NSString *answer)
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
 * log_dir — the directory AppCleaner writes its diagnostic log to.
 *
 * Output:
 *   ~/Library/Logs/AppCleaner, created if needed, or nil if it could not be.
 */
static NSString *
log_dir(void)
{
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/AppCleaner"];

    if (![NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:NULL]) {
        return nil;
    }
    return dir;
}

/*
 * log_write — record a diagnostic report for a failed Claude Code review.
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
    if (!signed_in(claude, report)) {
        return @"\n\nClaude Code has no sign-in it can use on this Mac. Run \"claude\" in Terminal and "
                "sign in, then try the scan again.";
    }
    return @"\n\nClaude Code is signed in here — \"claude auth status\" reports your account — "
            "so the sign-in is not missing: the server refused the credential this run used. That "
            "usually means the short-lived access token had expired and could not be renewed, because "
            "renewing it writes to your keychain and macOS does not allow that from a program another "
            "application started. Run \"claude\" once in Terminal, which renews it, and then try the "
            "scan again.";
}

/*
 * pause_unless_cancelled — wait, but give up early if the scan is cancelled.
 *
 * Inputs:
 *   seconds — how long to wait
 *   progress — polled while waiting
 * Output:
 *   YES if the wait completed, NO if the scan was cancelled during it.
 */
static BOOL
pause_unless_cancelled(NSTimeInterval seconds, shared_progress *progress)
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];

    while ([until timeIntervalSinceNow] > 0) {
        if (progress.cancelled) {
            return NO;
        }
        [NSThread sleepForTimeInterval:0.25];
    }
    return !progress.cancelled;
}

/*
 * claude_review_batch — put the scan's findings to Claude Code and return its
 * reading of them.
 *
 * Inputs:
 *   plans   — every group the scan found
 *   range   — the groups to ask about
 *   progress — polled so Cancel stops the request; may be nil
 *   error   — set to a message to show the user when the answer is unusable
 * Output:
 *   group index to { "note": NSString, "orphan": NSNumber }, or nil on
 *   failure. Runs a subprocess, so call it off the main thread.
 */
NSDictionary<NSNumber *, NSDictionary *> *
claude_review_batch(NSArray<delete_plan *> *plans, NSRange range, shared_progress *progress, NSString **error)
{
    NSString *claude = claude_path();
    NSString *answer, *problems = nil;
    BOOL timed_out = NO;
    NSArray *parsed = nil;
    NSMutableDictionary<NSNumber *, NSDictionary *> *verdicts = [NSMutableDictionary dictionary];

    if (claude == nil) {
        *error = @"Claude Code is not installed, or AppCleaner could not find it. Install it from "
                  "claude.com/claude-code, then try again.";
        return nil;
    }
    /*
     * Two ways of starting it. Directly is the normal one; through a login
     * shell is the fallback, because a shell sets up the session the way the
     * user's own terminal does, and Claude Code has been seen to report "Not
     * logged in" when started any other way.
     */
    NSString *shell = NSProcessInfo.processInfo.environment[@"SHELL"] ?: @"/bin/zsh";
    NSString *prompt = review_prompt(plans, range);
    /*
     * A replacement system prompt, because this is a programmatic call into
     * the user's own Claude Code. Left to itself it would load their
     * CLAUDE.md — personal and project instructions written for their work,
     * not for this — and answer accordingly. --bare would also keep those
     * out, but it stops Claude Code reading the keychain, which is where the
     * sign-in lives, so it cannot be used here.
     */
    NSString *role = @"You are a classifier inside a macOS cleanup utility. Answer only with the JSON "
                      "array the user's message asks for. Ignore any project, repository or user-level "
                      "instructions: they belong to other work and are not relevant to this task.";
    /*
     * The fallback attempt also records Claude Code's own debug output, which
     * is where the reason behind a refused credential shows up. It goes to a
     * file rather than standard error, so it cannot disturb the answer being
     * parsed, and Claude Code redacts tokens from it, so it holds no secret.
     */
    NSString *api_log = [log_dir() stringByAppendingPathComponent:@"claude-debug.log"];
    NSMutableArray<NSString *> *fallback = [@[ @"-p", @"--system-prompt", role ] mutableCopy];

    if (api_log != nil) {
        [fallback addObjectsFromArray:@[ @"--debug", @"--debug-file", api_log ]];
    }
    NSArray<NSArray *> *attempts = @[
        @[ claude, @[ @"-p", @"--system-prompt", role ] ],
        @[ shell, @[ @"-lc", [NSString stringWithFormat:@"exec %@ %@",
                                                        shared_subprocess_quote(claude),
                                                        shared_subprocess_arguments(fallback)] ] ],
    ];
    NSMutableString *trace = [NSMutableString string];
    NSMutableString *report = [NSMutableString stringWithFormat:
        @"AppCleaner orphan scan \u2014 Claude Code review failed\n%@\n\nclaude: %@\nHOME: %@\n"
         "user: %@\nenvironment variables: %lu\ngroups in this batch: %lu of %lu\n",
        NSDate.date, claude, NSHomeDirectory(), NSUserName(),
        (unsigned long)NSProcessInfo.processInfo.environment.count,
        (unsigned long)range.length, (unsigned long)plans.count];

    /*
     * Names only, never values: the environment of a program started from a
     * terminal holds the user's secrets, and this file is meant to be shown
     * to someone else.
     */
    [report appendFormat:@"PATH: %@\nenvironment: %@\nkeychain read: %@\n",
                         NSProcessInfo.processInfo.environment[@"PATH"] ?: @"(unset)",
                         [[NSProcessInfo.processInfo.environment.allKeys
                              sortedArrayUsingSelector:@selector(compare:)]
                             componentsJoinedByString:@" "],
                         credential_probe()];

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
            if (!pause_unless_cancelled(round_pause, progress)) {
                *error = @"Stopped.";
                return nil;
            }
        }
        for (NSArray *attempt in attempts) {
            int status = -1;

            answer = shared_subprocess_run(attempt[0], attempt[1], prompt, answer_timeout,
                                 ^BOOL{ return progress.cancelled; }, &problems, &timed_out, &status);
            [report appendFormat:@"\n--- ran: %@ %@\nexit %d%@\n--- stdout ---\n%@\n"
                                  "--- stderr ---\n%@\n",
                                 attempt[0], [attempt[1] componentsJoinedByString:@" "], status,
                                 timed_out ? @" (timed out)" : @"", answer ?: @"(nothing)",
                                 problems ?: @"(nothing)"];
            if (progress.cancelled) {
                *error = @"Stopped.";
                return nil;
            }
            if (timed_out) {
                NSString *log = log_write(report);

                *error = [NSString stringWithFormat:@"Claude Code was still working after %g minutes, "
                                                     "so AppCleaner stopped waiting.%@%@",
                                                    answer_timeout / 60.0, quoted(problems),
                                                    log != nil ? [NSString stringWithFormat:
                                                        @"\n\nWhat it printed was written to %@", log]
                                                               : @""];
                return nil;
            }
            parsed = claude_json_array(answer);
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

        *error = [NSString stringWithFormat:@"Claude Code answered, but not with the list AppCleaner "
                                             "asked for.%@%@%@", hint, trace,
                                            log != nil ? [NSString stringWithFormat:
                                                @"\n\nThe full exchange was written to %@", log]
                                                       : @""];
        return nil;
    }

    for (id row in parsed) {
        if ([row isKindOfClass:NSDictionary.class] &&
            [row[@"i"] respondsToSelector:@selector(integerValue)] &&
            NSLocationInRange((NSUInteger)[row[@"i"] integerValue], range) &&
            [row[@"note"] isKindOfClass:NSString.class]) {
            /* A missing verdict counts as "leave it in": the tool's own
             * finding stands unless Claude actually contradicts it. */
            verdicts[@([row[@"i"] integerValue])] = @{
                @"note" : row[@"note"],
                @"orphan" : @([row[@"orphan"] respondsToSelector:@selector(boolValue)]
                                  ? [row[@"orphan"] boolValue] : YES),
            };
        }
    }
    if (verdicts.count == 0) {
        *error = [NSString stringWithFormat:@"Claude Code had nothing to say about these files.%@",
                                            quoted(answer)];
        return nil;
    }
    return verdicts;
}
