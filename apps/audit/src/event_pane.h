/*
 * event_pane.h — the list of what has happened.
 */
#import "audit_event.h"
#import "shared_list_pane.h"

/* Its rows are audit_events. */
@interface event_pane : shared_list_pane
- (instancetype)init;
@end
