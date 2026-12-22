/*
 * check.h — the assertion harness the unit tests share: one check() per
 * assertion, and a summary that is the test's exit status.  Each test is
 * its own program, so the counters live here, once per program.
 */
#ifndef CHECK_H
#define CHECK_H

#include <stdio.h>

static int g_failures;
static int g_checks;

/*
 * check — record one assertion.
 *
 * Inputs:
 *   ok   — non-zero if the assertion held
 *   what — what was being asserted, printed when it did not
 * Output:
 *   none; increments the failure count on a miss.
 */
static void
check(int ok, const char *what)
{
    g_checks++;
    if (!ok) {
        g_failures++;
        printf("  FAIL  %s\n", what);
    }
}

/*
 * check_summary — print the totals.
 *
 * Output:
 *   0 if every check passed, 1 otherwise: the test's exit status.
 */
static int
check_summary(void)
{
    printf("%d checks, %d failed\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}

#endif /* CHECK_H */
