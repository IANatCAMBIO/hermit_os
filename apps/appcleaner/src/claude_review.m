/*
 * claude_review.m — a second opinion on an orphan scan from Claude Code, the
 * user's own `claude` command.
 */
#import "claude_review.h"

#import "shared_claude.h"

static const NSUInteger max_paths = 5;      /* paths per group in the prompt */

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
    NSString *role = @"You are a classifier inside a macOS cleanup utility. Answer only with the JSON "
                      "array the user's message asks for.";
    NSArray *parsed = shared_claude_ask(role, review_prompt(plans, range), ^BOOL{ return progress.cancelled; }, error);
    NSMutableDictionary<NSNumber *, NSDictionary *> *verdicts = [NSMutableDictionary dictionary];

    if (parsed == nil) {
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
        *error = @"Claude Code had nothing to say about these files.";
        return nil;
    }
    return verdicts;
}
