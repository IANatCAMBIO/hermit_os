/*
 * task_book_test.m — the tasks to choose from and the pomodoros logged on
 * them, in a database made here.
 */
#import "app_prefs.h"
#import "check.h"
#import "task_book.h"

#include "shared_pomodoro.h"

static const double limit = 5;      /* seconds to wait for the database */

/*
 * refresh — read the tasks and wait for them.
 *
 * Inputs:
 *   book — the book
 */
static void
refresh(task_book *book)
{
    [book refresh];
    [book finish];
    check_spin(0.05);
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(void)
{
    @autoreleasepool {
        check_sandbox();

        app_prefs_set_tasks(YES);
        app_prefs_set_task(0);          /* the last run may have left one */

        task_book *book = [[task_book alloc] init];
        __block int changes = 0;
        __block NSString *said = nil;

        book.on_change = ^{
            changes++;
        };
        book.on_problem = ^(NSString *title, NSString *detail) {
            said = title;
        };
        refresh(book);
        check(book.tasks == nil && changes == 0, @"no database: no tasks");
        [book log_seconds:1500];
        [book finish];
        check_spin(0.05);
        check(said == nil, @"no task: nothing is logged, and nothing said");

        char *path = shared_db_path(NULL);
        shared_db *db = shared_db_open(path, NULL);

        free(path);
        if (!check(db != NULL, @"a database is made")) {
            return check_result();
        }
        refresh(book);
        check(book.tasks != nil && book.tasks.count == 0 && changes == 1, @"a database without tasks");
        shared_db_run(db, "INSERT INTO tasks (id, title, status, due, deleted, parent_id) VALUES"
                          " (1, 'Later', 0, 2000, 0, NULL), (2, 'Sooner', 0, 1000, 0, NULL), (3, '', 0, 0, 0, NULL),"
                          " (4, 'Begun', 1, 0, 0, NULL), (5, 'Done', 2, 0, 0, NULL), (6, 'Gone', 1, 0, 1, NULL),"
                          " (7, 'Part', 0, 1500, 0, 4), (8, 'Part of done', 0, 0, 0, 5);");
        refresh(book);
        check_str([[book.tasks valueForKey:@"title"] componentsJoinedByString:@"|"],
                  @"Begun|Sooner|Begun ▸ Part|Later|Untitled Task", @"the open ones, begun first, then by due date");
        check(book.tasks[0].in_progress && !book.tasks[1].in_progress, @"which are begun");
        changes = 0;
        refresh(book);
        check(changes == 0, @"nothing changed, nothing said");

        book.chosen = 7;
        check([[task_book alloc] init].chosen == 7, @"the chosen task is remembered");
        [book log_seconds:1500];
        [book finish];

        int64_t seconds = 0;

        check(shared_pomodoro_total(db, 4, &seconds) == 1 && seconds == 1500, @"a pomodoro is logged on it");

        changes = 0;
        app_prefs_set_tasks(NO);
        check(book.tasks == nil && changes == 1, @"turned off: no tasks, at once");
        [book log_seconds:1500];
        [book finish];
        check(shared_pomodoro_total(db, 4, &seconds) == 1, @"and nothing is logged");
        app_prefs_set_tasks(YES);
        refresh(book);
        check(book.tasks.count == 5 && book.chosen == 7, @"turned on again: the tasks, and the one chosen");
        changes = 0;

        shared_db_run(db, "UPDATE tasks SET status = 2 WHERE id = 7;");
        refresh(book);
        check(book.chosen == 0 && changes == 1, @"a task that is done is let go");
        book.chosen = 1;
        shared_db_run(db, "DELETE FROM tasks WHERE id = 1;");
        [book log_seconds:1500];
        check(check_wait(^bool { return said != nil; }, limit), @"one on a task that is gone is not lost in silence");
        shared_db_close(db);
    }
    return check_result();
}
