/*
 * test_check.h — the harness every Hermit OS test program shares: one line
 * per check ("ok  " or "FAIL"), a failure count that becomes the exit
 * status, and ways to let the main run loop turn.  Plain C and Objective-C.
 * Each test is a program of its own: a main() that returns check_result().
 *
 * What only one app's tests need (its sandbox guard, its fixtures) is in
 * that app's tests/check.h, which includes this file.
 */

#ifndef TEST_CHECK_H
#define TEST_CHECK_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

/* Two forms of one check: with C strings and, in Objective-C, NSStrings. */
#define CHECK_FORM static inline __attribute__((overloadable))

static int check_failures;

/*
 * check — record one assertion and print it.
 *
 * Inputs:
 *   ok   — the condition that should hold
 *   what — what was checked, printed either way
 *
 * Output:
 *   ok, so a caller can skip checks that depend on this one.
 */
CHECK_FORM bool
check(bool ok, const char *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) {
        check_failures++;
    }
    return ok;
}

/*
 * check_str — record that a string came out as expected, printing both when
 * it did not.  Two NULLs are equal.
 *
 * Inputs:
 *   got  — what came out (NULL allowed)
 *   want — what should have (NULL allowed)
 *   what — what was checked
 *
 * Output:
 *   whether they were equal.
 */
CHECK_FORM bool
check_str(const char *got, const char *want, const char *what)
{
    bool ok = got != NULL && want != NULL ? strcmp(got, want) == 0 : got == want;
    check(ok, what);
    if (!ok) {
        printf("     got  %s\n     want %s\n", got != NULL ? got : "(null)", want != NULL ? want : "(null)");
    }
    return ok;
}

#ifdef __OBJC__
/* check, with an NSString: see above. */
CHECK_FORM bool
check(bool ok, NSString *what)
{
    return check(ok, what.UTF8String);
}

/* check_str, with NSStrings: see above. */
CHECK_FORM bool
check_str(NSString *got, NSString *want, NSString *what)
{
    return check_str(got.UTF8String, want.UTF8String, what.UTF8String);
}
#endif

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
static inline bool
check_wait(bool (^done)(void), double limit)
{
    CFAbsoluteTime deadline = CFAbsoluteTimeGetCurrent() + limit;
    while (!done() && CFAbsoluteTimeGetCurrent() < deadline) {
        check_spin(0.02);
    }
    return done();
}

/*
 * check_pump — check_wait for a flag that a callback sets.
 *
 * Inputs:
 *   done    — the flag; NULL to simply run for `seconds`
 *   seconds — the longest to wait
 *
 * Output:
 *   whether *done was set in time.
 */
static inline bool
check_pump(const bool *done, double seconds)
{
    return check_wait(^bool { return done != NULL && *done; }, seconds);
}

#endif /* TEST_CHECK_H */
