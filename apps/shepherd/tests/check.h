/*
 * check.h — what Shepherd's tests share: the guard that keeps them off the
 * real ~/.claude, and writing a made-up one.
 */
#ifndef SHEPHERD_CHECK_H
#define SHEPHERD_CHECK_H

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

/*
 * check_write — write a file in the scratch home folder, making its folders.
 *
 * Inputs:
 *   relative — its path from there
 *   text     — what it holds
 *
 * Output: its absolute path.
 */
static inline NSString *
check_write(NSString *relative, NSString *text)
{
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:relative];

    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return path;
}

#endif /* SHEPHERD_CHECK_H */
