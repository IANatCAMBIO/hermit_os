/* ===========================================================================
 * config.c — the data-directory policy and the notes.ini settings
 * (see config.h)
 *
 * The ini itself is the shared library's (shared_config.h).
 * =========================================================================== */

#include "config.h"
#include "identity.h"
#include "shared_config.h"

#include <glib/gstdio.h>

#include <errno.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* The one group every key lives under.                                      */
#define CONFIG_GROUP "notes"

/* Where the default data directory sits under the home directory.           */
#define DATA_DIR_PARENT "Library/Application Support"

static shared_config *config = NULL;       /* the settings, once loaded      */

/*
 * path_join — "<dir>/<name>" as a new string.
 *
 * Inputs:
 *   dir  — a directory path with no trailing slash
 *   name — what to append
 *
 * Output: a new string; free() it.
 */
static char *
path_join(const char *dir, const char *name)
{
    size_t len  = strlen(dir) + 1 + strlen(name) + 1;
    char  *path = malloc(len);
    snprintf(path, len, "%s/%s", dir, name);
    return path;
}

/*
 * paths_fatal — the data directory cannot be determined.  Guessing would
 * mean reading or writing somewhere the user did not choose, which is the
 * one thing this module exists to prevent, so the process stops.
 *
 * Inputs:
 *   why — what went wrong, for stderr
 *
 * Output: does not return (exit status 2).
 */
static void
paths_fatal(const char *why)
{
    fprintf(stderr, "notes: cannot locate the data directory: %s\n", why);
    exit(2);
}

/*
 * on_paths_data_dir — see config.h.
 */
char *
on_paths_data_dir(void)
{
    const char *override = getenv(ON_DATA_DIR_ENV);
    if (override != NULL && override[0] != '\0') {
        if (override[0] == '/') {
            return strdup(override);
        }
        char cwd[PATH_MAX];
        if (getcwd(cwd, sizeof cwd) == NULL) {
            paths_fatal("no current directory for a relative " ON_DATA_DIR_ENV);
        }
        return path_join(cwd, override);
    }

    /* The password database, not $HOME: the default must not move because
     * a shell or a test harness exported a different home.                 */
    const struct passwd *pw = getpwuid(getuid());
    if (pw == NULL || pw->pw_dir == NULL) {
        paths_fatal("this user has no home directory");
    }
    char *parent = path_join(pw->pw_dir, DATA_DIR_PARENT);
    char *dir    = path_join(parent, ON_DATA_DIR_NAME);
    free(parent);
    return dir;
}

/*
 * on_paths_data_file — see config.h.
 */
char *
on_paths_data_file(const char *name)
{
    char *dir  = on_paths_data_dir();
    char *path = path_join(dir, name);
    free(dir);
    return path;
}

/*
 * on_app_config_init — see config.h.
 */
void
on_app_config_init(void)
{
    if (config != NULL) {
        return;                      /* already resolved and loaded          */
    }
    char *dir = on_paths_data_dir();
    if (g_mkdir_with_parents(dir, 0700) != 0) {
        fprintf(stderr, "notes: cannot create the data directory %s: %s\n",
                dir, strerror(errno));
    }
    free(dir);

    char *path = on_paths_data_file(ON_CONFIG_FILENAME);
    config = shared_config_open(path, CONFIG_GROUP);
    free(path);
}

/*
 * on_app_config_problem — see config.h.
 */
const gchar *
on_app_config_problem(void)
{
    return config != NULL ? shared_config_problem(config) : NULL;
}

/*
 * on_app_config_get — see config.h.
 */
gchar *
on_app_config_get(const gchar *key)
{
    return shared_config_get(config, key);
}

/*
 * on_app_config_get_bool — see config.h.
 */
gboolean
on_app_config_get_bool(const gchar *key, gboolean def)
{
    gchar   *v = on_app_config_get(key);
    gboolean r = (v == NULL) ? def : g_strcmp0(v, "0") != 0;
    g_free(v);
    return r;
}

/*
 * on_app_config_set — see config.h.
 */
void
on_app_config_set(const gchar *key, const gchar *value)
{
    shared_config_set(config, key, value);
}

/*
 * on_app_config_hold, on_app_config_release — see config.h.
 */
void
on_app_config_hold(void)
{
    shared_config_hold(config);
}

void
on_app_config_release(void)
{
    shared_config_release(config);
}

/*
 * on_app_config_get_size — see config.h.
 */
void
on_app_config_get_size(const gchar *key_w, const gchar *key_h,
                       gint *w, gint *h)
{
    gchar *w_str = on_app_config_get(key_w);
    gchar *h_str = on_app_config_get(key_h);
    if (w_str != NULL && h_str != NULL) {
        gint pw = (gint)g_ascii_strtoll(w_str, NULL, 10);
        gint ph = (gint)g_ascii_strtoll(h_str, NULL, 10);
        if (pw > 0 && ph > 0) {
            *w = pw;
            *h = ph;
        }
    }
    g_free(w_str);
    g_free(h_str);
}

/*
 * on_app_config_get_int — see config.h.
 */
gint
on_app_config_get_int(const gchar *key, gint def)
{
    gchar *str = on_app_config_get(key);
    gchar *end = NULL;
    gint   value = def;
    if (str != NULL) {
        gint64 parsed = g_ascii_strtoll(str, &end, 10);
        if (end != str && *end == '\0') value = (gint)parsed;
    }
    g_free(str);
    return value;
}

/*
 * on_app_config_set_int — see config.h.
 */
void
on_app_config_set_int(const gchar *key, gint value)
{
    gchar num[24];
    g_snprintf(num, sizeof num, "%d", value);
    on_app_config_set(key, num);
}

/*
 * on_app_config_set_size — see config.h.
 */
void
on_app_config_set_size(const gchar *key_w, const gchar *key_h, gint w, gint h)
{
    on_app_config_hold();
    on_app_config_set_int(key_w, w);
    on_app_config_set_int(key_h, h);
    on_app_config_release();
}
