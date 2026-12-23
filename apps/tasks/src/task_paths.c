#include "task_paths.h"
#include "identity.h"

#include <errno.h>
#include <limits.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * join — "<a>/<b>" as a new string.
 *
 * Inputs:
 *   a — leading part, not NULL
 *   b — trailing part, not NULL
 *
 * Output:
 *   new string (free it), or NULL when memory runs out.
 */
static char *
join(const char *a, const char *b)
{
    char *out = NULL;

    if (asprintf(&out, "%s/%s", a, b) < 0) return NULL;
    return out;
}

/*
 * home_dir — the user's home directory from the password database, so a
 * changed $HOME cannot move the default data directory.  $HOME is only the fallback for an account with no
 * password entry.
 *
 * Output:
 *   new string (free it), or NULL when neither source has an answer.
 */
static char *
home_dir(void)
{
    struct passwd  pw;
    struct passwd *found = NULL;
    char           buf[4096];

    if (getpwuid_r(getuid(), &pw, buf, sizeof buf, &found) == 0 &&
        found != NULL && found->pw_dir != NULL && found->pw_dir[0] != '\0') {
        return strdup(found->pw_dir);
    }
    const char *env = getenv("HOME");
    return env != NULL && env[0] != '\0' ? strdup(env) : NULL;
}

/*
 * normalized — an absolute path with "//", "." and ".." collapsed by the
 * rules of the text alone, no file system consulted.  This is how SQLite
 * reads a path (it tolerates ".." after a component that does not exist),
 * and it is what creating missing directories turns a path into.
 *
 * Inputs:
 *   abs — an absolute path
 *
 * Output:
 *   new string (free it), "/" at least; NULL when memory runs out.
 */
static char *
normalized(const char *abs)
{
    char *out = malloc(strlen(abs) + 2);
    if (out == NULL) return NULL;

    size_t len = 0;                      /* out[0..len) is the result so far */
    for (const char *p = abs; *p != '\0'; ) {
        while (*p == '/') p++;
        const char *name = p;
        while (*p != '\0' && *p != '/') p++;
        size_t n = (size_t)(p - name);

        if (n == 0 || (n == 1 && name[0] == '.')) continue;
        if (n == 2 && name[0] == '.' && name[1] == '.') {
            while (len > 0 && out[len - 1] != '/') len--;   /* drop a name */
            if (len > 0) len--;                             /* and its '/' */
            continue;
        }
        out[len++] = '/';
        memcpy(out + len, name, n);
        len += n;
    }
    if (len == 0) out[len++] = '/';
    out[len] = '\0';
    return out;
}

/*
 * absolute — `path` made absolute against the current directory, otherwise
 * exactly as written.
 *
 * Inputs:
 *   path — absolute or relative path, not NULL
 *
 * Output:
 *   new string (free it), or NULL on failure.
 */
static char *
absolute(const char *path)
{
    char cwd[PATH_MAX];

    if (path[0] == '/') return strdup(path);
    if (getcwd(cwd, sizeof cwd) == NULL) return NULL;
    return join(cwd, path);
}

/*
 * task_data_dir — the data directory, not created.
 * Inputs/output are documented in task_paths.h.
 */
char *
task_data_dir(void)
{
    const char *env = getenv(TASK_DATA_DIR_ENV);
    if (env != NULL && env[0] != '\0') {
        char *abs = absolute(env);
        char *dir = abs != NULL ? normalized(abs) : NULL;
        free(abs);
        return dir;
    }

    char *home = home_dir();
    if (home == NULL) return NULL;

    char *dir = join(home, "Library/Application Support/" TASKS_DATA_DIR_NAME);
    free(home);
    return dir;
}

/*
 * make_dirs — create `path` and any missing parents (mode 0755).
 *
 * Inputs:
 *   path — absolute directory path; modified in place and restored
 *
 * Output:
 *   0 on success (or already present), -1 with errno set on failure.
 */
static int
make_dirs(char *path)
{
    for (char *p = path + 1; ; p++) {
        if (*p != '/' && *p != '\0') continue;
        char saved = *p;
        *p = '\0';
        int rc = mkdir(path, 0755);
        *p = saved;
        if (rc != 0 && errno != EEXIST) return -1;
        if (saved == '\0') return 0;
    }
}

/*
 * task_data_dir_ensure — the data directory, created if missing.
 * Inputs/output are documented in task_paths.h.
 */
char *
task_data_dir_ensure(void)
{
    char *dir = task_data_dir();

    if (dir != NULL && make_dirs(dir) != 0) {
        free(dir);
        return NULL;
    }
    return dir;
}
