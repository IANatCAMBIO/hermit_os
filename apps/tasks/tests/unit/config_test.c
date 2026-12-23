/*
 * config_test.c — where the data lives (src/task_paths.h) and the settings
 * file (src/task_config.h): the default directory, the TASKS_DATA_DIR
 * override, the registry defaults and write-through.
 */

#include "check.h"
#include "identity.h"
#include "db.h"
#include "task_config.h"
#include "task_paths.h"

#include <pwd.h>
#include <string.h>
#include <sys/stat.h>

/*
 * home — the user's home directory, as the password database gives it.
 *
 * Output:
 *   borrowed static string.
 */
static const char *
home(void)
{
    return getpwuid(getuid())->pw_dir;
}

/*
 * ends_with — whether a string ends with a suffix.
 *
 * Inputs:
 *   s      — the string
 *   suffix — the wanted ending
 *
 * Output:
 *   non-zero when it does.
 */
static int
ends_with(const char *s, const char *suffix)
{
    size_t ls = strlen(s);
    size_t lx = strlen(suffix);

    return ls >= lx && strcmp(s + ls - lx, suffix) == 0;
}

/*
 * test_data_dir — the default location and the override.
 *
 * Inputs:
 *   scratch — a directory inside the sandbox
 */
static void
test_data_dir(const char *scratch)
{
    char *sandbox = strdup(getenv(TASK_DATA_DIR_ENV));

    /* No override: Application Support, never the XDG directory.  Only the
     * NAME is computed; task_data_dir does not create anything. */
    unsetenv(TASK_DATA_DIR_ENV);
    char *def = task_data_dir();
    check(def != NULL && strncmp(def, home(), strlen(home())) == 0,
          "data dir: default is under the home directory");
    check(def != NULL &&
          ends_with(def, "/Library/Application Support/" TASKS_DATA_DIR_NAME),
          "data dir: default is in ~/Library/Application Support");
    check(def != NULL && strstr(def, ".local/share") == NULL,
          "data dir: default is not the XDG data directory");
    free(def);

    /* An empty override counts as unset. */
    setenv(TASK_DATA_DIR_ENV, "", 1);
    char *empty = task_data_dir();
    check(empty != NULL && ends_with(empty, "/" TASKS_DATA_DIR_NAME),
          "data dir: an empty override is ignored");
    free(empty);

    /* The override wins, and a relative one is made absolute. */
    setenv(TASK_DATA_DIR_ENV, scratch, 1);
    char *over = task_data_dir();
    check(over != NULL && strcmp(over, scratch) == 0, "data dir: override wins");
    free(over);

    setenv(TASK_DATA_DIR_ENV, "relative/dir", 1);
    char *rel = task_data_dir();
    check(rel != NULL && rel[0] == '/' && ends_with(rel, "/relative/dir"),
          "data dir: a relative override becomes absolute");
    free(rel);

    setenv(TASK_DATA_DIR_ENV, "a/./b//../c/", 1);
    char *tidy = task_data_dir();
    check(tidy != NULL && ends_with(tidy, "/a/c") && strstr(tidy, "..") == NULL,
          "data dir: \".\", \"..\" and doubled slashes are collapsed");
    free(tidy);

    setenv(TASK_DATA_DIR_ENV, sandbox, 1);
    free(sandbox);
}

/*
 * test_config — defaults, write-through and reload.
 *
 * Inputs:
 *   scratch — a directory inside the sandbox
 */
static void
test_config(const char *scratch)
{
    char dir[1024];
    char ini[1100];
    struct stat sb;

    check(task_config_get(TASK_CFG_SHOW_COMPLETED) == NULL,
          "config: reads NULL before init");

    snprintf(dir, sizeof dir, "%s/cfg/nested", scratch);
    snprintf(ini, sizeof ini, "%s/tasks.ini", dir);
    setenv(TASK_DATA_DIR_ENV, dir, 1);

    check(task_config_init(), "config: init succeeds in the override directory");
    check(stat(dir, &sb) == 0 && S_ISDIR(sb.st_mode),
          "config: init creates the data directory (with parents)");
    check(strcmp(task_config_path(), ini) == 0,
          "config: the ini lives in the override directory");

    /* The database is not in the data directory: it is the shared file,
     * which HERMIT_SHARED_DB names (shared_db_path). */
    char *dbp = shared_db_path(NULL);
    check(dbp != NULL && strcmp(dbp, getenv(SHARED_DB_ENV_VAR)) == 0,
          "config: the shared database is the one HERMIT_SHARED_DB names");
    free(dbp);

    /* Registry defaults, with no file on disk. */
    check(stat(ini, &sb) != 0, "config: nothing is written until a value changes");
    check(task_config_get_bool(TASK_CFG_SHOW_COMPLETED), "config: show_completed defaults on");
    check(!task_config_get_bool(TASK_CFG_COMPACT), "config: compact_layout defaults off");
    check(task_config_get_bool(TASK_CFG_SIDEBAR_VISIBLE) && !task_config_get_bool(TASK_CFG_COMPACT_SIDEBAR),
          "config: the sidebar defaults shown in full mode and hidden in Compact");
    check(task_config_get_bool(TASK_CFG_KANBAN_SHADOW), "config: kanban_shadow defaults on");
    check(!task_config_get_bool(TASK_CFG_COL_STATUS), "config: the Status column defaults hidden");
    check(task_config_get_bool(TASK_CFG_COL_SCHEDULE) && !task_config_get_bool(TASK_CFG_COMPACT_COL_SCHEDULE),
          "config: the Scheduled column defaults shown in full mode and hidden in Compact");
    check(task_config_get_bool(TASK_CFG_SIDEBAR_COUNTS),
          "config: the sidebar's tag counts default on");
    check(task_config_get_int(TASK_CFG_WIN_W) == 980 &&
          task_config_get_int(TASK_CFG_WIN_H) == 640,
          "config: window size defaults to 980 x 640");
    check(task_config_get(TASK_CFG_LIST_SORT) == NULL, "config: a key with no default reads NULL");
    check(task_config_get_int(TASK_CFG_SIDEBAR_WIDTH) == 0,
          "config: an int with no default reads 0");
    check(!task_config_get_bool("no_such_key"), "config: an unknown bool reads FALSE");

    /* Write-through. */
    task_config_set_bool(TASK_CFG_SHOW_COMPLETED, FALSE);
    task_config_set_bool(TASK_CFG_SIDEBAR_COUNTS, FALSE);
    task_config_set_int(TASK_CFG_WIN_W, 1234);
    task_config_set("manual_order_list_7", "3,1,2");
    check(stat(ini, &sb) == 0, "config: a change writes the file");
    check(!task_config_get_bool(TASK_CFG_SHOW_COMPLETED), "config: a stored bool overrides the default");
    check(task_config_get_int(TASK_CFG_WIN_W) == 1234, "config: a stored int reads back");

    /* Reload from disk. */
    task_config_close();
    check(task_config_path() == NULL, "config: closed");
    check(task_config_init(), "config: init again");
    check(!task_config_get_bool(TASK_CFG_SHOW_COMPLETED), "config: bool survives a reload");
    check(!task_config_get_bool(TASK_CFG_SIDEBAR_COUNTS),
          "config: turning a default-on setting off survives a reload (tasks.ini)");
    check(task_config_get_int(TASK_CFG_WIN_W) == 1234, "config: int survives a reload");
    gchar *order = task_config_get("manual_order_list_7");
    check(order != NULL && strcmp(order, "3,1,2") == 0, "config: string survives a reload");
    g_free(order);

    /* Removing a key brings its default back; an empty value is unset. */
    task_config_set(TASK_CFG_SHOW_COMPLETED, NULL);
    check(task_config_get_bool(TASK_CFG_SHOW_COMPLETED), "config: a removed key reads as its default");
    task_config_set(TASK_CFG_WIN_W, "");
    check(task_config_get_int(TASK_CFG_WIN_W) == 980, "config: an empty value reads as the default");

    task_config_close();
}

/*
 * test_bad_file — a tasks.ini that is not one is kept, not overwritten.
 *
 * Inputs:
 *   scratch — a directory inside the sandbox
 */
static void
test_bad_file(const char *scratch)
{
    char dir[1024];
    char ini[1100];
    snprintf(dir, sizeof dir, "%s/bad", scratch);
    snprintf(ini, sizeof ini, "%s/tasks.ini", dir);
    mkdir(dir, 0755);
    g_file_set_contents(ini, "[tasks]\nwin_w=4321\nnot a setting\n", -1, NULL);
    setenv(TASK_DATA_DIR_ENV, dir, 1);

    check(task_config_init() && task_config_problem() != NULL, "bad file: the app starts, and can say so");
    check(task_config_get_int(TASK_CFG_WIN_W) == 980, "bad file: on the defaults");
    task_config_set_int(TASK_CFG_WIN_H, 700);
    gsize n    = 0;
    GDir *open = g_dir_open(dir, 0, NULL);
    for (const gchar *name; (name = g_dir_read_name(open)) != NULL; )
        n += g_str_has_prefix(name, "tasks.ini.bad-");
    g_dir_close(open);
    check(n == 1, "bad file: it is kept beside the new one");
    task_config_close();
}

/*
 * main — run the path and config tests.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    char scratch[1024];

    check_scratch_dir(scratch, sizeof scratch);
    test_data_dir(scratch);
    test_config(scratch);
    test_bad_file(scratch);
    return check_result();
}
