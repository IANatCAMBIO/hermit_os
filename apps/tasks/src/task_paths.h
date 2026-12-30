/*
 * task_paths — where this program keeps its data.
 *
 * Everything the app stores per user but the database (the ini) lives in ONE
 * directory, answered by task_data_dir():
 *
 *   1. $TASKS_DATA_DIR when it is set and not empty (the development and
 *      test sandbox: `make run`, `make seed` and `make test` always set it
 *      to a directory under dev/ in the source tree);
 *   2. otherwise ~/Library/Application Support/<TASKS_DATA_DIR_NAME>.
 *
 * Plain C, no GLib: strings returned here are malloc'd and freed with
 * free().  Safe from any thread (nothing is cached).
 */

#ifndef TASK_PATHS_H
#define TASK_PATHS_H

#include <stdbool.h>

/* Environment variable that redirects the data directory (see above). */
#define TASK_DATA_DIR_ENV "TASKS_DATA_DIR"

/*
 * task_data_dir — the directory holding the database and the ini.
 *
 * The directory is NOT created here; task_data_dir_ensure does that.  A
 * $TASKS_DATA_DIR is made absolute against the current directory and has
 * its "." and ".." collapsed, so the answer does not change if the process
 * later changes directory and every user of the path reads it the same way.
 *
 * Output:
 *   new absolute path (free it), or NULL when the home directory cannot be
 *   determined or memory runs out.
 */
char *task_data_dir(void);

/*
 * task_data_dir_ensure — task_data_dir(), created (with parents) if missing.
 *
 * Output:
 *   new absolute path (free it), or NULL when the directory cannot be
 *   determined or created.
 */
char *task_data_dir_ensure(void);

#endif /* TASK_PATHS_H */
