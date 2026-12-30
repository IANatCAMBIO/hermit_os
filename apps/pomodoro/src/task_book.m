/*
 * task_book.m — see task_book.h.
 */
#import "task_book.h"

#import "app_prefs.h"

#include "shared_pomodoro.h"

#include <time.h>
#include <unistd.h>

/*
 * Every open task: not deleted, not done, and under none that is.  Those
 * without a due date (0) come last.
 */
static const char *const open_tasks_sql =
    "SELECT t.id, t.title, p.title, t.status = " SHARED_DB_STR(SHARED_DB_TASK_STATUS_IN_PROGRESS)
    " FROM tasks t LEFT JOIN tasks p ON p.id = t.parent_id"
    " WHERE t.deleted = 0 AND t.status <> " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE)
    " AND (p.id IS NULL OR (p.deleted = 0 AND p.status <> " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE) "))"
    " ORDER BY 4 DESC, t.due = 0, t.due, t.title COLLATE NOCASE, t.id";

@implementation open_task

/*
 * init_with_ident:title:in_progress: — a task.
 *
 * Inputs:
 *   ident       — its row
 *   title       — its name for the menu
 *   in_progress — whether it was begun
 *
 * Output:
 *   the record.
 */
- (instancetype)
init_with_ident:(int64_t)ident title:(NSString *)title in_progress:(BOOL)in_progress
{
    self = [super init];
    if (self != nil) {
        _ident = ident;
        _title = [title copy];
        _in_progress = in_progress;
    }
    return self;
}

/*
 * isEqual: — whether two are the same task and read the same.
 *
 * Inputs:
 *   other — the other
 *
 * Output:
 *   YES if so.
 */
- (BOOL)
isEqual:(id)other
{
    open_task *task = [other isKindOfClass:open_task.class] ? other : nil;

    return task != nil && task.ident == _ident && task.in_progress == _in_progress &&
           [task.title isEqualToString:_title];
}

/*
 * hash — to go with isEqual:.
 *
 * Output:
 *   the number.
 */
- (NSUInteger)
hash
{
    return (NSUInteger)_ident;
}

@end

/*
 * open_book — a connection to the shared database, if there is one.  Any
 * app but the Database Manager leaves making it to that.
 *
 * Inputs:
 *   why — set to what went wrong; left alone if there is no database
 *
 * Output:
 *   the connection (shared_db_close it), or NULL.
 */
static shared_db *
open_book(NSString **why)
{
    char *error = NULL, *path = shared_db_path(&error);
    shared_db *db = path != NULL && access(path, F_OK) == 0 ? shared_db_open_existing(path, &error) : NULL;

    if (error != NULL) {
        *why = @(error);
    }
    free(path);
    free(error);
    return db;
}

/*
 * column_title — a title in a row, as the menu shows it.
 *
 * Inputs:
 *   st     — the row
 *   column — which column
 *
 * Output:
 *   the title, "Untitled Task" for an empty one.
 */
static NSString *
column_title(sqlite3_stmt *st, int column)
{
    const char *text = (const char *)sqlite3_column_text(st, column);
    NSString *title = text != NULL ? [NSString stringWithUTF8String:text] : nil;

    return title.length > 0 ? title : @"Untitled Task";
}

/*
 * read_tasks — the open tasks.
 *
 * Inputs:
 *   why — set to what went wrong
 *
 * Output:
 *   the tasks, or nil if there is no database or it cannot be read.
 */
static NSArray<open_task *> *
read_tasks(NSString **why)
{
    NSMutableArray<open_task *> *tasks = [NSMutableArray array];
    shared_db *db = open_book(why);
    sqlite3_stmt *st;
    int failed = 0;

    if (db == NULL) {
        return nil;
    }
    st = shared_db_prepare(db, open_tasks_sql);
    failed = st == NULL;
    while (st != NULL && shared_db_next_row(st, &failed)) {
        NSString *title = column_title(st, 1);

        if (sqlite3_column_type(st, 2) != SQLITE_NULL) {
            title = [NSString stringWithFormat:@"%@ ▸ %@", column_title(st, 2), title];
        }
        [tasks addObject:[[open_task alloc] init_with_ident:sqlite3_column_int64(st, 0) title:title
                                                in_progress:sqlite3_column_int(st, 3) != 0]];
    }
    sqlite3_finalize(st);
    shared_db_close(db);
    return failed ? nil : tasks;
}

@implementation task_book {
    dispatch_queue_t _worker;       /* serial: what is logged is there for the next read */
}

/*
 * init — no tasks yet, with the one chosen last time.
 *
 * Output:
 *   the book.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _worker = dispatch_queue_create("io.camb.hermit.pomodoro.tasks",
                                        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                                QOS_CLASS_USER_INITIATED, 0));
        _chosen = app_prefs_task();
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:app_prefs_changed
                                                 object:nil];
    }
    return self;
}

/*
 * setChosen: — see task_book.h.
 */
- (void)
setChosen:(int64_t)chosen
{
    _chosen = chosen;
    app_prefs_set_task(chosen);
}

/* refresh — see task_book.h. */
- (void)
refresh
{
    if (!app_prefs_tasks()) {
        [self take:nil];
        return;
    }
    dispatch_async(_worker, ^{
        NSString *why = nil;
        NSArray<open_task *> *tasks = read_tasks(&why);

        if (why != nil) {
            NSLog(@"the tasks cannot be read: %@", why);
        }
        /* Not while a menu is open: it may be the one these are for. */
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSRunLoop.mainRunLoop performInModes:@[ NSDefaultRunLoopMode ] block:^{
                [self take:app_prefs_tasks() ? tasks : nil];       /* turned off meanwhile */
            }];
        });
    });
}

/*
 * take: — the tasks have been read.  A chosen one that is no longer open is
 * let go; if they were not read, nothing is known about it.
 *
 * Inputs:
 *   tasks — the tasks, or nil
 */
- (void)
take:(NSArray<open_task *> *)tasks
{
    BOOL same = tasks == _tasks || [tasks isEqualToArray:_tasks];
    BOOL open = [tasks indexOfObjectPassingTest:^BOOL(open_task *task, NSUInteger at, BOOL *stop) {
        return task.ident == self->_chosen;
    }] != NSNotFound;

    _tasks = [tasks copy];
    if (tasks != nil && _chosen != 0 && !open) {
        self.chosen = 0;
        same = NO;
    }
    if (!same && _on_change != nil) {
        _on_change();
    }
}

/* log_seconds: — see task_book.h. */
- (void)
log_seconds:(int64_t)seconds
{
    int64_t task = _chosen, now = time(NULL);

    if (task == 0 || !app_prefs_tasks()) {
        return;
    }
    dispatch_async(_worker, ^{
        NSString *why = nil;
        shared_db *db = open_book(&why);
        BOOL logged = db != NULL && shared_pomodoro_add(db, task, now, seconds);

        if (db != NULL) {
            shared_db_close(db);
        }
        if (!logged) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.on_problem != nil) {
                    self.on_problem(@"The pomodoro was not logged on its task",
                                    why ?: @"The Hermit OS database is missing, or the task is no longer in it.");
                }
            });
        }
    });
}

/* finish — see task_book.h. */
- (void)
finish
{
    dispatch_sync(_worker, ^{});
}

@end
