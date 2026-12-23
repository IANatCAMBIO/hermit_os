/* ===========================================================================
 * check.h — the test harness: a failure counter, the sandbox guard and a
 * run-loop pump
 *
 * Each test is a plain main() that calls check() for every expectation
 * and returns check_result().  Every test runs with HERMIT_SHARED_DB
 * naming a file under dev/test/ (the Makefile sets it): check_sandbox()
 * refuses to run otherwise, so a test started by hand can never touch the
 * per-user database in ~/Library/Application Support/Hermit OS.
 * =========================================================================== */

#ifndef CDB_TEST_CHECK_H
#define CDB_TEST_CHECK_H

#include <stdlib.h>

#include "shared_db.h"
#include "test_check.h"

/*
 * check_sandbox — the database file the test may use, from the
 * environment.
 *
 * Output: the path `make test` set in HERMIT_SHARED_DB.  Exits with status
 *         2 when it is unset, is not an absolute path under a dev/test/
 *         folder, or climbs out of one with "..".
 */
static inline const char *
check_sandbox(void)
{
    const char *db = getenv(SHARED_DB_ENV_VAR);
    if (db == NULL || db[0] != '/' || strstr(db, "/dev/test/") == NULL || strstr(db, "..") != NULL) {
        fprintf(stderr, "refusing to run: %s must name a file under dev/test/ "
                        "(run the tests with `make test`)\n", SHARED_DB_ENV_VAR);
        exit(2);
    }
    return db;
}

#endif /* CDB_TEST_CHECK_H */
