/*
 * backup_test.m — backing up, restoring both ways and cleaning up, on a
 * made-up configuration in a scratch home folder.
 */
#import "backup.h"
#import "claude_paths.h"

#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

#include "check.h"

/* A report that lets everything go on. */
static BOOL (^const carry_on)(NSString *) = ^BOOL(NSString *status) {
    return YES;
};

/*
 * home — a path in the scratch home folder.
 *
 * Inputs:
 *   relative — the path from there
 *
 * Output: the absolute path.
 */
static NSString *
home(NSString *relative)
{
    return [NSHomeDirectory() stringByAppendingPathComponent:relative];
}

/*
 * text_of — a file's text.
 *
 * Inputs:
 *   relative — its path from the home folder
 *
 * Output: the text, or nil.
 */
static NSString *
text_of(NSString *relative)
{
    return [NSString stringWithContentsOfFile:home(relative) encoding:NSUTF8StringEncoding error:NULL];
}

/*
 * leftovers — how many things in the home folder were moved aside for a
 * restore and are still there.
 *
 * Output: the count.
 */
static NSUInteger
leftovers(void)
{
    NSPredicate *aside = [NSPredicate predicateWithFormat:@"SELF CONTAINS '.pre-restore-'"];

    return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:NSHomeDirectory() error:NULL]
               filteredArrayUsingPredicate:aside].count;
}

/*
 * make_archive — an archive of things in the home folder, as someone else
 * might make one.
 *
 * Inputs:
 *   name — its name
 *   args — more arguments for tar, the paths last
 *
 * Output: its path.
 */
static NSString *
make_archive(NSString *name, NSArray<NSString *> *args)
{
    NSTask *task = [[NSTask alloc] init];

    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tar"];
    task.arguments = [@[ @"-czPf", home(name), @"-C", NSHomeDirectory() ] arrayByAddingObjectsFromArray:args];
    [task launchAndReturnError:NULL];
    [task waitUntilExit];
    return home(name);
}

/*
 * test_backup — an archive holds what it should and is private.
 *
 * Output: its path.
 */
static NSString *
test_backup(void)
{
    NSString *warning = nil, *problem = nil, *archive;
    struct stat info;

    check(backup_create(home(@"backups"), carry_on, &warning, &problem) == nil && problem != nil,
          "backup: nothing to back up is a failure");

    check_write(@".claude.json", @"{\"old\":1}");
    check_write(@".claude/CLAUDE.md", @"old");
    check_write(@".claude/projects/p/résumé.jsonl", @"{}");
    check_write(@".claude/cache/x", @"junk");
    check_write(@".claude/projects/p/.DS_Store", @"junk");
    check_write(@".claude/remote-settings.json.bak", @"junk");
    setxattr(home(@".claude").fileSystemRepresentation, "user.test", "x", 1, 0, 0);
    setxattr(home(@".claude.json").fileSystemRepresentation, "user.test", "x", 1, 0, 0);

    archive = backup_create(home(@"backups"), carry_on, &warning, &problem);
    if (!check(archive != nil && problem == nil && warning == nil, "backup: made")) {
        printf("     %s\n     %s\n", problem.UTF8String, warning.UTF8String);
        return nil;
    }
    check(stat(archive.fileSystemRepresentation, &info) == 0 && (info.st_mode & 0777) == 0600, "backup: private");
    check(backup_list(home(@"backups")).count == 1, "backup: listed, with nothing half-written beside it");
    check([NSSet setWithArray:backup_check(archive, carry_on, &problem)].count == 2,
          "backup: it holds both parts, extended attributes or not");

    check(backup_create(home(@"stopped"), ^BOOL(NSString *status) { return NO; }, &warning, &problem) == nil ||
          backup_list(home(@"stopped")).count == 1, "backup: one stopped too late is whole");
    return archive;
}

/*
 * test_restore — merging keeps what is newer, a clean restore does not.
 *
 * Inputs:
 *   archive — test_backup's
 */
static void
test_restore(NSString *archive)
{
    NSString *problem = nil;

    check_write(@".claude/CLAUDE.md", @"new");
    check_write(@".claude/added.md", @"added");
    [NSFileManager.defaultManager removeItemAtPath:home(@".claude/projects") error:NULL];
    check(backup_restore(archive, NO, carry_on, &problem), "merge: done");
    check_str(text_of(@".claude/CLAUDE.md"), @"old", @"merge: what the backup has is back");
    check_str(text_of(@".claude/projects/p/résumé.jsonl"), @"{}", @"merge: whatever its name");
    check_str(text_of(@".claude/added.md"), @"added", @"merge: what it has not is kept");
    check(text_of(@".claude/projects/p/.DS_Store") == nil && text_of(@".claude/remote-settings.json.bak") != nil,
          "merge: what a backup leaves out was left out, and is left alone");

    check(backup_restore(archive, YES, carry_on, &problem), "clean: done");
    check(text_of(@".claude/added.md") == nil && text_of(@".claude/cache/x") == nil, "clean: nothing newer remains");
    check_str(text_of(@".claude.json"), @"{\"old\":1}", @"clean: the configuration file too");
    check(leftovers() == 0, "clean: nothing is left aside");
}

/*
 * test_bad_archives — archives that must change nothing.
 *
 * Inputs:
 *   archive — test_backup's
 */
static void
test_bad_archives(NSString *archive)
{
    NSString *problem = nil, *cut = home(@"cut.tgz");
    NSData *whole = [NSData dataWithContentsOfFile:archive];

    check_write(@"Documents/letter", @"dear");
    check_write(@".claude/CLAUDE.md", @"live");
    check(!backup_restore(make_archive(@"alien.tgz", @[ @"Documents" ]), YES, carry_on, &problem) && problem != nil,
          "alien: refused");
    check_str(text_of(@"Documents/letter"), @"dear", @"alien: ~/Documents is where it was");
    check(!backup_restore(make_archive(@"climbing.tgz", @[ @"-s", @",Documents,.claude/../Documents,", @"Documents" ]),
                          NO, carry_on, &problem) && [problem containsString:@"unsafe"], "climbing: refused");
    check(!backup_restore(make_archive(@"absolute.tgz", @[ home(@"Documents") ]), NO, carry_on, &problem) &&
          [problem containsString:@"unsafe"], "absolute: refused");
    [[whole subdataWithRange:NSMakeRange(0, whole.length / 2)] writeToFile:cut atomically:YES];
    check(!backup_restore(cut, YES, carry_on, &problem) && problem != nil, "cut short: refused");
    check_str(text_of(@".claude/CLAUDE.md"), @"live", @"bad archives: the configuration is as it was");
}

/*
 * test_rollback — a clean restore that fails half way puts everything back.
 * The archive has a file where it also has a folder, which tar cannot unpack.
 */
static void
test_rollback(void)
{
    NSString *problem = nil, *archive;

    check_write(@"a/.claude/x/file", @"1");
    check_write(@"b/.claude/x", @"2");
    chmod(home(@"a/.claude/x").fileSystemRepresentation, 0500);
    archive = make_archive(@"broken.tgz", @[ @"-C", home(@"b"), @".claude/x", @"-C", home(@"a"), @".claude/x/file" ]);
    chmod(home(@"a/.claude/x").fileSystemRepresentation, 0700);
    check_write(@".claude/CLAUDE.md", @"live");
    if (backup_restore(archive, YES, carry_on, &problem)) {
        printf("     (tar unpacked the archive meant to fail)\n");
        check(false, "rollback: the archive could not be made to fail");
        return;
    }
    check(problem != nil, "rollback: it says what went wrong");
    check_str(text_of(@".claude/CLAUDE.md"), @"live", @"rollback: everything is back");
    check(leftovers() == 0, "rollback: and nothing is left aside");
}

/*
 * test_cruft — what goes in a clean-up, and what does not.
 */
static void
test_cruft(void)
{
    int64_t size = 0;
    NSArray<NSString *> *cruft;

    check_write(@".claude/cache/deep/.DS_Store", @"junk");
    check_write(@".claude/a/.DS_Store", @"junk");
    check_write(@".claude/a/keep.md", @"keep");
    check_write(@".claude/policy-limits.json.1", @"junk");
    cruft = backup_cruft(&size);
    check([cruft isEqualToArray:(@[ home(@".claude/a/.DS_Store"), home(@".claude/cache"),
                                    home(@".claude/policy-limits.json.1") ])], "cruft: each thing once");
    check(size > 0, "cruft: its size");
    check(backup_remove_cruft(cruft).count == 0 && backup_cruft(&size).count == 0, "cruft: gone");
    check_str(text_of(@".claude/a/keep.md"), @"keep", @"cruft: and nothing else");
}

/*
 * main — run them.
 */
int
main(void)
{
    @autoreleasepool {
        NSString *archive;

        check_sandbox();
        archive = test_backup();
        if (archive != nil) {
            test_restore(archive);
            test_bad_archives(archive);
            test_rollback();
            test_cruft();
        }
    }
    return check_result();
}
