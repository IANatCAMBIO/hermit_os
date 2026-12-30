/*
 * changes.m — what differs from the System Baseline.
 */
#import "changes.h"

#import "audit_event.h"

/*
 * changes_value — see changes.h.
 */
NSString *
changes_value(NSString *value)
{
    NSString *plain = audit_plain_text(value);

    return [plain stringByReplacingOccurrencesOfString:@"^[0-9a-f]{64}, " withString:@""
                                               options:NSRegularExpressionSearch range:NSMakeRange(0, plain.length)];
}

/*
 * difference — how a change differs from the baseline, in words.
 *
 * Inputs:
 *   entry — the change
 *
 * Output: the text.
 */
static NSString *
difference(finding *entry)
{
    NSString *was, *is;

    if (entry.approved == nil) {
        return @"It is new: it was not there when you established the baseline.";
    }
    was = changes_value(entry.approved);
    if (entry.current == nil) {
        return [NSString stringWithFormat:@"It is gone. In the baseline: %@", was];
    }
    is = changes_value(entry.current);
    return [was isEqualToString:is]
        ? @"What is in it changed. Its permissions and owner are as in the baseline."
        : [NSString stringWithFormat:@"In the baseline: %@\nNow: %@", was, is];
}

/*
 * describe_file — say why a file's change could be a problem, and what to do.
 *
 * Inputs:
 *   made  — the issue, with its title's subject in title
 *   entry — the change
 *   path  — the file
 */
static void
describe_file(issue *made, finding *entry, NSString *path)
{
    made.why = @"Audit watches this place because a program that gets in here can start by itself, gain rights, or weaken "
                "the Mac’s protection. Most changes come from an app, an update or yourself. One that nobody can explain "
                "may be how something unwanted stays.";
    if (entry.current == nil) {
        made.severity = issue_low;
        made.title = [NSString stringWithFormat:@"“%@” is gone since the baseline", made.title];
        made.fix = @"If you removed it, or the app it belongs to, re-establish the baseline. If it belonged to software you "
                    "still use, install that again.";
    } else if (entry.approved == nil) {
        made.severity = issue_medium;
        made.title = [NSString stringWithFormat:@"“%@” is new since the baseline", made.title];
        made.fix = @"Find out what put it there: what did you install or update lately? Activity may name the program. If you "
                    "know it, re-establish the baseline. If you do not, set it aside and see what misses it.";
        if (![entry.current hasPrefix:@"folder"]) {
            made.cure = remedy_set_aside(path, @"The file no longer has any effect; what needed it may stop working.");
        }
    } else {
        made.severity = issue_medium;
        made.title = [NSString stringWithFormat:@"“%@” changed since the baseline", made.title];
        made.fix = @"Open the file and look for what you do not know; Activity may name the program that wrote it. If the "
                    "change is right, re-establish the baseline. If not, take it out, or restore the file from a backup: the "
                    "baseline knows that a file changed, but keeps no copy of it.";
    }
}

/*
 * change_issue — an issue about a change.
 *
 * Inputs:
 *   entry — the change
 *
 * Output: the issue.
 */
static issue *
change_issue(finding *entry)
{
    NSString *name = audit_plain_text(entry.name);
    issue *made = [[issue alloc] init];

    made.row_id = [entry.row_id stringByAppendingString:@"\tchange"];
    made.title = name.lastPathComponent;
    made.found = [NSString stringWithFormat:@"%@\n%@", name, difference(entry)];
    made.basis = entry.current ?: @"gone";
    made.path = name.isAbsolutePath && entry.current != nil ? name : nil;
    if ([entry.kind isEqualToString:@"program"]) {
        made.severity = issue_high;
        made.title = [NSString stringWithFormat:@"“%@” no longer runs", name];
        made.why = @"This is a system extension, such as a firewall’s or a security product’s. While it does not run it "
                    "protects nothing, and stopping it is one of the first things malware does.";
        made.fix = @"Open the app it belongs to, and allow the extension if macOS asks. If you uninstalled it, re-establish "
                    "the baseline. If you did not, and your employer manages this Mac, tell them.";
    } else if ([entry.kind isEqualToString:@"setting"]) {
        made.severity = issue_medium;
        made.title = [NSString stringWithFormat:@"“%@” changed since the baseline", name];
        made.why = @"This setting is part of how macOS protects itself. The checks find nothing wrong with its value now, but "
                    "something changed it.";
        made.fix = @"If you changed it, or an update of macOS did, re-establish the baseline. If not, set it back and find "
                    "out what did.";
    } else if ([entry.kind isEqualToString:@"app"]) {
        made.severity = issue_medium;
        made.title = [NSString stringWithFormat:@"“%@” has another signer than in the baseline", made.title];
        made.why = @"An update by the same developer keeps the signer. Another one can mean that a different program took the "
                    "app’s place, with the permissions you gave the app.";
        made.fix = @"If you built or replaced the app yourself, re-establish the baseline. An app without a certificate "
                    "counts as changed with each update. Otherwise move it to the Trash, and get it again from its maker.";
        made.cure = remedy_discard(name, @"The app goes to the Trash; your documents and settings stay.");
    } else {
        describe_file(made, entry, name);
    }
    return made;
}

/*
 * changes_issues — see changes.h.
 */
NSArray<issue *> *
changes_issues(NSArray<finding *> *findings, NSArray<issue *> *others)
{
    NSMutableArray<issue *> *made = [NSMutableArray array];

    for (issue *one in others) {
        one.since_baseline = nil;
    }
    for (finding *entry in findings) {
        BOOL covered = NO;

        if (!entry.changed) {
            continue;
        }
        for (issue *one in others) {
            if ([one is_about:entry]) {
                one.since_baseline = difference(entry);
                covered = YES;
            }
        }
        if (!covered) {
            [made addObject:change_issue(entry)];
        }
    }
    return made;
}
