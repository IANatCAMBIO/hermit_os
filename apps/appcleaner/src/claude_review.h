/*
 * claude_review.h — a second opinion on an orphan scan from Claude Code, the
 * user's own `claude` command. It is sent paths, never what is in a file.
 */
#import <Foundation/Foundation.h>

#import "delete_plan.h"
#import "shared_progress.h"

/*
 * claude_review_batch — put some of a scan's findings to Claude Code.
 *
 * Inputs:
 *   plans    — every group the scan found
 *   range    — the groups to ask about
 *   progress — polled, so that Cancel stops the request
 *   error    — set to a message to show the user when there is no usable answer
 * Output:
 *   group index to { "note": NSString, "orphan": NSNumber }, or nil on
 *   failure. Runs a program: call it off the main thread.
 */
NSDictionary<NSNumber *, NSDictionary *> *claude_review_batch(NSArray<delete_plan *> *plans, NSRange range,
                                                              shared_progress *progress, NSString **error);
