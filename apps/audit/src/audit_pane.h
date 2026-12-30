/*
 * audit_pane.h — the list of what a security audit found.
 */
#import "issue.h"
#import "shared_list_pane.h"

/* Its rows are issues. */
@interface audit_pane : shared_list_pane
- (instancetype)init;
@end
