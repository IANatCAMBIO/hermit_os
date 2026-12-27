/*
 * shared_attachments.c — see shared_attachments.h.
 */

#include "shared_attachments.h"

/* shared_attachments_moved — documented in shared_attachments.h.  The
 * prefix is compared with substr, not LIKE, which ignores case and takes
 * the % and _ of a file's name as wildcards.                               */
int
shared_attachments_moved(shared_db *db, const char *from, const char *to)
{
    sqlite3_stmt *st = shared_db_prepare(db,
        "UPDATE attachments SET path = ?2 || substr(path, length(?1) + 1)"
        " WHERE path = ?1 OR substr(path, 1, length(?1) + 1) = ?1 || '/'");

    if (st != NULL) {
        sqlite3_bind_text(st, 1, from, -1, SQLITE_TRANSIENT);
        sqlite3_bind_text(st, 2, to, -1, SQLITE_TRANSIENT);
    }
    return shared_db_finish(db, st) ? sqlite3_changes(shared_db_handle(db)) : -1;
}
