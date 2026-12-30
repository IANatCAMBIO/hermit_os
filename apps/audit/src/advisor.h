/*
 * advisor.h — Claude Code's opinion of the findings, for a user who has to
 * judge a long list.  It is asked only when the user wants it, and what it
 * says is shown and never acted on.
 *
 * What Audit is sure of itself (evidence.h) is not asked.  Sent are the
 * findings' names, permissions, signers and evidence; not hashes, not what is
 * in the files, and not the user's name.  A security audit's issues do quote
 * files (explain:).
 */
#import "baseline.h"

@class issue;

/* What to make of a finding, the worst highest. */
typedef NS_ENUM(NSInteger, advice_level) {
    advice_none,                /* nobody has looked                       */
    advice_fine,
    advice_check,               /* only the user can say whether it is right */
    advice_problem,
};

@interface advisor : NSObject

/* Of the findings last filled in: how many have advice, and how many of those
 * are to be checked or a problem. */
@property (nonatomic, readonly) NSUInteger judged;
@property (nonatomic, readonly) NSUInteger flagged;

/*
 * ask:stop:progress:done: — ask about findings.  An answer that thinks less
 * badly of the very same finding than an earlier one does not replace it.
 *
 * Inputs:
 *   findings — the findings
 *   stop     — polled on other threads; YES gives up
 *   progress — called on the main thread with how many are judged so far
 *   done     — called on the main thread, with why some were not judged, or nil
 */
- (void)ask:(NSArray<finding *> *)findings stop:(BOOL (^)(void))stop
   progress:(void (^)(NSUInteger judged))progress done:(void (^)(NSString *problem))done;

/*
 * explain:stop:progress:done: — ask what the issues of a security audit mean
 * on this Mac, one by one; for one without them, also why it could be a
 * problem and how to fix it.  Sent is what the issues say, with what looks
 * like a password hidden.
 *
 * Inputs:
 *   issues                 — the issues
 *   stop, progress, done   — ask:stop:progress:done:'s
 */
- (void)explain:(NSArray<issue *> *)issues stop:(BOOL (^)(void))stop
       progress:(void (^)(NSUInteger judged))progress done:(void (^)(NSString *problem))done;

/*
 * fill_issues: — give issues the advice there is for them as they are now.
 *
 * Inputs:
 *   issues — the issues
 */
- (void)fill_issues:(NSArray<issue *> *)issues;

/*
 * fill: — give findings the advice there is for them as they are now: a
 * finding whose value has changed since has none.
 *
 * Inputs:
 *   findings — the findings
 */
- (void)fill:(NSArray<finding *> *)findings;

@end

/*
 * advisor_line — a finding as Claude Code is told of it.
 *
 * Inputs:
 *   number   — its number in the question
 *   entry    — the finding
 *   evidence — evidence_for's
 *
 * Output: a line of JSON, without its end.
 */
NSString *advisor_line(NSUInteger number, finding *entry, NSString *evidence);

/*
 * advisor_issue_line — an issue as Claude Code is told of it.
 *
 * Inputs:
 *   number — its number in the question
 *   entry  — the issue
 *
 * Output: a line of JSON, without its end.
 */
NSString *advisor_issue_line(NSUInteger number, issue *entry);
