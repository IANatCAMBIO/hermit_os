#include "shared_config.h"
#include "task_config.h"
#include "task_paths.h"

#include <stdlib.h>
#include <string.h>

#define CONFIG_GROUP "tasks"        /* the ini's single group; part of the
                                     * file format */
#define CONFIG_FILE  "tasks.ini"

/* The default of every key that has one.  The single source of truth: no
 * call site passes a default of its own. */
static const struct {
    const gchar *key;
    const gchar *value;
} config_defaults[] = {
    { TASK_CFG_BOLD_TITLES,         "0"   },
    { TASK_CFG_KANBAN_SHADOW,       "1"   },
    { TASK_CFG_FORECAST_BUSINESS_DAYS, "1" },
    { TASK_CFG_SIDEBAR_COUNTS,      "1"   },
    { TASK_CFG_QUICK_TASK_HOTKEY,   "1"   },
    { TASK_CFG_CLEANUP_ENABLED,     "0"   },
    { TASK_CFG_CLEANUP_AFTER,       "6"   },
    { TASK_CFG_CLEANUP_UNIT,        "2"   },
    { TASK_CFG_SHOW_COMPLETED,      "1"   },
    { TASK_CFG_SHOW_SUBTASKS,       "1"   },
    { TASK_CFG_KANBAN_VIEW,         "0"   },
    { TASK_CFG_COMPACT,             "0"   },
    { TASK_CFG_SIDEBAR_VISIBLE,     "1"   },
    { TASK_CFG_COMPACT_SIDEBAR,     "0"   },
    { TASK_CFG_FAVORITES_BAR_VISIBLE, "1" },
    { TASK_CFG_WIN_W,               "980" },
    { TASK_CFG_WIN_H,               "640" },
    { TASK_CFG_COMPACT_W,           "600" },
    { TASK_CFG_COMPACT_H,           "500" },
    { TASK_CFG_COMPACT_PRE_W,       "980" },
    { TASK_CFG_COMPACT_PRE_H,       "640" },
    { TASK_CFG_COL_DONE,            "1"   },
    { TASK_CFG_COL_TAGS,            "1"   },
    { TASK_CFG_COL_STATUS,          "0"   },
    { TASK_CFG_COL_DUE,             "1"   },
    { TASK_CFG_COL_SCHEDULE,        "1"   },
    { TASK_CFG_COL_COMPLETED,       "1"   },
    { TASK_CFG_COL_CREATED,         "1"   },
    { TASK_CFG_COMPACT_COL_DONE,    "1"   },
    { TASK_CFG_COMPACT_COL_TAGS,    "1"   },
    { TASK_CFG_COMPACT_COL_STATUS,  "0"   },
    { TASK_CFG_COMPACT_COL_DUE,     "1"   },
    { TASK_CFG_COMPACT_COL_SCHEDULE, "0"  },
    { TASK_CFG_COMPACT_COL_COMPLETED, "0" },
    { TASK_CFG_COMPACT_COL_CREATED, "0"   },
    { TASK_CFG_NOTIF_MODE,          "tasks" },
    { TASK_CFG_NOTIF_CHECK_MIN,     "1"   },
};

static shared_config *config;       /* the loaded settings, or NULL       */
static gchar         *config_path;  /* their file                         */

/*
 * task_config_init — resolve the data directory and load the ini.
 * Output is documented in task_config.h.
 */
gboolean
task_config_init(void)
{
    if (config != NULL) return TRUE;

    char *dir = task_data_dir_ensure();
    if (dir == NULL) return FALSE;

    config_path = g_build_filename(dir, CONFIG_FILE, NULL);
    free(dir);

    /* The directory passed the fence; the file could still be a link into
     * the live directory. */
    if (task_path_is_live_data(config_path)) {
        g_clear_pointer(&config_path, g_free);
        return FALSE;
    }

    /* A missing file is the ordinary first run and loads as empty: every
     * key then reads as its registry default. */
    config = shared_config_open(config_path, CONFIG_GROUP);
    return TRUE;
}

/*
 * task_config_close — free the loaded config.
 */
void
task_config_close(void)
{
    g_clear_pointer(&config, shared_config_close);
    g_clear_pointer(&config_path, g_free);
}

/*
 * task_config_path — the ini file's path.
 * Output is documented in task_config.h.
 */
const gchar *
task_config_path(void)
{
    return config_path;
}

/*
 * task_config_problem — why the ini was not loaded.
 * Output is documented in task_config.h.
 */
const gchar *
task_config_problem(void)
{
    return config != NULL ? shared_config_problem(config) : NULL;
}

/*
 * default_of — the registry default of a key.
 *
 * Inputs:
 *   key — the key
 *
 * Output:
 *   borrowed static string, or NULL when the key has no default.
 */
static const gchar *
default_of(const gchar *key)
{
    for (gsize i = 0; i < G_N_ELEMENTS(config_defaults); i++) {
        if (strcmp(config_defaults[i].key, key) == 0) {
            return config_defaults[i].value;
        }
    }
    return NULL;
}

/*
 * task_config_get — read one setting, falling back to its default.
 * Inputs/output are documented in task_config.h.
 */
gchar *
task_config_get(const gchar *key)
{
    gchar *v = shared_config_get(config, key);
    return v != NULL || config == NULL ? v : g_strdup(default_of(key));
}

/*
 * task_config_get_bool — read a 0/1 setting.
 * Inputs/output are documented in task_config.h.
 */
gboolean
task_config_get_bool(const gchar *key)
{
    gchar   *v = task_config_get(key);
    gboolean b = v != NULL && strcmp(v, "0") != 0;

    g_free(v);
    return b;
}

/*
 * task_config_get_int — read an integer setting.
 * Inputs/output are documented in task_config.h.
 */
gint
task_config_get_int(const gchar *key)
{
    gchar *v = task_config_get(key);
    gint   n = v != NULL ? atoi(v) : 0;

    g_free(v);
    return n;
}

/*
 * task_config_set — change one setting and write the ini through.
 * Inputs are documented in task_config.h.
 */
void
task_config_set(const gchar *key, const gchar *value)
{
    shared_config_set(config, key, value);
}

/*
 * task_config_hold, task_config_release — save several changes at once.
 * Documented in task_config.h.
 */
void
task_config_hold(void)
{
    shared_config_hold(config);
}

void
task_config_release(void)
{
    shared_config_release(config);
}

/*
 * task_config_set_bool — write a 0/1 setting.
 * Inputs are documented in task_config.h.
 */
void
task_config_set_bool(const gchar *key, gboolean value)
{
    task_config_set(key, value ? "1" : "0");
}

/*
 * task_config_set_int — write an integer setting.
 * Inputs are documented in task_config.h.
 */
void
task_config_set_int(const gchar *key, gint value)
{
    gchar text[16];

    g_snprintf(text, sizeof text, "%d", value);
    task_config_set(key, text);
}
