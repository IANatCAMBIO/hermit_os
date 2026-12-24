/*
 * backup.m — archives of Claude Code's configuration.
 */
#import "backup.h"

#import "claude_paths.h"
#import "shared_subprocess.h"
#import "shared_ui.h"

#include <errno.h>
#include <fcntl.h>
#include <fnmatch.h>
#include <sys/stat.h>
#include <unistd.h>

/* What a backup leaves out, as tar patterns on the paths from the home
 * folder: caches and state Claude Code rebuilds, settings an organisation
 * sends again and signs, and leftovers.  Restored, each would be stale at
 * best.  The one list also says what clearing out deletes. */
static NSString *const left_out[] = {
    @".claude/cache",
    @".claude/state",
    @".claude/shell-snapshots",
    @".claude/session-env",
    @".claude/paste-cache",
    @".claude/telemetry",
    @".claude/backups",
    @".claude/file-history",
    @".claude/jobs",
    @".claude/daemon",
    @".claude/tmp-extracts",
    @".claude/downloads",
    @".claude/feedback",
    @".claude/.cc-writes",
    @".claude/daemon.log",
    @".claude/stats-cache.json",
    @".claude/mcp-needs-auth-cache.json",
    @".claude/scheduled_tasks.lock",
    @".claude/CLAUDE.md.bak",
    @".claude/.last-cleanup",
    @".claude/.last-update-result.json",
    @".claude/remote-settings.json*",
    @".claude/remote-settings-consent.json",
    @".claude/policy-limits.json*",
    @"*.DS_Store",
};
enum { left_out_count = sizeof(left_out) / sizeof(left_out[0]) };

static const NSTimeInterval tar_limit = 6 * 3600.0;   /* never reached by one that works */
static NSString *const archive_extension = @"tgz";

@implementation backup_archive

/*
 * row_id — see backup.h.
 */
- (NSString *)
row_id
{
    return self.path;
}

@end

/*
 * run_tar — run tar in the home folder.  An app starts with no locale, and
 * tar without one cannot name a file that is not ASCII.
 *
 * Inputs:
 *   args   — its arguments, but for -C
 *   poll   — called a few times a second; returns NO to stop it
 *   output — receives what it printed; may be NULL
 *   errors — receives what it complained of; may be NULL
 *
 * Output: its exit status; -1 if it was stopped or did not start.
 */
static int
run_tar(NSArray<NSString *> *args, BOOL (^poll)(void), NSString **output, NSString **errors)
{
    NSArray<NSString *> *command = @[ @"LC_ALL=en_US.UTF-8", @"/usr/bin/tar", @"-C", NSHomeDirectory() ];
    __block BOOL stopped = NO;
    int status = -1;
    NSString *printed = shared_subprocess_run(@"/usr/bin/env", [command arrayByAddingObjectsFromArray:args], nil,
                                              tar_limit, ^BOOL {
        stopped = !poll();
        return stopped;
    }, errors, NULL, &status);

    if (output != NULL) {
        *output = printed;
    }
    return stopped ? -1 : status;
}

/*
 * elapsed — the time since a moment, as m:ss.
 *
 * Inputs:
 *   start — the moment
 *
 * Output: the text.
 */
static NSString *
elapsed(NSDate *start)
{
    int seconds = (int)-start.timeIntervalSinceNow;

    return [NSString stringWithFormat:@"%d:%02d", seconds / 60, seconds % 60];
}

/*
 * file_size — how long a file is.
 *
 * Inputs:
 *   path — the file
 *
 * Output: the bytes; 0 if there is none.
 */
static int64_t
file_size(NSString *path)
{
    struct stat info;

    return stat(path.fileSystemRepresentation, &info) == 0 ? info.st_size : 0;
}

/*
 * stamp — the time now, for a file's name.
 *
 * Output: e.g. "20261224-120159".
 */
static NSString *
stamp(void)
{
    return shared_ui_format_date((int64_t)NSDate.date.timeIntervalSince1970, @"yyyyMMdd-HHmmss");
}

/*
 * backup_list — see backup.h.
 */
NSArray<backup_archive *> *
backup_list(NSString *dir)
{
    NSMutableArray<backup_archive *> *archives = [NSMutableArray array];

    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]) {
        backup_archive *archive = [[backup_archive alloc] init];
        struct stat info;

        archive.name = name;
        archive.path = [dir stringByAppendingPathComponent:name];
        if (![name.pathExtension isEqualToString:archive_extension] ||
            stat(archive.path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) {
            continue;
        }
        archive.modified = info.st_mtimespec.tv_sec;
        archive.size = info.st_size;
        [archives addObject:archive];
    }
    return archives;
}

/*
 * backup_create — see backup.h.  The archive is written under another name,
 * so that one cut short is never taken for a backup, and is its owner's alone
 * from its first byte.
 */
NSString *
backup_create(NSString *dir, backup_report report, NSString **warning, NSString **problem)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *archive = [dir stringByAppendingPathComponent:
        [NSString stringWithFormat:@"claude-backup-%@.%@", stamp(), archive_extension]];
    NSString *part = [archive stringByAppendingString:@".part"];
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:@"-czf", part, nil];
    NSUInteger options;
    NSDate *start = NSDate.date;
    NSString *errors = nil;
    NSError *error = nil;
    __block BOOL stopped = NO;
    int file, status;

    *warning = nil;
    *problem = nil;
    for (int i = 0; i < left_out_count; i++) {
        [args addObjectsFromArray:@[ @"--exclude", left_out[i] ]];
    }
    options = args.count;
    for (NSString *source in @[ claude_config_file, claude_config_dir ]) {
        if ([files fileExistsAtPath:[NSHomeDirectory() stringByAppendingPathComponent:source]]) {
            [args addObject:source];
        }
    }
    if (args.count == options) {
        *problem = @"There is no Claude Code configuration in your home folder.";
        return nil;
    }
    if (![files createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error]) {
        *problem = error.localizedDescription;
        return nil;
    }
    file = open(part.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (file < 0) {
        *problem = [NSString stringWithFormat:@"%@ cannot be written: %s", part, strerror(errno)];
        return nil;
    }
    close(file);

    status = run_tar(args, ^BOOL {
        stopped = !report([NSString stringWithFormat:@"%@, %@ written", elapsed(start),
                                                     shared_ui_format_bytes(file_size(part))]);
        return !stopped;
    }, NULL, &errors);

    /* 1 is tar's word for files that changed as it read them. */
    if (status != 0 && status != 1) {
        *problem = stopped ? nil : errors.length > 0 ? errors : @"tar failed.";
    } else if (rename(part.fileSystemRepresentation, archive.fileSystemRepresentation) != 0) {
        *problem = @(strerror(errno));
    } else {
        *warning = status == 1 ? errors : nil;
        return archive;
    }
    unlink(part.fileSystemRepresentation);
    return nil;
}

/*
 * backup_check — see backup.h.  An archive is not to be trusted: without
 * this one holding "Documents" would have a clean restore move ~/Documents
 * away.
 */
NSArray<NSString *> *
backup_check(NSString *archive, backup_report report, NSString **problem)
{
    NSMutableSet<NSString *> *held = [NSMutableSet set];
    NSString *listing = nil, *errors = nil;
    __block BOOL stopped = NO;
    int status = run_tar(@[ @"-tzf", archive ], ^BOOL {
        stopped = !report(@"Checking the archive");
        return !stopped;
    }, &listing, &errors);

    *problem = nil;
    if (stopped) {
        return nil;
    }
    if (status != 0 || listing == nil) {
        *problem = [@"It is not an archive that can be read. " stringByAppendingString:errors ?: @""];
        return nil;
    }
    for (NSString *path in [listing componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *parts = [path componentsSeparatedByString:@"/"];

        if (path.length == 0) {
            continue;
        }
        if (path.absolutePath || [parts containsObject:@".."]) {
            *problem = [NSString stringWithFormat:@"It holds an unsafe path: %@", path];
            return nil;
        }
        if (![@[ claude_config_file, claude_config_dir ] containsObject:parts[0]]) {
            *problem = [NSString stringWithFormat:@"It holds something that is not Claude Code's: %@", parts[0]];
            return nil;
        }
        [held addObject:parts[0]];
    }
    if (held.count == 0) {
        *problem = @"It is empty.";
        return nil;
    }
    return held.allObjects;
}

/*
 * put_back — return what was moved aside to its place.
 *
 * Inputs:
 *   aside — where each path is now, by where it belongs
 *
 * Output: nil, or what could not be returned and where it is.
 */
static NSString *
put_back(NSDictionary<NSString *, NSString *> *aside)
{
    NSMutableArray<NSString *> *left = [NSMutableArray array];

    for (NSString *path in aside) {
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        if (rename(aside[path].fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
            [left addObject:aside[path]];
        }
    }
    return left.count == 0 ? nil
        : [NSString stringWithFormat:@"What was there before could not be put back; it is in %@.",
                                     [left componentsJoinedByString:@" and "]];
}

/*
 * backup_restore — see backup.h.
 */
BOOL
backup_restore(NSString *archive, BOOL clean, backup_report report, NSString **problem)
{
    NSMutableDictionary<NSString *, NSString *> *aside = [NSMutableDictionary dictionary];
    NSArray<NSString *> *held = backup_check(archive, report, problem);
    NSString *suffix = [@".pre-restore-" stringByAppendingString:stamp()];
    NSString *errors = nil, *failure = nil, *stuck;
    NSDate *start = NSDate.date;
    __block BOOL stopped = NO;
    int status;

    if (held == nil) {
        return NO;
    }
    for (NSString *name in clean ? held : @[]) {
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:name];
        NSString *away = [path stringByAppendingString:suffix];

        if (rename(path.fileSystemRepresentation, away.fileSystemRepresentation) == 0) {
            aside[path] = away;
        } else if (errno != ENOENT) {
            failure = [NSString stringWithFormat:@"%@ could not be moved aside: %s.", path, strerror(errno)];
            stuck = put_back(aside);
            *problem = stuck != nil ? [NSString stringWithFormat:@"%@ %@", failure, stuck]
                                    : [failure stringByAppendingString:@" Nothing was changed."];
            return NO;
        }
    }
    status = run_tar(@[ @"-xzf", archive ], ^BOOL {
        stopped = !report([@"Unpacking, " stringByAppendingString:elapsed(start)]);
        return !stopped;
    }, NULL, &errors);

    if (status == 0) {
        for (NSString *path in aside) {
            [NSFileManager.defaultManager removeItemAtPath:aside[path] error:NULL];
        }
        return YES;
    }
    failure = stopped ? @"The restore was stopped." : [@"Unpacking failed: " stringByAppendingString:errors ?: @"tar failed."];
    if (!clean) {
        *problem = [failure stringByAppendingString:
            @" Some files may already have been replaced with the archive's. Restore again to finish."];
        return NO;
    }
    stuck = put_back(aside);
    *problem = stuck != nil ? [NSString stringWithFormat:@"%@ %@", failure, stuck]
             : stopped ? nil : [failure stringByAppendingString:@" Everything is as it was before."];
    return NO;
}

/*
 * size_on_disk — what a file, or a folder with everything in it, takes up.
 *
 * Inputs:
 *   path — the path
 *
 * Output: the bytes.
 */
static int64_t
size_on_disk(NSString *path)
{
    struct stat info;
    int64_t total = lstat(path.fileSystemRepresentation, &info) == 0 ? info.st_blocks * 512 : 0;

    for (NSString *inner in [NSFileManager.defaultManager enumeratorAtPath:path]) {
        if (lstat([path stringByAppendingPathComponent:inner].fileSystemRepresentation, &info) == 0) {
            total += info.st_blocks * 512;
        }
    }
    return total;
}

/*
 * backup_cruft — see backup.h.  tar's patterns are matched as tar does: "*"
 * takes in slashes too, so the one that starts with it is found at any depth,
 * and what matches takes everything in it along.
 */
NSArray<NSString *> *
backup_cruft(int64_t *size)
{
    NSMutableArray<NSString *> *found = [NSMutableArray array];
    NSString *home = NSHomeDirectory();
    NSDirectoryEnumerator<NSString *> *walk =
        [NSFileManager.defaultManager enumeratorAtPath:[home stringByAppendingPathComponent:claude_config_dir]];

    *size = 0;
    for (NSString *inner in walk) {
        NSString *path = [claude_config_dir stringByAppendingPathComponent:inner];

        for (int i = 0; i < left_out_count; i++) {
            if (fnmatch(left_out[i].UTF8String, path.fileSystemRepresentation, 0) == 0) {
                NSString *whole = [home stringByAppendingPathComponent:path];

                if ([walk.fileAttributes.fileType isEqualToString:NSFileTypeDirectory]) {
                    [walk skipDescendants];
                }
                [found addObject:whole];
                *size += size_on_disk(whole);
                break;
            }
        }
    }
    return [found sortedArrayUsingSelector:@selector(compare:)];
}

/*
 * backup_remove_cruft — see backup.h.
 */
NSArray<NSString *> *
backup_remove_cruft(NSArray<NSString *> *paths)
{
    NSMutableArray<NSString *> *left = [NSMutableArray array];

    for (NSString *path in paths) {
        if (![NSFileManager.defaultManager removeItemAtPath:path error:NULL] &&
            [NSFileManager.defaultManager fileExistsAtPath:path]) {
            [left addObject:path];
        }
    }
    return left;
}
