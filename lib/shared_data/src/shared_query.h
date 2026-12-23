/*
 * shared_query.h — running statements on the shared database: what an
 * app's own database code needs around every one.  A failure is written to
 * stderr with SQLite's message, never lost, and reported in the result.
 *
 * Browser and the Database Manager show their errors to the user, so they
 * use shared_db.h directly.
 */

#ifndef SHARED_QUERY_H
#define SHARED_QUERY_H

#include <stdbool.h>

#include "shared_db.h"

/*
 * shared_db_run — run one or more statements that take no parameters and
 * give no rows.
 *
 * Inputs:
 *   db  — open connection
 *   sql — the statements
 *
 * Output:
 *   whether all of them ran.
 */
bool shared_db_run(shared_db *db, const char *sql);

/*
 * shared_db_prepare — compile a statement.
 *
 * Inputs:
 *   db  — open connection
 *   sql — one statement
 *
 * Output:
 *   the statement (sqlite3_finalize), or NULL on a failure.
 */
sqlite3_stmt *shared_db_prepare(shared_db *db, const char *sql);

/*
 * shared_db_finish — run a bound statement that gives no rows, and
 * finalize it.
 *
 * Inputs:
 *   db — the connection it was prepared on
 *   st — the statement; NULL (it did not compile) counts as a failure
 *
 * Output:
 *   whether it completed.
 */
bool shared_db_finish(shared_db *db, sqlite3_stmt *st);

/*
 * shared_db_join — make sure a write transaction is open: the caller's when
 * there is one, so that several writes are one transaction, else a new one
 * (shared_db_begin).  Pairs with shared_db_leave.
 *
 * Inputs:
 *   db  — open connection
 *   own — out: whether this call began the transaction
 *
 * Output:
 *   whether a transaction is open.
 */
bool shared_db_join(shared_db *db, bool *own);

/*
 * shared_db_leave — end what shared_db_join began: commit, or roll back
 * when `ok` is false or the commit fails.  A joined transaction is left to
 * its owner, who learns of a failure from the result.
 *
 * Inputs:
 *   db  — the connection
 *   own — shared_db_join's `own`
 *   ok  — whether everything inside succeeded
 *
 * Output:
 *   whether everything succeeded and, when owned, was committed.
 */
bool shared_db_leave(shared_db *db, bool own, bool ok);

#endif /* SHARED_QUERY_H */
