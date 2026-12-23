/* ===========================================================================
 * task_worker.c — the shared periodic-pass scheduler (see task_worker.h)
 * =========================================================================== */

#include "task_worker.h"
#include "shared_loop.h"

static GSList *workers = NULL;       /* const TaskWorkerDef*, in order      */

void
task_worker_register(const TaskWorkerDef *def)
{
    if (def == NULL || def->run == NULL || def->timer == NULL)
        return;
    /* Insert by `sort`, keeping registration order among equals: walk
     * PAST every worker that sorts the same, so the common sort == 0
     * case still appends and reads as the order the calls were made in.
     * g_slist_insert_sorted would not do — it stops at the first EQUAL
     * element and inserts before it, silently reversing same-sort
     * workers.                                                          */
    GSList *prev = NULL;
    for (GSList *n = workers; n != NULL; n = n->next) {
        if (((const TaskWorkerDef *)n->data)->sort > def->sort)
            break;
        prev = n;
    }
    if (prev == NULL)
        workers = g_slist_prepend(workers, (gpointer)def);
    else
        /* prev is not the head, so the list head cannot change here —
         * but take the return value anyway: g_slist_insert_before is
         * warn_unused_result, and discarding it is exactly the mistake
         * the attribute is there to catch.                             */
        workers = g_slist_insert_before(workers, prev->next,
                                        (gpointer)def);
}

/* What a timer carries.                                                    */
typedef struct {
    TaskApp             *app;
    const TaskWorkerDef *def;
} Tick;

/*
 * tick_cb — one scheduled pass (the repeating timer's callback).  A tick
 * that lands on a worker that is not ready is skipped; the timer keeps running.
 *
 * Inputs:
 *   data — the Tick
 */
static void
tick_cb(void *data)
{
    Tick *t = data;
    const TaskWorkerDef *def = t->def;
    if (def->ready != NULL && !def->ready(t->app))
        return;
    def->run(t->app);
}

/*
 * worker_disarm — cancel one worker's timer, which also frees its payload.
 *
 * Inputs:
 *   def — the worker
 */
static void
worker_disarm(const TaskWorkerDef *def)
{
    shared_timer_cancel(*def->timer);
    *def->timer = 0;
}

/*
 * worker_arm — start one worker's timer, and run its first pass.  Any timer it had is cancelled first.
 *
 * Inputs:
 *   app — the context
 *   def — the worker
 */
static void
worker_arm(TaskApp *app, const TaskWorkerDef *def)
{
    worker_disarm(def);
    if (def->period_min > 0) {
        Tick *t = g_new0(Tick, 1);
        t->app = app;
        t->def = def;
        *def->timer = shared_timer_every((double)def->period_min * 60.0,
                                         tick_cb, t, g_free);
        if (*def->timer == 0)
            g_free(t);               /* never started: nothing owns it      */
    }
    if (def->ready == NULL || def->ready(app))
        def->run(app);
}

/* ---------------------------------------------------------------------------
 * task_worker_arm_all() — every worker, one call (see task_worker.h).
 * ------------------------------------------------------------------------- */
void
task_worker_arm_all(TaskApp *app)
{
    for (GSList *n = workers; n != NULL; n = n->next)
        worker_arm(app, n->data);
}

/* ---------------------------------------------------------------------------
 * task_worker_disarm_all() — every timer down (see task_worker.h).
 * ------------------------------------------------------------------------- */
void
task_worker_disarm_all(void)
{
    for (GSList *n = workers; n != NULL; n = n->next)
        worker_disarm(n->data);
}
