/*
 * browser_paths — where Browser keeps what is not in the shared database:
 * the downloaded filter lists, the compiled content rules and the
 * plugins.  Everything lives in ONE directory, answered by
 * browser_data_dir():
 *
 *   1. $BROWSER_DATA_DIR when it is set and not empty (the development and
 *      test sandbox: `make run` and `make test` always set it to a
 *      directory under dev/ in the source tree);
 *   2. otherwise ~/Library/Application Support/Hermit OS/<BROWSER_DATA_DIR_NAME>
 *      (the Hermit OS folder is the shared database's, shared_db.h).
 *
 * Plain C.  Strings returned here are malloc'd and freed with free().
 * Safe from any thread (nothing is cached).
 */

#ifndef BROWSER_PATHS_H
#define BROWSER_PATHS_H

#include <stddef.h>

/* Environment variable that redirects the data directory (see above).     */
#define BROWSER_DATA_DIR_ENV "BROWSER_DATA_DIR"

/* The subdirectories of the data directory.                                */
#define BROWSER_FILTERS_DIR "filters"   /* downloaded filter lists, <id>.txt  */
#define BROWSER_RULES_DIR   "rules"     /* WKContentRuleListStore's own files */
#define BROWSER_PLUGINS_DIR "plugins"   /* one folder per plugin              */

/* The open tabs, for a restore after a crash (session.h).                  */
#define BROWSER_SESSION_FILE "session.json"

/*
 * browser_data_dir — the data directory, created (with parents, 0700) when
 * missing.  A $BROWSER_DATA_DIR is taken as written and must be absolute.
 *
 * Output:
 *   new absolute path (free it), or NULL when the home directory cannot be
 *   determined, the variable is relative, or the directory cannot be made.
 */
char *browser_data_dir(void);

/*
 * browser_run_dir — where Browser's socket goes: the Hermit OS folder's
 * SHARED_DB_RUN_DIR_NAME, created when missing; a $BROWSER_DATA_DIR sandbox
 * keeps it in itself.
 *
 * Output:
 *   as for browser_data_dir.
 */
char *browser_run_dir(void);

/*
 * browser_set_error — fill an optional malloc'd error out-param with a
 * formatted message: the convention of every C module here (the caller
 * frees it).
 *
 * Inputs:
 *   err — the out-param, may be NULL
 *   fmt — printf format and arguments
 *
 * Output:
 *   always -1, so callers can `return browser_set_error(...)`.
 */
int browser_set_error(char **err, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

/*
 * browser_data_subdir — one of the subdirectories above, created when
 * missing.
 *
 * Inputs:
 *   name — BROWSER_FILTERS_DIR, BROWSER_RULES_DIR or BROWSER_PLUGINS_DIR
 *
 * Output:
 *   new absolute path (free it), or NULL as for browser_data_dir.
 */
char *browser_data_subdir(const char *name);

/*
 * browser_path_join — dir + "/" + name.
 *
 * Inputs:
 *   dir  — a directory path, not NULL
 *   name — the entry's name, not NULL
 *
 * Output:
 *   new path (free it), or NULL on allocation failure.
 */
char *browser_path_join(const char *dir, const char *name);

/*
 * browser_home_dir — the user's home directory, from the password database
 * (not $HOME, which a sandbox or a test may point elsewhere).
 *
 * Output:
 *   the path, owned by the C library (do not free), or NULL when unknown.
 */
const char *browser_home_dir(void);

/*
 * browser_trim — strip the whitespace around a run of bytes.
 *
 * Inputs:
 *   text — the bytes, not NULL
 *   len  — in: how many; out: how many remain
 *
 * Output:
 *   the first non-blank byte (text itself when every byte is blank).
 */
const char *browser_trim(const char *text, size_t *len);

/*
 * browser_trim_line — strip the whitespace (the line ending included)
 * around a NUL-terminated line, in place.
 *
 * Inputs:
 *   line — the line, not NULL; a NUL is written at its new end
 *
 * Output:
 *   the trimmed start, inside line.
 */
char *browser_trim_line(char *line);

/*
 * browser_grow — make room for one more item in a malloc'd array that
 * doubles when full: the growth step of every list the core builds.
 *
 * Inputs:
 *   items — in/out: the array (NULL while empty)
 *   cap   — in/out: how many fit
 *   count — how many are in use
 *   size  — one item's size in bytes
 *
 * Output:
 *   0 with room for items[count], or -1 when memory ran out (the array is
 *   left as it was).
 */
int browser_grow(void **items, size_t *cap, size_t count, size_t size);

/*
 * browser_read_file — the whole of a file as NUL-terminated bytes.
 *
 * Inputs:
 *   path — the file
 *   len  — optional out: the byte count (without the NUL)
 *
 * Output:
 *   malloc'd bytes (free them), or NULL when the file cannot be read.
 */
char *browser_read_file(const char *path, size_t *len);

/*
 * browser_write_file — write bytes to a file atomically: a temporary file
 * beside it, renamed over it, so a reader never sees a half-written file.
 *
 * Inputs:
 *   path — the file
 *   data — the bytes
 *   len  — how many
 *
 * Output:
 *   0 on success, -1 on failure (errno set).
 */
int browser_write_file(const char *path, const char *data, size_t len);

#endif /* BROWSER_PATHS_H */
