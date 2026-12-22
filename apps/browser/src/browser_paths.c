/*
 * browser_paths.c — see browser_paths.h.
 */

#include "browser_paths.h"
#include "identity.h"
#include "shared_db.h"

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * mkdir_p — create a directory and its parents, 0700, like `mkdir -p`.
 *
 * Inputs:
 *   path — absolute directory path
 *
 * Output:
 *   0 when the directory exists afterwards, -1 on failure.
 */
static int
mkdir_p(const char *path)
{
    char  *copy = strdup(path);
    if (copy == NULL) {
        return -1;
    }
    for (char *p = copy + 1; *p != '\0'; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(copy, 0700) != 0 && errno != EEXIST) {
                free(copy);
                return -1;
            }
            *p = '/';
        }
    }
    int rc = mkdir(copy, 0700) == 0 || errno == EEXIST ? 0 : -1;
    free(copy);
    return rc;
}

/*
 * hermit_subdir — $BROWSER_DATA_DIR, or a folder of the Hermit OS folder,
 * created when missing.
 *
 * Inputs:
 *   relative — the folder, from the home directory
 *
 * Output:
 *   as for browser_data_dir.
 */
static char *
hermit_subdir(const char *relative)
{
    const char *env = getenv(BROWSER_DATA_DIR_ENV);
    char       *dir = NULL;

    if (env != NULL && env[0] != '\0') {
        if (env[0] != '/') {
            return NULL;
        }
        dir = strdup(env);
    } else {
        const char *home = browser_home_dir();
        if (home == NULL) {
            return NULL;
        }
        dir = browser_path_join(home, relative);
    }
    if (dir != NULL && mkdir_p(dir) != 0) {
        free(dir);
        return NULL;
    }
    return dir;
}

/* browser_data_dir — see browser_paths.h.                                   */
char *
browser_data_dir(void)
{
    return hermit_subdir(SHARED_DB_DIR_RELATIVE "/" BROWSER_DATA_DIR_NAME);
}

/* browser_run_dir — see browser_paths.h.                                    */
char *
browser_run_dir(void)
{
    return hermit_subdir(SHARED_DB_DIR_RELATIVE "/" SHARED_DB_RUN_DIR_NAME);
}

/* browser_data_subdir — see browser_paths.h.                                */
char *
browser_data_subdir(const char *name)
{
    char *dir = browser_data_dir();
    if (dir == NULL) {
        return NULL;
    }
    char *sub = browser_path_join(dir, name);
    free(dir);
    if (sub != NULL && mkdir_p(sub) != 0) {
        free(sub);
        return NULL;
    }
    return sub;
}

/* browser_path_join — see browser_paths.h.                                  */
char *
browser_path_join(const char *dir, const char *name)
{
    size_t n   = strlen(dir) + 1 + strlen(name) + 1;
    char  *out = malloc(n);
    if (out != NULL) {
        snprintf(out, n, "%s/%s", dir, name);
    }
    return out;
}

/* browser_home_dir — see browser_paths.h.                                   */
const char *
browser_home_dir(void)
{
    struct passwd *pw = getpwuid(getuid());
    return pw != NULL ? pw->pw_dir : NULL;
}

/* browser_trim — see browser_paths.h.                                       */
const char *
browser_trim(const char *text, size_t *len)
{
    while (*len > 0 && isspace((unsigned char)text[0])) {
        text++;
        (*len)--;
    }
    while (*len > 0 && isspace((unsigned char)text[*len - 1])) {
        (*len)--;
    }
    return text;
}

/* browser_trim_line — see browser_paths.h.                                  */
char *
browser_trim_line(char *line)
{
    size_t n     = strlen(line);
    char  *start = line + (browser_trim(line, &n) - line);
    start[n] = '\0';
    return start;
}

/* browser_grow — see browser_paths.h.                                       */
int
browser_grow(void **items, size_t *cap, size_t count, size_t size)
{
    if (count < *cap) {
        return 0;
    }
    size_t n     = *cap == 0 ? 16 : *cap * 2;
    void  *grown = realloc(*items, n * size);
    if (grown == NULL) {
        return -1;
    }
    *items = grown;
    *cap   = n;
    return 0;
}

/* browser_read_file — see browser_paths.h.                                  */
char *
browser_read_file(const char *path, size_t *len)
{
    FILE *f = fopen(path, "rb");
    if (f == NULL) {
        return NULL;
    }
    struct stat st;
    if (fstat(fileno(f), &st) != 0 || st.st_size < 0) {
        fclose(f);
        return NULL;
    }
    size_t size = (size_t)st.st_size;
    char  *data = malloc(size + 1);
    if (data == NULL || fread(data, 1, size, f) != size) {
        free(data);
        fclose(f);
        return NULL;
    }
    fclose(f);
    data[size] = '\0';
    if (len != NULL) {
        *len = size;
    }
    return data;
}

/* browser_write_file — see browser_paths.h.                                 */
int
browser_write_file(const char *path, const char *data, size_t len)
{
    size_t n   = strlen(path) + sizeof ".XXXXXX";
    char  *tmp = malloc(n);
    if (tmp == NULL) {
        return -1;
    }
    snprintf(tmp, n, "%s.XXXXXX", path);
    int fd = mkstemp(tmp);
    if (fd < 0) {
        free(tmp);
        return -1;
    }
    int rc = 0;
    size_t done = 0;
    while (rc == 0 && done < len) {
        ssize_t w = write(fd, data + done, len - done);
        if (w < 0) {
            rc = -1;
        } else {
            done += (size_t)w;
        }
    }
    if (rc == 0 && fsync(fd) != 0) {
        rc = -1;
    }
    if (close(fd) != 0 && rc == 0) {
        rc = -1;
    }
    if (rc == 0 && rename(tmp, path) != 0) {
        rc = -1;
    }
    /* The cleanup must not hide why it failed: errno is the caller's. */
    int saved = errno;
    if (rc != 0) {
        unlink(tmp);
    }
    free(tmp);
    errno = saved;
    return rc;
}

/*
 * browser_set_error — see browser_paths.h.
 */
int
browser_set_error(char **err, const char *fmt, ...)
{
    if (err != NULL) {
        va_list ap;
        va_start(ap, fmt);
        if (vasprintf(err, fmt, ap) < 0) {
            *err = NULL;
        }
        va_end(ap);
    }
    return -1;
}
