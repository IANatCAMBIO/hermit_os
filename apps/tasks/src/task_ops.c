/* ===========================================================================
 * task_ops.c — core task operations (see task_ops.h)
 * =========================================================================== */

#include "task_ops.h"
#include "task_config.h"

/*
 * task_ops_default_tags — the tags every new task is given.
 * Output is documented in task_ops.h.
 */
gchar **
task_ops_default_tags(void)
{
    gchar  *saved = task_config_get(TASK_CFG_DEFAULT_TAGS);
    gchar **names = g_strsplit(saved != NULL ? saved : "", "\n", -1);

    g_free(saved);
    return names;
}

/*
 * task_ops_default_tags_set — replace the default tags.
 * Inputs are documented in task_ops.h.
 */
void
task_ops_default_tags_set(const gchar *const *names)
{
    GPtrArray *kept = g_ptr_array_new_with_free_func(g_free);

    for (; *names != NULL; names++) {
        gchar   *name = g_strstrip(g_strdup(*names));
        gboolean skip = name[0] == '\0';
        for (guint i = 0; !skip && i < kept->len; i++) {
            skip = g_ascii_strcasecmp(g_ptr_array_index(kept, i), name) == 0;
        }
        if (skip) {
            g_free(name);
        } else {
            g_ptr_array_add(kept, name);
        }
    }
    g_ptr_array_add(kept, NULL);

    gchar *text = g_strjoinv("\n", (gchar **)kept->pdata);
    task_config_set(TASK_CFG_DEFAULT_TAGS, text[0] != '\0' ? text : NULL);
    g_free(text);
    g_ptr_array_free(kept, TRUE);
}

/*
 * task_ops_task_create — a top-level task with a tag and the default tags.
 * Inputs/output are documented in task_ops.h.
 */
gint64
task_ops_task_create(TaskApp *app, const gchar *title, const gchar *tag)
{
    if (!task_db_transaction_begin(app->db)) return 0;

    gint64   id       = task_db_task_create(app->db, 0, title, tag);
    gboolean ok       = id != 0;
    gchar  **defaults = task_ops_default_tags();
    for (gchar **name = defaults; ok && *name != NULL; name++) {
        ok = task_db_task_tag_add(app->db, id, *name) != 0;
    }
    g_strfreev(defaults);
    return task_db_transaction_end(app->db, ok) ? id : 0;
}

/*
 * task_ops_task_create_like — a new task with an existing one's tags.
 * Inputs/output are documented in task_ops.h.
 */
gint64
task_ops_task_create_like(TaskApp *app, const gchar *title, const Task *source)
{
    if (!task_db_transaction_begin(app->db)) return 0;

    gint64     id   = task_db_task_create(app->db, source->parent_id, title, NULL);
    gboolean   ok   = id != 0;
    GPtrArray *tags = task_db_task_tags(app->db, source->id);
    for (guint i = 0; ok && i < tags->len; i++) {
        const shared_tag *tag = g_ptr_array_index(tags, i);
        if (source->recur_interval > 0 &&
            g_ascii_strcasecmp(tag->name, SHARED_DB_RECUR_TAG_NAME) == 0) continue;
        ok = task_db_task_tag_add(app->db, id, tag->name) != 0;
    }
    task_ptr_array_free_tags(tags);
    return task_db_transaction_end(app->db, ok) ? id : 0;
}
