/* ===========================================================================
 * task_worker.h — the periodic pass, once.
 *
 * Several subsystems (the recurrence pass, the notifications, the cleanup
 * pass) want the same thing: a pass at launch, and another every N minutes.
 * They register here, so "start everything" and "stop everything" are one
 * call each that cannot miss a member.
 *
 * Main thread only.  A pass runs on the main thread, on the app's own
 * connection, and is short.  The timers are shared_loop timers
 * (shared_loop.h), so they fire under the Cocoa run loop.
 * =========================================================================== */

#ifndef TASK_WORKER_H
#define TASK_WORKER_H

#include "task_app.h"

/* ---------------------------------------------------------------------------
 * What one worker is.  A static definition per subsystem; the scheduler
 * keeps the pointer, so it must outlive the app.
 *
 *   id         — short name, for reading only.
 *   sort       — run ORDER: lower goes first, and equal values keep
 *                registration order.  0 means "no preference".  It exists
 *                because one ordering matters: the recurrence pass runs
 *                before the cleanup, which would otherwise judge a task
 *                that is about to stop being completed.
 *   period_min — minutes between passes; 0 for only the one at launch.
 *   timer      — where to keep the shared_loop timer id (0 = none).
 *   run        — one pass.
 *   ready      — may a pass run right now?  NULL means always.
 * ------------------------------------------------------------------------- */
typedef struct {
    const gchar *id;
    gint         sort;
    gint         period_min;
    guint       *timer;
    void       (*run)(TaskApp *app);
    gboolean   (*ready)(TaskApp *app);
} TaskWorkerDef;

/* ---------------------------------------------------------------------------
 * task_worker_register() — add `def` to the scheduler.  Call once per
 * worker at startup.
 * ------------------------------------------------------------------------- */
void task_worker_register(const TaskWorkerDef *def);

/* ---------------------------------------------------------------------------
 * task_worker_arm_all() — start every registered worker's timer, in `sort`
 * order, running each one's first pass.
 * ------------------------------------------------------------------------- */
void task_worker_arm_all(TaskApp *app);

/* ---------------------------------------------------------------------------
 * task_worker_disarm_all() — cancel every registered worker's timer.
 * Called once at quit, before the TaskApp is freed, so no tick can fire
 * into a closed database.
 * ------------------------------------------------------------------------- */
void task_worker_disarm_all(void);

#endif /* TASK_WORKER_H */
