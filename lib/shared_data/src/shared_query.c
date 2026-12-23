/*
 * shared_query.c — see shared_query.h.
 */

#include "shared_query.h"

#include <stdio.h>
#include <stdlib.h>

/* shared_db_run — documented in shared_query.h.                            */
bool
shared_db_run(shared_db *db, const char *sql)
{
    char *why = NULL;                /* SQLite's message                    */
    if (sqlite3_exec(shared_db_handle(db), sql, NULL, NULL, &why) != SQLITE_OK) {
        fprintf(stderr, "db: %s (in: %.80s)\n", why != NULL ? why : "?", sql);
        sqlite3_free(why);
        return false;
    }
    return true;
}

/* shared_db_prepare — documented in shared_query.h.                        */
sqlite3_stmt *
shared_db_prepare(shared_db *db, const char *sql)
{
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(shared_db_handle(db), sql, -1, &st, NULL) != SQLITE_OK) {
        fprintf(stderr, "db: %s (in: %.80s)\n", sqlite3_errmsg(shared_db_handle(db)), sql);
        return NULL;
    }
    return st;
}

/* shared_db_finish — documented in shared_query.h.                         */
bool
shared_db_finish(shared_db *db, sqlite3_stmt *st)
{
    if (st == NULL) {
        return false;                /* shared_db_prepare has said why      */
    }
    bool ok = sqlite3_step(st) == SQLITE_DONE;
    if (!ok) {
        fprintf(stderr, "db: %s (in: %.80s)\n", sqlite3_errmsg(shared_db_handle(db)), sqlite3_sql(st));
    }
    sqlite3_finalize(st);
    return ok;
}

/* shared_db_join — documented in shared_query.h.                           */
bool
shared_db_join(shared_db *db, bool *own)
{
    char *why = NULL;                /* the module's message                */

    *own = false;
    if (sqlite3_get_autocommit(shared_db_handle(db)) == 0) {
        return true;
    }
    if (shared_db_begin(db, &why) != 0) {
        fprintf(stderr, "db: cannot begin a transaction: %s\n", why != NULL ? why : "?");
        free(why);
        return false;
    }
    *own = true;
    return true;
}

/* shared_db_leave — documented in shared_query.h.                          */
bool
shared_db_leave(shared_db *db, bool own, bool ok)
{
    char *why = NULL;                /* the module's message                */

    if (!own) {
        return ok;
    }
    if (!ok) {
        shared_db_rollback(db);
        return false;
    }
    if (shared_db_commit(db, &why) != 0) {
        fprintf(stderr, "db: cannot commit: %s\n", why != NULL ? why : "?");
        free(why);
        return false;
    }
    return true;
}
