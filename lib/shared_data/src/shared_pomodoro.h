/*
 * shared_pomodoro.h — the pomodoros worked on tasks: Pomodoro logs them,
 * Tasks shows what they come to.
 */

#ifndef SHARED_POMODORO_H
#define SHARED_POMODORO_H

#include "shared_query.h"

/*
 * shared_pomodoro_add — log one.
 *
 * Inputs:
 *   db       — open connection
 *   task_id  — the task worked on
 *   ended_at — when it ended, in unix seconds
 *   seconds  — the work in it, more than 0
 *
 * Output:
 *   whether it was logged; a failure, such as a task that no longer exists,
 *   is written to stderr.
 */
bool shared_pomodoro_add(shared_db *db, int64_t task_id, int64_t ended_at, int64_t seconds);

/*
 * shared_pomodoro_total — what was worked on a task and its subtasks,
 * deleted ones too: the time was spent.
 *
 * Inputs:
 *   db      — open connection
 *   task_id — the task
 *   seconds — out: the work in all of them; 0 for none
 *
 * Output:
 *   how many there were; 0 on a failure (written to stderr).
 */
int64_t shared_pomodoro_total(shared_db *db, int64_t task_id, int64_t *seconds);

#endif /* SHARED_POMODORO_H */
