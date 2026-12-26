/*
 * check.h — what Pomodoro's tests share: the guard that keeps them off the
 * real options.
 */
#ifndef POMODORO_CHECK_H
#define POMODORO_CHECK_H

#include "test_check.h"

#ifdef __OBJC__
/*
 * check_sandbox — stop the test program unless its home folder is a scratch
 * one: `make` gives each test one under dev/test.
 */
static inline void
check_sandbox(void)
{
    if ([NSHomeDirectory() rangeOfString:@"/dev/test/"].location == NSNotFound) {
        printf("FAIL the home folder is not a scratch one: run the tests with make\n");
        exit(1);
    }
}
#endif

#endif /* POMODORO_CHECK_H */
