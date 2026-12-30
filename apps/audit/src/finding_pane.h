/*
 * finding_pane.h — the System Baseline, or what has changed since, as a list.
 */
#import "baseline.h"
#import "shared_list_pane.h"

/* Its rows are findings. */
@interface finding_pane : shared_list_pane

/* Whether there is a baseline; NO at first.  Until there is, the list of it
 * shows what it would be: the Mac as it is now. */
@property (nonatomic, assign) BOOL established;

/*
 * init_for_changes: — the pane.
 *
 * Inputs:
 *   changes — YES for the list of changes, NO for the baseline's
 *
 * Output: the pane.
 */
- (instancetype)init_for_changes:(BOOL)changes;

/*
 * sort_by_advice — put what deserves a look first.
 */
- (void)sort_by_advice;

@end
