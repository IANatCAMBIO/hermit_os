/*
 * check.h — what Drives' tests share: the guard that keeps them off the real
 * home folder.
 */
#ifndef DRIVES_CHECK_H
#define DRIVES_CHECK_H

#include "test_check.h"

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

#endif /* DRIVES_CHECK_H */
