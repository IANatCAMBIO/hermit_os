/*
 * changes.h — what differs from the System Baseline, as findings of a
 * security audit.
 */
#import "issue.h"

/*
 * changes_issues — an issue for each change that no other issue is about; the
 * others are told how what they are about differs (issue.since_baseline).
 * Reads nothing but its arguments.
 *
 * Inputs:
 *   findings — what the monitor sees
 *   others   — the issues there are
 *
 * Output: the further issues.
 */
NSArray<issue *> *changes_issues(NSArray<finding *> *findings, NSArray<issue *> *others);

/*
 * changes_value — a record's value for the user to read: without the hash,
 * which says nothing to anyone.
 *
 * Inputs:
 *   value — the value (snapshot.h)
 *
 * Output: the text.
 */
NSString *changes_value(NSString *value);
