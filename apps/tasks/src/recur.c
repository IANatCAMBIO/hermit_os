/* ===========================================================================
 * recur.c — recurring tasks (see recur.h for the rule and the reasoning)
 *
 * Three layers, smallest first: the unit names, the calendar arithmetic
 * (all of it through GDateTime — nothing here adds 86400 to a timestamp
 * and calls it a day), and completing an iteration, with the reconcile
 * that catches up on completions other writers made.
 * =========================================================================== */

#include "recur.h"
#include "task_app.h"
#include "task_dates.h"
#include "task_worker.h"
#include <string.h>
#include <time.h>

/* How many calendar steps one seed or skip may take.  A daily task and 55
 * years of absence; anything past that is a nonsense anchor rather than a
 * schedule, and the seeder re-anchors on today instead of spinning.       */
#define RECUR_MAX_STEPS 20000

/* ===========================================================================
 * Unit names.
 * =========================================================================== */

/* Plural unit names, indexed by TaskRecurUnit — so the editor's combo can
 * append them in order and read its active index back as the enum value.  */
static const gchar *recur_units[TASK_RECUR_N_UNITS] = {
    "days", "weeks", "months", "years"
};

/* task_recur_unit_label() — see recur.h.                                   */
const gchar *
task_recur_unit_label(TaskRecurUnit unit)
{
    if (unit < 0 || unit >= TASK_RECUR_N_UNITS)
        return recur_units[TASK_RECUR_DAY];
    return recur_units[unit];
}

/* ===========================================================================
 * Calendar arithmetic.
 * =========================================================================== */

/* task_recur_advance() — see recur.h.                                      */
gint64
task_recur_advance(gint64 from, TaskRecurUnit unit, gint interval,
                   gint at_minute)
{
    if (interval == 0)
        return from;
    GDateTime *dt = task_local_dt(from);
    if (dt == NULL)
        return from;
    GDateTime *out = NULL;
    switch (unit) {
    case TASK_RECUR_DAY:    out = g_date_time_add_days(dt, interval);    break;
    case TASK_RECUR_WEEK:   out = g_date_time_add_weeks(dt, interval);   break;
    case TASK_RECUR_MONTH:  out = g_date_time_add_months(dt, interval);  break;
    case TASK_RECUR_YEAR:   out = g_date_time_add_years(dt, interval);   break;
    }
    g_date_time_unref(dt);
    if (out == NULL)
        return from;
    gint64 ts = g_date_time_to_unix(out);
    g_date_time_unref(out);
    /* Re-apply the time of day.  g_date_time_add_days already keeps the
     * wall clock across a DST boundary; this is what makes an occurrence
     * land at 8am even when the STARTING point did not (a task whose due
     * time was moved for one iteration, say).                             */
    if (at_minute >= 0)
        ts = task_day_at_minute(ts, at_minute);
    return ts;
}

/* recur_step() — one repeat of THIS task's schedule, landing at the time
 * of day every occurrence is due.  Every advance in this file goes through
 * here, so that time is applied in exactly one place.                      */
static gint64
recur_step(const Task *t, gint64 from)
{
    return task_recur_advance(from, t->recur_unit, t->recur_interval,
                              SHARED_DB_TASK_RECUR_DUE_TIME);
}

/*
 * recur_skip_past — step an occurrence forward until it is AFTER `limit`.
 * Occurrences are SKIPPED, never replayed.
 *
 * Inputs:
 *   t     — the recurring task (interval > 0)
 *   occ   — an occurrence of its schedule
 *   limit — the moment to get past (now)
 *
 * Output:
 *   the first occurrence of the schedule after `limit` that is at or after
 *   `occ`; `occ` itself when it is already past.  0 when the calendar
 *   cannot advance from `occ` (GDateTime cannot represent the result).
 */
static gint64
recur_skip_past(const Task *t, gint64 occ, gint64 limit)
{
    for (gint i = 0; occ <= limit && i < RECUR_MAX_STEPS; i++) {
        gint64 next = recur_step(t, occ);
        if (next <= occ)
            return 0;                /* no forward progress                 */
        occ = next;
    }
    return occ > limit ? occ : 0;
}

/* task_recur_seed() — see recur.h.                                         */
gint64
task_recur_seed(const Task *t, gint64 now_ts)
{
    if (t == NULL || t->recur_interval <= 0)
        return 0;

    /* The schedule starts today: today's occurrence when it is still
     * ahead, else the one after it.  One step at most.                   */
    gint64 occ = task_day_at_minute(now_ts, SHARED_DB_TASK_RECUR_DUE_TIME);
    return occ > now_ts ? occ : recur_skip_past(t, occ, now_ts);
}

/* task_recur_next_after() — see recur.h.                                   */
gint64
task_recur_next_after(const Task *t, gint64 now_ts)
{
    if (t == NULL || t->recur_interval <= 0)
        return 0;
    if (t->due <= 0)
        return task_recur_seed(t, now_ts);

    /* One repeat on from the iteration being completed, whether that was
     * early or late, and then past now: the iteration completed is the one
     * the task was due at, and the next one owed is the first still ahead. */
    gint64 cur  = task_due_instant(t->due, t->due_time);
    gint64 next = recur_step(t, cur);
    if (next <= cur)
        return 0;
    return recur_skip_past(t, next, now_ts);
}

/* ===========================================================================
 * The editor's summary line.
 * =========================================================================== */

/* task_recur_describe() — see recur.h.                                     */
gchar *
task_recur_describe(const Task *t, gint64 now_ts)
{
    if (t == NULL)
        return g_strdup("");
    /* SAY SO rather than going blank.  Interval 0 is the ordinary state
     * of a task nobody has given a schedule, and this line is the only
     * thing on screen that answers "is this task set to repeat?" — an
     * empty label answers nothing.                                        */
    if (t->recur_interval <= 0)
        return g_strdup("Does not repeat.");

    gint64 next = t->due > 0 ? task_due_instant(t->due, t->due_time)
                             : task_recur_seed(t, now_ts);
    if (next <= 0)
        return g_strdup("");

    gchar *when = task_schedule_when(next);     /* "11/30/26 at 8:00 AM" */
    gchar *out  = g_strdup_printf("Next Iteration Due: %s", when);
    g_free(when);
    return out;
}

/* ===========================================================================
 * Completing an iteration.
 * =========================================================================== */

/* task_recur_complete() — see recur.h.                                     */
gboolean
task_recur_complete(TaskDatabase *db, const Task *t, gint64 completed_at)
{
    if (db == NULL || t == NULL || t->recur_interval <= 0)
        return FALSE;

    gint64 occurrence = t->due > 0 ? task_due_instant(t->due, t->due_time) : 0;
    gint64 next       = task_recur_next_after(t, (gint64)time(NULL));
    /* The due date is DATE-ONLY (db.h), so the next occurrence goes to two
     * columns: the local midnight of its day, and the time of day every
     * occurrence is due.  A calendar that cannot advance leaves the due
     * date where it is: the iteration is still logged and the task still
     * open, so nothing is lost but the move.                              */
    gint64 due      = next > 0 ? task_day_at_minute(next, 0) : t->due;
    gint   due_time = next > 0 ? SHARED_DB_TASK_RECUR_DUE_TIME : t->due_time;
    return task_db_task_recur_complete(db, t->id, completed_at, occurrence, due, due_time);
}

/* task_recur_reconcile() — see recur.h.                                    */
gint
task_recur_reconcile(struct TaskApp *app)
{
    if (app == NULL || app->db == NULL)
        return 0;

    GPtrArray *tasks   = task_db_tasks_recurring_done(app->db);
    gint64     now_ts  = (gint64)time(NULL);
    gint       changed = 0;

    for (guint i = 0; i < tasks->len; i++) {
        const Task *t = g_ptr_array_index(tasks, i);
        /* As of when the other writer finished it, where it said: Notes
         * stamps completed_at on the way into Done, like this app does.  */
        if (task_recur_complete(app->db, t, t->completed_at > 0 ? t->completed_at : now_ts))
            changed++;
    }
    task_ptr_array_free_tasks(tasks);

    if (changed > 0) {
        task_app_notify_tasks(app);
        task_app_status(app, "Recurrence: %d iteration%s completed elsewhere, "
                        "due date%s moved on", changed, changed == 1 ? "" : "s",
                        changed == 1 ? "" : "s");
    }
    return changed;
}

/* ===========================================================================
 * Registration (task_worker.h, task_app.h).
 * =========================================================================== */

/* The scheduler owns this (and disarms it when the worker is re-armed);
 * with no interval it never holds a timer, and is kept only because the
 * scheduler borrows a pointer from every worker it registers.             */
static guint recur_timer = 0;

/* recur_run() — the scheduler's entry point.  ON THE MAIN THREAD, against
 * the app's own connection: unlike the sync engines the reconcile makes no
 * network call and spawns no process, so `db_path` is not even needed —
 * the handle it would open is already here and already correct.            */
static void
recur_run(TaskApp *app, const gchar *db_path)
{
    (void)db_path;
    task_recur_reconcile(app);
}

/*
 * recur_refreshed — the app's full-refresh listener: an outside change may
 * have left a recurring task at Done.
 *
 * Inputs:
 *   app       — the context
 *   user_data — unused
 */
static void
recur_refreshed(TaskApp *app, gpointer user_data)
{
    (void)user_data;
    task_recur_reconcile(app);
}

static const TaskWorkerDef recur_worker = {
    .id               = "recurrence",
    /* Runs BEFORE the integrations (the calendar sync is 0): a due date
     * the reconcile moves should reach them in the same pass rather than
     * waiting for the next one.                                           */
    .sort             = -20,
    /* NO master switch.  A schedule on a task IS the request to act on
     * it, so a second thing to turn on could only ever leave a repeat set
     * in the editor doing nothing with no hint on the task as to why.     */
    .enabled_key      = NULL,
    /* NO interval either: nothing about a recurring task happens on a
     * clock.  A NULL key with period_min 0 makes the scheduler install no
     * timer, and ALWAYS makes it run the reconcile once at every arming —
     * launch, and a database switch — which is when a completion made
     * while the app was closed has to be caught up on.                    */
    .interval_key     = NULL,
    .period_min       = 0,
    .initial          = TASK_WORKER_INITIAL_ALWAYS,
    /* No `running` flag: the reconcile is synchronous on the main thread,
     * so an arming can never land on one already in flight.               */
    .running          = NULL,
    .timer            = &recur_timer,
    .run              = recur_run,
    .ready            = NULL,
};

/* task_recur_init() — see recur.h.                                         */
void
task_recur_init(struct TaskApp *app)
{
    task_worker_register(&recur_worker);
    task_app_listen_changed(app, recur_refreshed, NULL);
}
