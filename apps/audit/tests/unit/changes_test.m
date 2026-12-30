/*
 * changes_test.m — what differs from the System Baseline, as findings of an
 * audit.
 */
#import "changes.h"

#include "fakes.h"

/*
 * main — run the test.
 */
int
main(void)
{
    @autoreleasepool {
        NSArray<finding *> *findings = baseline_findings(calm_records, upset_records);
        issue *known = [[issue alloc] init];
        NSArray<issue *> *made = changes_issues(findings, @[]);
        NSUInteger cures = 0;

        check(made.count == upset_changes, "changes: each is an issue");
        for (issue *entry in made) {
            check(entry.why.length > 0 && entry.fix.length > 0, [@"explained: " stringByAppendingString:entry.title]);
            check(![entry.found containsString:@"33333333"], "no hashes");
            cures += entry.cure != nil;
        }
        check(cures == 2, "a button for the new startup item and the app, not for what cannot be put back");

        known.row_id = @"file\t/private/etc/sudoers\tone of several";
        made = changes_issues(findings, @[ known ]);
        check(made.count == upset_changes - 1 && known.since_baseline.length > 0, "changes: not twice, but said");
        made = changes_issues(baseline_findings(calm_records, calm_records), @[ known ]);
        check(made.count == 0 && known.since_baseline == nil, "no changes: nothing to say");
    }
    return check_result();
}
