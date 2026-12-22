/*
 * git_info_test — listing a repository's tracked files does not run the
 * program its config names (core.fsmonitor). Works in a scratch folder with
 * a repository of its own; prints one line per check and exits non-zero on
 * failure.
 */
#import <Cocoa/Cocoa.h>
#import "git_info.h"
#import "util.h"

static int failures;

/*
 * check — records one test result and prints it.
 *
 * Inputs:
 *   ok   — whether the check passed
 *   what — description
 */
static void
check(BOOL ok, NSString *what)
{
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}

/*
 * git — runs git in the scratch repository.
 *
 * Inputs:
 *   dir  — the repository
 *   args — the command and its arguments
 *
 * Output: whether it succeeded.
 */
static BOOL
git(NSURL *dir, NSArray<NSString *> *args)
{
    NSData *data = nil;
    return files_run_tool(@"/usr/bin/git", [@[@"-C", dir.path] arrayByAddingObjectsFromArray:args], 10, &data);
}

int
main(void)
{
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
                         URLByAppendingPathComponent:[@"git_info_test." stringByAppendingString:NSUUID.UUID.UUIDString]];
        [fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *ran    = [dir URLByAppendingPathComponent:@"ran"];
        NSURL *script = [dir URLByAppendingPathComponent:@"monitor.sh"];
        [[NSString stringWithFormat:@"#!/bin/sh\ntouch '%@'\n", ran.path]
            writeToURL:script atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [fm setAttributes:@{ NSFilePosixPermissions: @0755 } ofItemAtPath:script.path error:NULL];
        [@"text" writeToURL:[dir URLByAppendingPathComponent:@"tracked.txt"] atomically:YES
                   encoding:NSUTF8StringEncoding error:NULL];
        check(git(dir, @[@"init", @"-q"]) && git(dir, @[@"add", @"tracked.txt"])
              && git(dir, @[@"config", @"core.fsmonitor", script.path]), @"a repository naming a monitor program");

        git(dir, @[@"ls-files"]);
        check([fm fileExistsAtPath:ran.path], @"plain git runs the program (so the next check means something)");
        [fm removeItemAtURL:ran error:NULL];

        NSSet *names = files_git_tracked_names(dir);
        check([names isEqualToSet:[NSSet setWithObject:@"tracked.txt"]], @"the tracked files are listed");
        check(![fm fileExistsAtPath:ran.path], @"... without running the program");
        [fm removeItemAtURL:dir error:NULL];
        return failures > 0 ? 1 : 0;
    }
}
