/*
 * panes.h — the window's lists: what each shows of its records.
 */
#import "context_files.h"
#import "day_tokens.h"
#import "shared_list_pane.h"

/* The running instances (instance_record): state, name, what each is doing,
 * its tokens. */
@interface dashboard_pane : shared_list_pane
- (instancetype)init;

/*
 * summary — the instances in a line, for the status bar.
 *
 * Output: e.g. "3 instances, 2 busy, 75.8K tokens in context".
 */
- (NSString *)summary;
@end

/* Every session (session_record). */
@interface sessions_pane : shared_list_pane
- (instancetype)init;

/* The ids of the sessions an instance has open, marked in the list. */
@property (nonatomic, copy) NSSet<NSString *> *open_ids;

/*
 * summary — the sessions shown in a line, for the status bar.
 *
 * Output: e.g. "152 sessions, 3 d 5 h active".
 */
- (NSString *)summary;
@end

/* The tokens used each day (usage_day), under a graph of the last 7 or 28 days. */
@interface usage_pane : shared_list_pane
- (instancetype)init;

/* Called when the graph is to show another number of days: summary differs. */
@property (nonatomic, copy) void (^days_changed)(void);

/*
 * summary — the use in a line, for the status bar.
 *
 * Output: e.g. "8.2M tokens and 9 h 5 min active in the past 7 days, 31 days kept".
 */
- (NSString *)summary;
@end

/* The context files (context_file). */
@interface context_pane : shared_list_pane
- (instancetype)init;

/* The one kind shown, a context_kind; context_kind_count for all. */
@property (nonatomic) context_kind kind;

/* The paths of the files with changes not saved, marked in the list. */
@property (nonatomic, copy) NSSet<NSString *> *edited;
@end

/* The archives (backup_archive). */
@interface backups_pane : shared_list_pane
- (instancetype)init;
@end
