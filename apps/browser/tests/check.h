/*
 * check.h — the test harness shared by every test program: a failure
 * counter, a scratch directory inside the sandbox, and a way to let the
 * main queue run.  Plain C; each test is a main() that returns
 * check_result().
 *
 * Every test runs with BROWSER_DATA_DIR pointing into dev/ and
 * HERMIT_SHARED_DB naming a file beside it (the Makefile sets both).
 * check_scratch_dir refuses to run without them, so a test binary started
 * by hand cannot touch the per-user database or the per-user browser
 * folder.  It then points both variables into a fresh scratch directory.
 */

#ifndef TESTS_CHECK_H
#define TESTS_CHECK_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "browser_paths.h"
#include "shared_db.h"

static int check_failures;

/*
 * check — record one assertion.
 *
 * Inputs:
 *   ok   — the condition that should hold
 *   what — what was being checked, printed either way
 */
static inline void
check(int ok, const char *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) {
        check_failures++;
    }
}

/*
 * check_str — record one string comparison, printing both on failure.
 *
 * Inputs:
 *   got  — what came out (NULL allowed)
 *   want — what should have
 *   what — what was being checked
 */
static inline void
check_str(const char *got, const char *want, const char *what)
{
    int ok = got != NULL && want != NULL ? strcmp(got, want) == 0 : got == want;
    check(ok, what);
    if (!ok) {
        printf("     got  %s\n     want %s\n", got != NULL ? got : "(null)", want != NULL ? want : "(null)");
    }
}

/*
 * check_result — the test program's exit status.
 *
 * Output:
 *   0 when every check passed, 1 otherwise.
 */
static inline int
check_result(void)
{
    if (check_failures > 0) {
        printf("%d check(s) failed\n", check_failures);
    }
    return check_failures > 0 ? 1 : 0;
}

/*
 * check_scratch_dir — make a fresh, empty directory for one test to work
 * in, inside the sandbox the Makefile named, and point BROWSER_DATA_DIR and
 * HERMIT_SHARED_DB into it.  Exits with status 2 when the variables are not
 * set to a sandbox under a dev/ folder, or the directory cannot be made.
 *
 * Inputs:
 *   buf  — receives the directory's absolute path
 *   size — size of buf
 */
static inline void
check_scratch_dir(char *buf, size_t size)
{
    const char *data   = getenv(BROWSER_DATA_DIR_ENV);
    const char *shared = getenv(SHARED_DB_ENV_VAR);
    char        path[1200];

    if (data == NULL || data[0] != '/' || strstr(data, "/dev/") == NULL || shared == NULL
        || strstr(shared, "/dev/") == NULL || strstr(data, "/..") != NULL) {
        fprintf(stderr, "%s and %s must name a sandbox under dev/; run the tests with `make test`\n",
                BROWSER_DATA_DIR_ENV, SHARED_DB_ENV_VAR);
        exit(2);
    }
    mkdir(data, 0700);                        /* the Makefile makes its parent */
    snprintf(buf, size, "%s/scratch-XXXXXX", data);
    if (mkdtemp(buf) == NULL) {
        perror(buf);
        exit(2);
    }
    snprintf(path, sizeof path, "%s/%s", buf, SHARED_DB_FILE_NAME);
    setenv(SHARED_DB_ENV_VAR, path, 1);
    snprintf(path, sizeof path, "%s/browser", buf);
    setenv(BROWSER_DATA_DIR_ENV, path, 1);
}

/*
 * check_spin — run the main run loop (and so the main dispatch queue) for a
 * while, letting timers and queued callbacks fire.
 *
 * Inputs:
 *   seconds — how long to run
 */
static inline void
check_spin(double seconds)
{
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, false);
}

/*
 * check_wait — spin the run loop until a condition holds, or give up.
 *
 * Inputs:
 *   done  — the condition
 *   limit — how many seconds to allow
 *
 * Output:
 *   whether the condition held in time.
 */
static inline int
check_wait(int (^done)(void), double limit)
{
    CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + limit;
    while (!done() && CFAbsoluteTimeGetCurrent() < deadline) {
        check_spin(0.05);
    }
    return done();
}

#endif /* TESTS_CHECK_H */
