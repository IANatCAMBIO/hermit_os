/*
 * task_book.h — the open tasks of the Tasks app, from the shared Hermit OS
 * database, and the one being worked on, on which finished pomodoros are
 * logged.  Without a database, or with the option off (app_prefs_tasks), there
 * are none and nothing is logged; the timer does without.
 * Main thread only; the database is read and written on another.
 */
#import <Foundation/Foundation.h>

/* A task as the menu has it.  Does not change once made. */
@interface open_task : NSObject
@property (nonatomic, readonly) int64_t ident;
@property (nonatomic, readonly, copy) NSString *title;      /* "Parent ▸ Subtask" for a subtask */
@property (nonatomic, readonly) BOOL in_progress;
@end

@interface task_book : NSObject

/* In progress first, then by due date; nil if there is no database or the
 * option is off. */
@property (nonatomic, readonly, copy) NSArray<open_task *> *tasks;

/* The task worked on, by its ident; 0 for none.  Remembered in the user
 * defaults, until the task is no longer open. */
@property (nonatomic, assign) int64_t chosen;

/* tasks or chosen changed, but not by setting it. */
@property (nonatomic, copy) void (^on_change)(void);

/* A pomodoro could not be logged: a headline and the detail. */
@property (nonatomic, copy) void (^on_problem)(NSString *title, NSString *detail);

/*
 * refresh — read the tasks again; on_change follows if they differ.
 */
- (void)refresh;

/*
 * log_seconds: — log a pomodoro that ended now on the chosen task, if any,
 * unless the option is off.
 *
 * Inputs:
 *   seconds — the work in it
 */
- (void)log_seconds:(int64_t)seconds;

/*
 * finish — wait until all that was logged is written.
 */
- (void)finish;

@end
