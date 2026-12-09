/* ===========================================================================
 * recur.h — recurring tasks for Tasks
 *
 * A recurring task is an ORDINARY task that carries a schedule (the
 * recur_* columns on the row).  There is no second row type, no template,
 * and no generated series: the same task comes back round.  That is the
 * whole design, and it is what makes recurrence compose with everything
 * else for free — a recurring task has notes, subtasks, attachments, a
 * priority and a place in a list like any other, and Notes sees nothing
 * but the due date and status it ends up with.
 *
 * THE RULE, in one sentence: a recurring task is NEVER DONE — completing
 * it completes ONE ITERATION, which is logged, and its due date moves to
 * the next occurrence.
 *
 * Spelled out:
 *
 *   - `recur_interval` + `recur_unit` say how often ("every 2 weeks").
 *     0 interval means the task does not recur at all, which is every
 *     task until someone says otherwise.  The units are DAYS, WEEKS,
 *     MONTHS and YEARS: a schedule is a count of calendar days or longer,
 *     never minutes or hours (schema 207 — a repeat of hours is a timer,
 *     not a task).
 *   - The task's DUE DATE (tasks.due) is the next iteration, and the
 *     schedule's ONLY anchor.  Nothing else records it: the old
 *     recur_next stamp and the roll-forward pass went with schema 206,
 *     and the schedule's own start date (recur_start) with 207 — THE
 *     SCHEDULE STARTS TODAY.  Switching recurrence on, or editing the
 *     schedule, seeds the due date with the first occurrence counted from
 *     today (task_recur_seed, from the editor): today at the recurring
 *     time when that is still ahead, else one repeat on from today — so
 *     changing the unit shows a different date at once, and a due date
 *     the task had before is replaced.  To land a schedule on a weekday
 *     or a day of the month, edit the due date afterwards: that moves
 *     one iteration, and every later step keeps the day.
 *   - EVERY OCCURRENCE IS DUE AT THE SAME TIME OF DAY,
 *     SHARED_DB_TASK_RECUR_DUE_TIME (08:00): a recurring task's
 *     tasks.due_time is that constant, written by the editor whenever the
 *     schedule is edited and re-applied by every step (recur_step), so a
 *     due time moved for one iteration does not stick.  The schedule's
 *     own time of day (recur_time) went with schema 207.
 *
 * COMPLETING AN ITERATION (task_recur_complete) is what every "mark it
 * done" gesture means on a recurring task — the list's checkbox, the
 * context menu's Complete Iteration, the editor's status pop-up, a drop
 * on the board's Done lane, the Reminders panel's button — and it is ONE
 * write (task_db_task_recur_complete): a task_completion row saying when
 * and for which occurrence, completed_at stamped, the status set to In
 * Progress, and the due date moved to the first occurrence AFTER the one
 * just completed that is still ahead of now (task_recur_next_after).
 * Occurrences are SKIPPED, never replayed: a daily task completed after
 * a month away owes one completion and lands on tomorrow, not thirty.  A
 * recurring task is New until its first iteration is completed and In
 * Progress from then on; it can be Done only once its recurrence is
 * switched off (task_edit_apply holds that rule for the editor, and
 * task_db_task_set_status folds Done into a completion for every other
 * writer in this app).
 *
 * Notes and scripts know none of this: Notes strikes a line by writing
 * status Done, as it always has.  The RECONCILE (task_recur_reconcile)
 * is how such a write becomes an iteration: every live recurring task
 * sitting at Done has that iteration completed, stamped with the
 * completed_at the other writer left.  It runs at launch (and whenever
 * the database is re-armed, through the shared scheduler, task_worker.h)
 * and on every full refresh, which is where an outside change arrives
 * (task_app_check_outside) — registered FIRST among the listeners, in
 * start_config before any window exists, so every pane that refreshes
 * after it reads the reconciled row.  It is one query over a handful of
 * rows and runs on the main thread against the app's own connection.
 *
 * THERE ARE NO TIMERS AND NO CONFIG KEYS.  Nothing happens to a recurring
 * task on a schedule: it comes due, and stays due (overdue, after a
 * while) until someone completes the iteration.  The reset lead
 * (recur_lead) and the deadline-armed pass that honored it went with
 * schema 206, and the Settings had nothing for recurrence since
 * 2026-09-08.
 *
 * THE TAG.  Every recurring task carries the tag SHARED_DB_RECUR_TAG_NAME
 * ("Recurring", with its emoji), given and taken away by the shared
 * schema's triggers as recur_interval changes (shared_db.c), so it holds
 * for every writer and needs no code here; the editor only declines to
 * take it off a task that still recurs.
 * =========================================================================== */

#ifndef TASK_RECUR_H
#define TASK_RECUR_H

#include "db.h"

struct TaskApp;

/* task_recur_unit_label() — the user-facing plural of a unit ("minutes",
 * "hours", …), for the editor's unit combos.  Static string; out-of-range
 * reads "minutes".
 *
 * There are no PRESETS.  "Hourly / Daily / Weekly / Every 2 weeks /
 * Monthly / Custom…" was a combo in front of this until 2026-09-08, and
 * every one of those rows was nothing but a named (interval, unit) pair
 * that the "Every N units" row underneath could say directly.
 * ------------------------------------------------------------------------- */
const gchar *task_recur_unit_label(TaskRecurUnit unit);

/* ---------------------------------------------------------------------------
 * task_recur_advance() — `from` plus one repeat, by the CALENDAR.
 *
 * GDateTime does the arithmetic, so months keep their day-of-month where
 * the target month is long enough (and clamp to its last day where it is
 * not, which is what "monthly" has to mean on the 31st), weeks keep their
 * weekday, and a day step across a DST boundary keeps its wall-clock time
 * rather than sliding an hour.
 *
 * The month clamp is STICKY, and that is accepted rather than overlooked:
 * each step starts from the PREVIOUS occurrence, so a monthly task
 * anchored on the 31st runs Jan 31, Feb 28, Mar 28.  Un-sticking it needs
 * the original day-of-month kept as a separate anchor — a column and a
 * rule for a case nobody has asked for.
 *
 * `at_minute` >= 0 re-applies that time of day after the step — every
 * occurrence of a schedule is "at 8am on such a day"; pass -1 to keep the
 * clock time the arithmetic produced, which is what a retention cutoff
 * wants (cleanup.h).
 *
 * A NEGATIVE interval steps BACK by the calendar, by the same rules.  That
 * is what a retention period is ("6 months ago": cleanup.h), and the one
 * calendar step belongs here rather than copied there with the other sign.
 * Recurrence itself never passes one — an interval of 0 is what means "does
 * not recur", and that still returns `from` untouched.
 *
 * Returns the new unix time, or `from` unchanged when interval is 0.
 * ------------------------------------------------------------------------- */
gint64 task_recur_advance(gint64 from, TaskRecurUnit unit, gint interval,
                          gint at_minute);

/* ---------------------------------------------------------------------------
 * task_recur_seed() — the first occurrence AT OR AFTER `now_ts`: what the
 * due date becomes when a schedule is switched on or edited.
 *
 * The schedule starts today: the day of `now_ts` at
 * SHARED_DB_TASK_RECUR_DUE_TIME when that is still ahead, else one repeat
 * on from it.  The task's existing due date plays no part — so the date
 * the editor shows follows the unit as it is changed.
 *
 * Returns 0 when `t` does not recur.  Called by the editor whenever the
 * schedule is edited (task_edit_reseed) and by task_recur_next_after for a
 * task that has no due date yet — one function, so the two can never seed
 * differently.
 * ------------------------------------------------------------------------- */
gint64 task_recur_seed(const Task *t, gint64 now_ts);

/* ---------------------------------------------------------------------------
 * task_recur_next_after() — the occurrence the task is due at once the
 * iteration it is due at now has been completed: one repeat on from its
 * due moment (task_due_instant of due and due_time), then further on until
 * it is AFTER `now_ts`.
 *
 * Skipping is the point: a task completed late — weeks late — lands on the
 * next occurrence still ahead, not on the one it missed.  A task completed
 * EARLY (before its due moment) still moves one repeat on from the due
 * moment: that iteration is the one being completed.  A task with no due
 * date yet is seeded instead (task_recur_seed), so completing a schedule
 * that was never given a date gives it one.
 *
 * Returns 0 when `t` does not recur, or when the calendar cannot advance
 * from its due moment at all (the due date then stays where it is).
 * ------------------------------------------------------------------------- */
gint64 task_recur_next_after(const Task *t, gint64 now_ts);

/* ---------------------------------------------------------------------------
 * task_recur_describe() — the editor's summary of `t`'s schedule: the
 * iteration it is due at (the moment as task_schedule_when spells it),
 *
 *   Next Iteration Due: 9/7/26 at 8:00 AM
 *
 * and nothing more — the Repeat every row above it already says how often.
 * For a task that has no due date yet it names the occurrence the schedule
 * will give it (task_recur_seed): the line cannot promise a date the save
 * would not produce, since both come from the same function.  `now_ts` is
 * passed in rather than read here so the caller can describe a schedule it
 * has not saved yet.
 *
 * A task that does NOT recur reads "Does not repeat." rather than coming
 * back empty — the honest answer to the question this function is asked,
 * and a blank string answers nothing.  "" only for a NULL task, or a
 * schedule that yields no occurrence at all.
 *
 * Returns a new string (g_free it).  Plain text, NOT markup — the caller
 * escapes if it needs to.
 * ------------------------------------------------------------------------- */
gchar *task_recur_describe(const Task *t, gint64 now_ts);

/* ---------------------------------------------------------------------------
 * task_recur_complete() — complete the iteration `t` is due at, as of
 * `completed_at` (unix seconds; the moment of the gesture, or the stamp an
 * outside writer left when the reconcile is catching up on it).
 *
 * One write, task_db_task_recur_complete: the completion logged (for the
 * due moment `t` carries, 0 when it has none), completed_at stamped, the
 * status set to In Progress, and the due date moved to the day of
 * task_recur_next_after(t, now), due at SHARED_DB_TASK_RECUR_DUE_TIME —
 * or left where it is when the calendar cannot advance.  `t` is the row as the caller loaded it and is not
 * modified; read it again for the result.
 *
 * Returns TRUE when written; FALSE (logged) when the write failed, or when
 * `t` does not recur — completing an iteration of a task that has none is
 * a caller's mistake, not a status change.
 * ------------------------------------------------------------------------- */
gboolean task_recur_complete(TaskDatabase *db, const Task *t, gint64 completed_at);

/* ---------------------------------------------------------------------------
 * task_recur_reconcile() — complete the iteration of every live recurring
 * task that another writer (Notes striking its line, a script) left at
 * Done, each as of the completed_at that writer stamped (now, when it
 * stamped none).
 *
 * Main thread.  Returns how many tasks were completed, and fires
 * task_app_notify_tasks() plus a status message when that is nonzero (a
 * completion moves a due date and a status, so the task pane and every
 * open editor need to see it).  Zero is silent: this runs on every full
 * refresh and has nothing to say most times.
 * ------------------------------------------------------------------------- */
gint task_recur_reconcile(struct TaskApp *app);

/* ---------------------------------------------------------------------------
 * task_recur_init() — register the reconcile: with the shared scheduler
 * (task_worker.h), so it runs once whenever the database is armed (launch,
 * and a database switch), and as the FIRST listener of the app's full
 * refresh, so an outside change is reconciled before any pane reads it.
 * Call once at startup, before the first window or thread exists, like the
 * other registrants in start_config.
 * ------------------------------------------------------------------------- */
void task_recur_init(struct TaskApp *app);

#endif /* TASK_RECUR_H */
