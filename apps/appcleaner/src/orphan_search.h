/*
 * orphan_search.h — Scan for Orphan Files: search the disk for support files
 * that no installed app owns, and have Claude Code look over what is found.
 */
#import <Cocoa/Cocoa.h>

#import "delete_plan.h"

/* What a search came to. */
@interface orphan_result : NSObject
@property (nonatomic, copy) NSArray<delete_plan *> *plans;  /* what to review; empty = nothing found; nil = cancelled or failed */
@property (nonatomic, assign) NSUInteger dropped;           /* groups Claude ruled out */
@property (nonatomic, copy) NSString *problem;              /* what went wrong, as a headline; nil = nothing */
@property (nonatomic, copy) NSString *problem_detail;
@end

/*
 * orphan_search_run — search, in the background, with a progress panel.
 *
 * Inputs:
 *   parent      — window to centre the panel over
 *   sensitivity — SCAN_SENSITIVITY_*
 *   ask_claude  — YES to have Claude Code review the findings
 *   done        — called on the main thread, once, with the result
 */
void orphan_search_run(NSWindow *parent, int sensitivity, BOOL ask_claude, void (^done)(orphan_result *result));
