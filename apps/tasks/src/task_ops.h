/* ===========================================================================
 * task_ops.h — core task operations.
 *
 * These are the operations that are LOCAL FIRST: the database write is
 * the operation.  They live here rather than in the window code because
 * they are the same whether or not any integration is watching, and the
 * integrations that come back later (a sync, a mirror) will observe
 * these rather than reimplement them.
 *
 * Main thread only.
 * =========================================================================== */

#ifndef TASK_OPS_H
#define TASK_OPS_H

#include <stdint.h>

#include "task_app.h"

/* ---------------------------------------------------------------------------
 * task_ops_clear_completed() — tombstone every completed top-level task
 * carrying `tag_id` (subtasks go with their parents), wherever else it is
 * tagged.
 *
 * Tombstones rather than physically purging, because that is the answer
 * that is correct with or without a sync: the removal propagates like
 * any other delete.
 *
 * Returns how many tasks went.
 * ------------------------------------------------------------------------- */
guint task_ops_clear_completed(TaskApp *app, gint64 tag_id);

/* ---------------------------------------------------------------------------
 * task_ops_default_tags() — the tags every new task is given
 * (TASK_CFG_DEFAULT_TAGS).  They are kept by NAME, not id: a tag goes when
 * its last carrier does, and the next new task then makes it again.
 *
 * Returns the names, NULL-terminated, possibly empty; free with g_strfreev.
 * ------------------------------------------------------------------------- */
gchar **task_ops_default_tags(void);

/* ---------------------------------------------------------------------------
 * task_ops_default_tags_set() — replace the default tags.  Names are
 * trimmed; a blank one, and one already in the list in any case, is left
 * out.  Tasks that exist are not touched.
 *
 *   names — the names, NULL-terminated
 * ------------------------------------------------------------------------- */
void task_ops_default_tags_set(const gchar *const *names);

/* ---------------------------------------------------------------------------
 * task_ops_task_create() — create a top-level task with a tag and every
 * default tag, in one transaction.  (A subtask is not made here: it is born
 * with its parent's tags, task_db_task_create.)
 *
 *   app   — the context
 *   title — the title
 *   tag   — one more tag's name, or NULL for the default tags alone
 *
 * Returns the new id, or 0 when a write failed (logged; nothing is
 * written then).
 * ------------------------------------------------------------------------- */
gint64 task_ops_task_create(TaskApp *app, const gchar *title, const gchar *tag);

#endif /* TASK_OPS_H */
