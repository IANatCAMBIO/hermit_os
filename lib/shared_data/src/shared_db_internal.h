/* ===========================================================================
 * shared_db_internal.h — the seams under shared_db.h's path and location
 * logic, taking the directories as arguments so the tests can exercise them
 * on staged directories instead of the real ~/Library.
 *
 * Also the module's small helpers (error string, exec, scalar query,
 * file: URI, home directory, path tests) that this repository's own tools
 * and tests reuse instead of copying.
 *
 * Not for the apps: they call shared_db_path, shared_db_set_default_path
 * and shared_db_open, which supply the real home directory.  Conventions as
 * in shared_db.h (0 / -1 or NULL, optional malloc'd *err).
 * =========================================================================== */

#ifndef SHARED_DB_INTERNAL_H
#define SHARED_DB_INTERNAL_H

#include <sqlite3.h>
#include <stddef.h>
#include <stdint.h>

/*
 * shared_db_path_in — steps 2 and 3 of shared_db_path against `base_dir`
 * (the Hermit OS directory): the pointer file base_dir/location when it
 * exists, else base_dir/shared_data.db, creating base_dir 0700 if missing.
 *
 * Inputs:
 *   base_dir — absolute path of the directory holding the pointer file.
 *   err      — optional error out-param.
 *
 * Output:
 *   malloc'd absolute path; NULL on failure (unreadable pointer file, a
 *   pointer that is empty or relative, mkdir failed).
 */
char *shared_db_path_in(const char *base_dir, char **err);

/*
 * shared_db_set_default_path_in — shared_db_set_default_path against
 * `base_dir`: write base_dir/location atomically (temporary file, fsync,
 * rename), creating base_dir 0700 if missing; NULL removes it.
 *
 * Inputs:
 *   base_dir — absolute path of the directory holding the pointer file.
 *   path     — absolute database path, or NULL to remove the pointer.
 *   err      — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
int shared_db_set_default_path_in(const char *base_dir, const char *path,
                                  char **err);

/*
 * shared_db_location_check — may a database live at `path`?  Its directory
 * must exist and be on a local filesystem (statfs MNT_LOCAL), and the
 * resolved path must not be inside home's Library/Mobile Documents,
 * Library/CloudStorage, Dropbox or Google Drive.
 *
 * Inputs:
 *   path — absolute path of the database file (it need not exist yet).
 *   home — the home directory the cloud folders are relative to.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when the location is acceptable, -1 (with the reason) when not.
 */
int shared_db_location_check(const char *path, const char *home, char **err);

/*
 * shared_db_set_err — store a formatted, malloc'd message in *err (when
 * err is not NULL).  *err must not already hold a message.
 *
 * Inputs:
 *   err      — optional error out-param.
 *   fmt, ... — printf format and arguments.
 *
 * Output:
 *   always -1, so callers can `return shared_db_set_err(...)`.
 */
int shared_db_set_err(char **err, const char *fmt, ...)
    __attribute__((format(printf, 2, 3)));

/*
 * shared_db_exec_sql — run parameterless SQL (one or more statements).
 *
 * Inputs:
 *   sq  — open handle.
 *   sql — the SQL text.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (with SQLite's message).
 */
int shared_db_exec_sql(sqlite3 *sq, const char *sql, char **err);

/*
 * shared_db_file_uri — an SQLite "file:" URI for `path` with `query`
 * appended, every byte other than [A-Za-z0-9/._~-] percent-encoded.
 *
 * Inputs:
 *   path  — absolute file path.
 *   query — URI query string without the '?' (e.g. "immutable=1").
 *
 * Output:
 *   malloc'd URI (free it); NULL when out of memory.
 */
char *shared_db_file_uri(const char *path, const char *query);

/*
 * shared_db_query_i64 — the first column of the first row of a query
 * formatted with sqlite3_mprintf (so %q / %Q / %w quote).
 *
 * Inputs:
 *   sq       — open handle.
 *   value    — out: the value (0 when there is no row or it is NULL).
 *   err      — optional error out-param.
 *   fmt, ... — sqlite3_mprintf format and arguments.
 *
 * Output:
 *   0 on success, -1 on failure (with SQLite's message and the SQL).
 */
int shared_db_query_i64(sqlite3 *sq, int64_t *value, char **err,
                        const char *fmt, ...);

/*
 * shared_db_home_dir — the user's home directory from the password
 * database (getpwuid), never $HOME.
 *
 * Inputs:
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd absolute path; NULL when there is no entry for this user.
 */
char *shared_db_home_dir(char **err);

/*
 * shared_db_path_has_prefix — is `path` equal to directory `prefix` or
 * inside it?
 *
 * Inputs:
 *   path, prefix — absolute paths without a trailing '/'.
 *
 * Output:
 *   1 when inside (or equal), 0 when not.
 */
int shared_db_path_has_prefix(const char *path, const char *prefix);

/*
 * shared_db_path_in_home_dirs — is `path` inside one of `dirs` (relative
 * to `home`)?  `home` is tried as given and resolved, so a symlinked home
 * cannot hide a folder.  `path` should already be canonical
 * (shared_db_absolute_path).
 *
 * Inputs:
 *   path   — absolute, canonical path.
 *   home   — the home directory.
 *   dirs   — folder names relative to home (e.g. "Library/CloudStorage").
 *   n_dirs — how many.
 *
 * Output:
 *   the index of the first folder containing path; -1 when none does; -2
 *   when out of memory.
 */
int shared_db_path_in_home_dirs(const char *path, const char *home,
                                const char *const *dirs, size_t n_dirs);

/*
 * shared_db_absolute_path — `path` made absolute and canonical: realpath
 * of the file when it exists, else realpath of its directory plus its
 * name (the file need not exist).
 *
 * Inputs:
 *   path — file path, absolute or relative to the working directory.
 *   err  — optional error out-param.
 *
 * Output:
 *   malloc'd absolute path; NULL when its directory does not exist.
 */
char *shared_db_absolute_path(const char *path, char **err);

#endif /* SHARED_DB_INTERNAL_H */
