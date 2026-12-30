/*
 * shared_pomodoro.c — see shared_pomodoro.h.
 */

#include "shared_pomodoro.h"

/* shared_pomodoro_add — documented in shared_pomodoro.h.                   */
bool
shared_pomodoro_add(shared_db *db, int64_t task_id, int64_t ended_at, int64_t seconds)
{
    sqlite3_stmt *st = shared_db_prepare(db,
        "INSERT INTO task_pomodoro (task_id, ended_at, seconds) VALUES (?1, ?2, ?3)");

    if (st != NULL) {
        sqlite3_bind_int64(st, 1, task_id);
        sqlite3_bind_int64(st, 2, ended_at);
        sqlite3_bind_int64(st, 3, seconds);
    }
    return shared_db_finish(db, st);
}

/* shared_pomodoro_total — documented in shared_pomodoro.h.                 */
int64_t
shared_pomodoro_total(shared_db *db, int64_t task_id, int64_t *seconds)
{
    int64_t       count = 0;
    sqlite3_stmt *st    = shared_db_prepare(db,
        "SELECT COUNT(*), COALESCE(SUM(seconds), 0) FROM task_pomodoro"
        " WHERE task_id IN (SELECT id FROM tasks WHERE id = ?1 OR parent_id = ?1)");

    *seconds = 0;
    if (st != NULL) {
        sqlite3_bind_int64(st, 1, task_id);
        if (shared_db_next_row(st, NULL)) {
            count    = sqlite3_column_int64(st, 0);
            *seconds = sqlite3_column_int64(st, 1);
        }
        sqlite3_finalize(st);
    }
    return count;
}
