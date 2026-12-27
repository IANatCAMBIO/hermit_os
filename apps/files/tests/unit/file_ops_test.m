/*
 * file_ops_test — exercises the copy engine (FilesFileOps
 * run_copy_srcs:…) against real files in a scratch folder, plus a small
 * HFS+ disk image for moves and validation across volumes. Run with
 * `make test`; prints one line per check and exits non-zero on failure.
 */
#import <Cocoa/Cocoa.h>
#import "file_ops.h"
#import "util.h"
#import "file_jobs.h"
#import "test_check.h"
#include "shared_attachments.h"
#include <sys/stat.h>
#include <unistd.h>

/*
 * transfer — runs the engine on the main thread's behalf and waits for it.
 *
 * Inputs:
 *   srcs     — source URLs
 *   dest     — destination folder
 *   is_cut   — YES = move
 *   hash     — YES = SHA-256 validation
 *   conflict — conflict answer for every clash
 *   log      — receives the transfer log lines; may be nil
 *
 * Output: the engine's error, nil on success.
 */
static NSError *
transfer(NSArray<NSURL *> *srcs, NSURL *dest, BOOL is_cut, BOOL hash,
         FilesConflictResolution conflict, NSMutableArray<NSString *> *log)
{
    __block BOOL done = NO;
    __block NSError *result = nil;
    NSLock *log_lock = [NSLock new];
    [FilesFileOps run_copy_srcs:srcs to:dest is_cut:is_cut hash_validate:hash
                       conflict:^FilesConflictResolution(NSURL *s, NSURL *d) { return conflict; }
                    cancel_flag:NULL progress:nil
                            log:^(NSString *line) {
                                [log_lock lock];
                                [log addObject:line];
                                [log_lock unlock];
                            }
                     completion:^(NSError *err) { result = err; done = YES; }];
    while (!done) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return result;
}

/*
 * check_quit_stops_copy — Files quitting (files_jobs_stop) while a copy
 * that has no cancel flag of its own is under way: the copy counts as
 * running, stops, and leaves the item it was to replace as it was.
 *
 * Inputs:
 *   src  — file to copy
 *   dest — folder that already holds an item of that name
 */
static void
check_quit_stops_copy(NSURL *src, NSURL *dest)
{
    NSURL *existing = [dest URLByAppendingPathComponent:src.lastPathComponent];
    NSData *before  = [NSData dataWithContentsOfURL:existing];
    __block BOOL done       = NO;
    __block NSError *result = nil;
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    [FilesFileOps run_copy_srcs:@[src] to:dest is_cut:YES hash_validate:NO
                       conflict:^FilesConflictResolution(NSURL *s, NSURL *d) {
                           dispatch_semaphore_wait(stopped, DISPATCH_TIME_FOREVER);
                           return FilesConflictOverwrite;
                       }
                    cancel_flag:NULL progress:nil log:nil
                     completion:^(NSError *err) { result = err; done = YES; }];
    check(files_jobs_running(), @"quit: a copy under way counts as running");
    files_jobs_stop();
    dispatch_semaphore_signal(stopped);
    while (!done || files_jobs_running()) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    check(result.code == NSUserCancelledError, @"quit: the copy stops as cancelled");
    check(before && [before isEqualToData:[NSData dataWithContentsOfURL:existing]] &&
          [src checkResourceIsReachableAndReturnError:nil],
          @"quit: both items are as they were");
}

/*
 * write_file — creates a file with the given text.
 *
 * Inputs:
 *   url  — file to write
 *   text — contents
 */
static void
write_file(NSURL *url, NSString *text)
{
    [text writeToURL:url atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

/*
 * read_file — the file's text, or nil.
 *
 * Inputs:
 *   url — file to read
 */
static NSString *
read_file(NSURL *url)
{
    return [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
}

/*
 * flags_of — the item's BSD flags (not following symbolic links), or 0.
 *
 * Inputs:
 *   url — item
 */
static u_int
flags_of(NSURL *url)
{
    struct stat st;
    return lstat(url.fileSystemRepresentation, &st) == 0 ? st.st_flags : 0;
}

/*
 * leftovers — names of hidden staging items (".*.files-*") in dir.
 *
 * Inputs:
 *   dir — folder to look in
 *
 * Output: matching names, empty if none.
 */
static NSArray<NSString *> *
leftovers(NSURL *dir)
{
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir.path error:nil];
    return [names filteredArrayUsingPredicate:
            [NSPredicate predicateWithFormat:@"SELF CONTAINS '.files-'"]];
}

/*
 * log_has — YES if any log line contains text.
 *
 * Inputs:
 *   log  — collected lines
 *   text — text to look for
 */
static BOOL
log_has(NSArray<NSString *> *log, NSString *text)
{
    for (NSString *line in log) {
        if ([line containsString:text]) return YES;
    }
    return NO;
}

/*
 * run_hdiutil — runs hdiutil and waits for it.
 *
 * Inputs:
 *   arguments — its arguments
 *
 * Output: YES when it succeeded.
 */
static BOOL
run_hdiutil(NSArray<NSString *> *arguments)
{
    NSTask *task = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/hdiutil"]
                                               arguments:arguments error:nil terminationHandler:nil];
    [task waitUntilExit];
    return task != nil && task.terminationStatus == 0;
}

/*
 * make_dir — creates a folder, with the folders it is in.
 *
 * Inputs:
 *   parent — folder to create it in
 *   name   — its name
 *
 * Output: the folder.
 */
static NSURL *
make_dir(NSURL *parent, NSString *name)
{
    NSURL *url = [parent URLByAppendingPathComponent:name];
    [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES
                                            attributes:nil error:nil];
    return url;
}

/*
 * link_target — where a symbolic link points, or nil if the item is not one.
 *
 * Inputs:
 *   url — the link
 */
static NSString *
link_target(NSURL *url)
{
    return [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:url.path error:nil];
}

/*
 * exists — whether there is an item at url, a broken link included.
 *
 * Inputs:
 *   url — item
 */
static BOOL
exists(NSURL *url)
{
    struct stat st;
    return lstat(url.fileSystemRepresentation, &st) == 0;
}

/*
 * check_replace_refused — Replace on an item that cannot be moved aside (a
 * locked one): both items stay as they were, for a copy and for a move,
 * whose source has by then been renamed to its staging name.
 *
 * Inputs:
 *   root — scratch folder
 */
static void
check_replace_refused(NSURL *root)
{
    NSURL *from = make_dir(root, @"refused_from"), *to = make_dir(root, @"refused_to");
    NSURL *src = [from URLByAppendingPathComponent:@"r.txt"];
    NSURL *dst = [to URLByAppendingPathComponent:@"r.txt"];
    write_file(src, @"new");
    write_file(dst, @"old");
    chflags(dst.fileSystemRepresentation, UF_IMMUTABLE);
    for (int is_cut = 0; is_cut < 2; is_cut++) {
        NSString *what = is_cut ? @"move" : @"copy";
        NSError *err = transfer(@[src], to, is_cut, NO, FilesConflictOverwrite, nil);
        check(err != nil, [NSString stringWithFormat:@"%@ replacing a locked item fails", what]);
        check([read_file(src) isEqualToString:@"new"] && [read_file(dst) isEqualToString:@"old"] &&
              !(flags_of(src) & UF_HIDDEN),
              [NSString stringWithFormat:@"and both items are as they were (%@)", what]);
        check(leftovers(from).count == 0 && leftovers(to).count == 0,
              [NSString stringWithFormat:@"and no staging item is left (%@)", what]);
    }
    chflags(dst.fileSystemRepresentation, 0);
}

/*
 * check_folder_clashes — a folder whose name is taken: Keep Both leaves the
 * other alone, Replace leaves nothing of it (no merging), also where a file
 * takes a folder's place.
 *
 * Inputs:
 *   root — scratch folder
 */
static void
check_folder_clashes(NSURL *root)
{
    NSURL *from = make_dir(root, @"clash_from"), *to = make_dir(root, @"clash_to");
    NSURL *src = make_dir(from, @"set"), *dst = make_dir(to, @"set");
    write_file([src URLByAppendingPathComponent:@"new.txt"], @"new");
    write_file([dst URLByAppendingPathComponent:@"old.txt"], @"old");

    NSError *err = transfer(@[src], to, NO, NO, FilesConflictKeepBoth, nil);
    check(err == nil && exists([to URLByAppendingPathComponent:@"set copy/new.txt"]) &&
          exists([dst URLByAppendingPathComponent:@"old.txt"]) &&
          !exists([dst URLByAppendingPathComponent:@"new.txt"]), @"a folder's clash: Keep Both");
    err = transfer(@[src], to, NO, NO, FilesConflictOverwrite, nil);
    check(err == nil && exists([dst URLByAppendingPathComponent:@"new.txt"]) &&
          !exists([dst URLByAppendingPathComponent:@"old.txt"]), @"a folder's clash: Replace does not merge");

    NSURL *file = [make_dir(root, @"clash_file") URLByAppendingPathComponent:@"set"];
    write_file(file, @"a file");
    err = transfer(@[file], to, YES, NO, FilesConflictOverwrite, nil);
    check(err == nil && [read_file(dst) isEqualToString:@"a file"] && !exists(file),
          @"a file moved over a folder of its name replaces it");
    check(leftovers(to).count == 0, @"no staging item is left after a folder's clash");
}

/*
 * check_across_volumes — a folder with links in it moves to another volume
 * whole; stopped midway, or out of room, nothing changes on either side.
 *
 * Inputs:
 *   root — scratch folder
 *   mnt  — another volume, with 8 MB at most
 */
static void
check_across_volumes(NSURL *root, NSURL *mnt)
{
    NSURL *from = make_dir(root, @"across");
    NSURL *tree = make_dir(from, @"tree"), *deep = make_dir(tree, @"one/two");
    write_file([deep URLByAppendingPathComponent:@"f.txt"], @"deep");
    symlink("one/two/f.txt", [tree URLByAppendingPathComponent:@"good"].fileSystemRepresentation);
    symlink("/nowhere/at/all", [tree URLByAppendingPathComponent:@"broken"].fileSystemRepresentation);
    NSURL *there = [mnt URLByAppendingPathComponent:@"tree"];
    NSError *err = transfer(@[tree], mnt, YES, YES, FilesConflictKeepBoth, nil);
    check(err == nil && !exists(tree) &&
          [read_file([there URLByAppendingPathComponent:@"one/two/f.txt"]) isEqualToString:@"deep"],
          @"a folder moves to another volume whole");
    check([link_target([there URLByAppendingPathComponent:@"good"]) isEqualToString:@"one/two/f.txt"] &&
          [link_target([there URLByAppendingPathComponent:@"broken"]) isEqualToString:@"/nowhere/at/all"],
          @"and its links stay links, the broken one too");

    /* Stopped once the first of its files is over. */
    NSURL *many = make_dir(from, @"many");
    NSMutableData *noise = [NSMutableData dataWithLength:256 << 10];
    arc4random_buf(noise.mutableBytes, noise.length);
    for (int i = 0; i < 12; i++) {
        [noise writeToURL:[many URLByAppendingPathComponent:[NSString stringWithFormat:@"%02d", i]]
               atomically:NO];
    }
    NSURL *old = make_dir(mnt, @"many");
    write_file([old URLByAppendingPathComponent:@"old.txt"], @"old");
    static atomic_int cancel;  /* not __block, whose address changes when the block is copied */
    __block BOOL done = NO;
    __block NSError *result = nil;
    __block double reached = 0;
    [FilesFileOps run_copy_srcs:@[many] to:mnt is_cut:YES hash_validate:NO
                       conflict:^FilesConflictResolution(NSURL *s, NSURL *d) { return FilesConflictOverwrite; }
                    cancel_flag:&cancel
                       progress:^(int64_t files, double file_frac, double job_frac, double rate) {
                           reached = job_frac;
                           if (job_frac > 0.1) atomic_store(&cancel, 1);
                       }
                            log:nil
                     completion:^(NSError *e) { result = e; done = YES; }];
    while (!done) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    check(result.code == NSUserCancelledError && reached < 1,
          [NSString stringWithFormat:@"a move stops midway (at %.2f)", reached]);
    check([fm contentsOfDirectoryAtPath:many.path error:nil].count == 12 &&
          exists([old URLByAppendingPathComponent:@"old.txt"]) && leftovers(mnt).count == 0,
          @"and leaves both folders as they were, and no staging item");

    /* More than the volume holds, over an item that is there. */
    NSURL *big = [from URLByAppendingPathComponent:@"big"];
    noise.length = 12 << 20;
    arc4random_buf(noise.mutableBytes, noise.length);
    [noise writeToURL:big atomically:NO];
    write_file([mnt URLByAppendingPathComponent:@"big"], @"small");
    err = transfer(@[big], mnt, YES, NO, FilesConflictOverwrite, nil);
    check(err != nil && exists(big) &&
          [read_file([mnt URLByAppendingPathComponent:@"big"]) isEqualToString:@"small"] &&
          leftovers(mnt).count == 0, @"a move with no room for it changes nothing on either side");
}

/*
 * rename_item — rename_url:to:completion:, waited for.
 *
 * Inputs:
 *   url  — item
 *   name — its new name
 *
 * Output: the item's new URL, or nil.
 */
static NSURL *
rename_item(NSURL *url, NSString *name)
{
    __block BOOL done = NO;
    __block NSURL *result = nil;
    [FilesFileOps rename_url:url to:name completion:^(NSURL *renamed, NSError *err) {
        result = err ? nil : renamed;
        done   = YES;
    }];
    while (!done) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return result;
}

/*
 * attached_path — where the one attachment in the shared database is, once
 * Files' jobs are over.
 *
 * Inputs:
 *   db — open connection
 *
 * Output: its path, or nil.
 */
static NSString *
attached_path(shared_db *db)
{
    while (files_jobs_running()) {
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode
                            beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    sqlite3_stmt *st = shared_db_prepare(db, "SELECT path FROM attachments");
    NSString *path   = sqlite3_step(st) == SQLITE_ROW ? @((const char *)sqlite3_column_text(st, 0)) : nil;
    sqlite3_finalize(st);
    return path;
}

/*
 * check_task_links — a task's attachment follows its file through a rename,
 * a move, and a rename of its folder, and stays put when it is copied.
 *
 * Inputs:
 *   root — scratch folder
 */
static void
check_task_links(NSURL *root)
{
    const char *file = getenv(SHARED_DB_ENV_VAR);
    if (file == NULL) {
        check(NO, @"task links: run by make test-unit, on a database of its own");
        return;
    }
    shared_db *db  = shared_db_open(file, NULL);
    NSURL *dir     = make_dir(root, @"links");
    NSURL *sub_dir = make_dir(dir, @"caf\u00e9");
    NSURL *one     = [dir URLByAppendingPathComponent:@"one.txt"];
    write_file(one, @"1");
    shared_db_run(db, "INSERT INTO tasks (id, title) VALUES (1, 't')");
    /* As Tasks stores it, by the real path; root is shown through a link. */
    sqlite3_stmt *st = shared_db_prepare(db, "INSERT INTO attachments (task_id, path) VALUES (1, ?)");
    NSString *stored = [files_real_path(dir) stringByAppendingPathComponent:@"one.txt"];
    sqlite3_bind_text(st, 1, stored.fileSystemRepresentation, -1, SQLITE_TRANSIENT);
    check(shared_db_finish(db, st), @"task links: a file is attached");

    NSURL *two = rename_item(one, @"two.txt");
    check([attached_path(db) isEqualToString:@(two.path.fileSystemRepresentation)], @"task links: a rename is followed");
    transfer(@[two], sub_dir, NO, NO, FilesConflictKeepBoth, nil);
    check([attached_path(db) isEqualToString:@(two.path.fileSystemRepresentation)], @"task links: a copy is not");
    transfer(@[two], sub_dir, YES, NO, FilesConflictOverwrite, nil);
    NSURL *moved = [sub_dir URLByAppendingPathComponent:@"two.txt"];
    check([attached_path(db) isEqualToString:@(moved.path.fileSystemRepresentation)], @"task links: a move is followed");
    moved = [rename_item(sub_dir, @"new") URLByAppendingPathComponent:@"two.txt"];
    check([attached_path(db) isEqualToString:@(moved.path.fileSystemRepresentation)],
          @"task links: a rename of the folder is followed");
    shared_db_close(db);
}

/*
 * check_rename — a rename, one of case only, and those that are refused.
 *
 * Inputs:
 *   root — scratch folder
 */
static void
check_rename(NSURL *root)
{
    NSURL *dir = make_dir(root, @"rename");
    NSURL *one = [dir URLByAppendingPathComponent:@"one.txt"];
    NSURL *two = [dir URLByAppendingPathComponent:@"two.txt"];
    write_file(one, @"1");
    write_file(two, @"2");
    check(rename_item(one, @"two.txt") == nil && [read_file(one) isEqualToString:@"1"] &&
          [read_file(two) isEqualToString:@"2"], @"rename: a taken name is refused");
    check(rename_item(one, @"") == nil && exists(one), @"rename: an empty name is refused");
    check(rename_item(one, @"ONE.txt") != nil &&
          [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir.path error:nil] containsObject:@"ONE.txt"],
          @"rename: only the case");
    check([read_file(rename_item([dir URLByAppendingPathComponent:@"ONE.txt"], @"three.txt"))
              isEqualToString:@"1"], @"rename: a new name");
}

/*
 * check_delete_contents — emptying a folder as the Trash is emptied: locked
 * and closed items go, what a link points at does not, and a folder that
 * cannot be read is reported.
 *
 * Inputs:
 *   root — scratch folder
 */
static void
check_delete_contents(NSURL *root)
{
    NSURL *bin = make_dir(root, @"bin"), *outside = make_dir(root, @"outside");
    write_file([outside URLByAppendingPathComponent:@"keep.txt"], @"keep");
    symlink(outside.fileSystemRepresentation, [bin URLByAppendingPathComponent:@"link"].fileSystemRepresentation);
    write_file([bin URLByAppendingPathComponent:@".hidden"], @"h");
    NSURL *closed = make_dir(bin, @"closed");
    NSURL *locked = [closed URLByAppendingPathComponent:@"locked.txt"];
    write_file(locked, @"l");
    chflags(locked.fileSystemRepresentation, UF_IMMUTABLE);
    chmod(closed.fileSystemRepresentation, 0);

    NSMutableArray *failed = [NSMutableArray array], *reasons = [NSMutableArray array];
    atomic_int cancel = 1;
    files_delete_contents(@[bin], &cancel, failed, reasons);
    check([NSFileManager.defaultManager contentsOfDirectoryAtPath:bin.path error:nil].count == 3,
          @"emptying: cancelled, nothing goes");
    atomic_store(&cancel, 0);
    files_delete_contents(@[bin], &cancel, failed, reasons);
    check(failed.count == 0 && exists(bin) &&
          [NSFileManager.defaultManager contentsOfDirectoryAtPath:bin.path error:nil].count == 0,
          @"emptying: locked, closed and hidden items go, the folder stays");
    check([read_file([outside URLByAppendingPathComponent:@"keep.txt"]) isEqualToString:@"keep"],
          @"emptying: what a link points at stays");
    files_delete_contents(@[[root URLByAppendingPathComponent:@"no_such_bin"]], &cancel, failed, reasons);
    check(failed.count == 1 && reasons.count == 1, @"emptying: a folder that cannot be read is reported");
}

int
main(void)
{
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *root = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
                       URLByAppendingPathComponent:
                           [@"files-test-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSURL *a = [root URLByAppendingPathComponent:@"a"];
        NSURL *b = [root URLByAppendingPathComponent:@"b"];
        [fm createDirectoryAtURL:a withIntermediateDirectories:YES attributes:nil error:nil];
        [fm createDirectoryAtURL:b withIntermediateDirectories:YES attributes:nil error:nil];

        /* Quitting in the middle of a move that replaces an item. */
        NSURL *quit_src = [a URLByAppendingPathComponent:@"quit.txt"];
        NSURL *quit_dst = [b URLByAppendingPathComponent:@"quit.txt"];
        write_file(quit_src, @"new");
        write_file(quit_dst, @"old");
        check_quit_stops_copy(quit_src, b);
        check(leftovers(b).count == 0, @"quit: no staging item is left behind");
        [fm removeItemAtURL:quit_src error:nil];
        [fm removeItemAtURL:quit_dst error:nil];

        /* An item replacing the folder it is in would be deleted with it. */
        NSURL *same_out = [a URLByAppendingPathComponent:@"same"];
        NSURL *same_in = [same_out URLByAppendingPathComponent:@"same"];
        [fm createDirectoryAtURL:same_in withIntermediateDirectories:YES attributes:nil error:nil];
        write_file([same_in URLByAppendingPathComponent:@"f.txt"], @"kept");
        NSError *inside = transfer(@[same_in], a, NO, NO, FilesConflictOverwrite, nil);
        check(inside != nil && [read_file([same_in URLByAppendingPathComponent:@"f.txt"]) isEqualToString:@"kept"],
              @"replace: refused for the folder the item is in, which stays");
        [fm removeItemAtURL:same_out error:nil];

        /* Locked file: copied, still locked, nothing left behind. */
        NSURL *locked = [a URLByAppendingPathComponent:@"locked.txt"];
        write_file(locked, @"locked");
        chflags(locked.fileSystemRepresentation, UF_IMMUTABLE);
        NSError *err = transfer(@[locked], b, NO, NO, FilesConflictKeepBoth, nil);
        NSURL *locked_copy = [b URLByAppendingPathComponent:@"locked.txt"];
        check(err == nil, [NSString stringWithFormat:@"copy a locked file (%@)", err]);
        check([read_file(locked_copy) isEqualToString:@"locked"], @"locked copy has the data");
        check((flags_of(locked_copy) & UF_IMMUTABLE) != 0, @"locked copy is still locked");
        check(leftovers(b).count == 0, @"no staging items left after a locked copy");

        /* Locked folder with a locked file inside. */
        NSURL *dir = [a URLByAppendingPathComponent:@"dir"];
        [fm createDirectoryAtURL:dir withIntermediateDirectories:NO attributes:nil error:nil];
        NSURL *inner = [dir URLByAppendingPathComponent:@"inner.txt"];
        write_file(inner, @"inner");
        chflags(inner.fileSystemRepresentation, UF_IMMUTABLE);
        chflags(dir.fileSystemRepresentation, UF_IMMUTABLE);
        err = transfer(@[dir], b, NO, NO, FilesConflictKeepBoth, nil);
        NSURL *dir_copy = [b URLByAppendingPathComponent:@"dir"];
        check(err == nil, [NSString stringWithFormat:@"copy a locked folder (%@)", err]);
        check((flags_of(dir_copy) & UF_IMMUTABLE) != 0, @"locked folder copy is still locked");
        check([read_file([dir_copy URLByAppendingPathComponent:@"inner.txt"])
                  isEqualToString:@"inner"], @"locked folder copy has its contents");
        check(leftovers(b).count == 0, @"no staging items left after a locked folder copy");

        /* Same-volume validation: a clone is hashed like any other copy. */
        NSURL *plain = [a URLByAppendingPathComponent:@"plain.txt"];
        write_file(plain, @"plain data");
        NSMutableArray *log = [NSMutableArray array];
        err = transfer(@[plain], b, NO, YES, FilesConflictKeepBoth, log);
        check(err == nil, @"validated copy on the same volume");
        check(log_has(log, @"SHA-256 match"), @"APFS clone is hashed");
        /* The five steps of one validated file, numbered, plus the job's
         * opening and closing lines and the file's success line. */
        check(log.count == 8, [NSString stringWithFormat:@"validated copy logs five steps (%lu lines)",
                               (unsigned long)log.count]);
        check(log_has(log, @"[1/5] Hashing source") && log_has(log, @"[2/5] Copying")
              && log_has(log, @"[3/5] Hashing the staged copy")
              && log_has(log, @"[4/5] Comparing the hashes")
              && log_has(log, @"[5/5] Hash check passed — renaming the staged file"),
              @"the five steps are logged in the order they run");
        check(log_has(log, @"✓ Copy of \"plain.txt\" successful"), @"the file reports success");

        /* Without validation a file is two steps: copy, then rename. */
        NSURL *quick = [a URLByAppendingPathComponent:@"quick.txt"];
        write_file(quick, @"quick data");
        log = [NSMutableArray array];
        err = transfer(@[quick], b, NO, NO, FilesConflictKeepBoth, log);
        check(err == nil, @"unvalidated copy on the same volume");
        check(log.count == 5, [NSString stringWithFormat:@"unvalidated copy logs two steps (%lu lines)",
                               (unsigned long)log.count]);
        check(log_has(log, @"[1/2] Copying") && log_has(log, @"[2/2] Renaming the staged copy"),
              @"the two steps are logged in the order they run");
        check(!log_has(log, @"SHA-256"), @"nothing is hashed without validation");

        /* Keep Both and duplicate in place. */
        err = transfer(@[plain], b, NO, NO, FilesConflictKeepBoth, nil);
        check(err == nil && [fm fileExistsAtPath:[b URLByAppendingPathComponent:@"plain copy.txt"].path],
              @"Keep Both saves \"plain copy.txt\"");
        err = transfer(@[plain], a, NO, NO, FilesConflictCancel, nil);
        check(err == nil && [fm fileExistsAtPath:[a URLByAppendingPathComponent:@"plain copy.txt"].path],
              @"paste into its own folder duplicates");

        /* Replace keeps nothing of the old item. */
        write_file(plain, @"new data");
        err = transfer(@[plain], b, NO, NO, FilesConflictOverwrite, nil);
        check(err == nil && [read_file([b URLByAppendingPathComponent:@"plain.txt"])
                                isEqualToString:@"new data"], @"Replace puts the new file in place");
        check(leftovers(b).count == 0, @"no items left behind after Replace");

        /* Copy into itself, spelled in another case. */
        NSURL *upper = [[a URLByAppendingPathComponent:@"DIR"] URLByAppendingPathComponent:@"sub"];
        chflags(dir.fileSystemRepresentation, 0);
        [fm createDirectoryAtURL:[dir URLByAppendingPathComponent:@"sub"]
     withIntermediateDirectories:NO attributes:nil error:nil];
        err = transfer(@[dir], upper, NO, NO, FilesConflictKeepBoth, nil);
        check(err != nil && [err.localizedDescription containsString:@"into itself"],
              @"copy a folder into its own subfolder (other case) is refused");

        /* Same-volume move: one rename. */
        NSURL *mv = [a URLByAppendingPathComponent:@"move.txt"];
        write_file(mv, @"move me");
        log = [NSMutableArray array];
        err = transfer(@[mv], b, YES, NO, FilesConflictKeepBoth, log);
        check(err == nil && ![fm fileExistsAtPath:mv.path]
              && [read_file([b URLByAppendingPathComponent:@"move.txt"]) isEqualToString:@"move me"],
              @"same-volume move");
        /* One rename, so the whole job is a single step: the job's own two
         * lines, that step and the file's success line, and nothing else. */
        check(log.count == 4, [NSString stringWithFormat:@"same-volume move is one step (%lu log lines)",
                               (unsigned long)log.count]);
        check([log.firstObject hasPrefix:@"Starting move job:"], @"the log opens with the job");
        check(log_has(log, @"no data copied"), @"same-volume move copies no data");
        check([log.lastObject isEqualToString:@"Move job completed successfully in 0.0 seconds"],
              [NSString stringWithFormat:@"the log closes with the job (%@)", log.lastObject]);

        /* Same-volume move onto an existing item with Replace. */
        write_file(mv, @"replacement");
        err = transfer(@[mv], b, YES, NO, FilesConflictOverwrite, nil);
        check(err == nil && [read_file([b URLByAppendingPathComponent:@"move.txt"])
                                isEqualToString:@"replacement"], @"same-volume move with Replace");
        check(leftovers(b).count == 0, @"no items left behind after a move with Replace");

        check_replace_refused(root);
        check_folder_clashes(root);
        check_rename(root);
        check_task_links(root);
        check_delete_contents(root);

        /* Another volume: data copy, hashed, then move. */
        NSURL *dmg = [root URLByAppendingPathComponent:@"vol.dmg"];
        NSURL *mnt = [root URLByAppendingPathComponent:@"mnt"];
        if (run_hdiutil(@[@"create", @"-size", @"8m", @"-fs", @"HFS+", @"-volname", @"filestest", @"-quiet", dmg.path])
            && run_hdiutil(@[@"attach", @"-quiet", @"-nobrowse", @"-mountpoint", mnt.path, dmg.path])) {
            log = [NSMutableArray array];
            err = transfer(@[plain], mnt, NO, YES, FilesConflictKeepBoth, log);
            check(err == nil && log_has(log, @"SHA-256 match"), @"validated copy to another volume is hashed");
            NSURL *far = [a URLByAppendingPathComponent:@"far.txt"];
            write_file(far, @"far away");
            err = transfer(@[far], mnt, YES, NO, FilesConflictKeepBoth, nil);
            check(err == nil && ![fm fileExistsAtPath:far.path]
                  && [read_file([mnt URLByAppendingPathComponent:@"far.txt"]) isEqualToString:@"far away"],
                  @"move to another volume");
            check_across_volumes(root, mnt);
            run_hdiutil(@[@"detach", @"-quiet", mnt.path]);
        } else {
            check(NO, @"attach the test disk image");
        }

        /* exFAT has no rename that refuses to replace: moves, replacements and
         * Keep Both within such a volume take the checked rename. */
        NSURL *fat     = [root URLByAppendingPathComponent:@"exfat.dmg"];
        NSURL *fat_mnt = [root URLByAppendingPathComponent:@"exfat"];
        if (run_hdiutil(@[@"create", @"-size", @"8m", @"-fs", @"ExFAT", @"-volname", @"FILESTEST", @"-quiet", fat.path])
            && run_hdiutil(@[@"attach", @"-quiet", @"-nobrowse", @"-mountpoint", fat_mnt.path, fat.path])) {
            NSURL *sub_dir = [fat_mnt URLByAppendingPathComponent:@"sub"];
            NSURL *one     = [fat_mnt URLByAppendingPathComponent:@"one.txt"];
            NSURL *landed  = [sub_dir URLByAppendingPathComponent:@"one.txt"];
            [fm createDirectoryAtURL:sub_dir withIntermediateDirectories:NO attributes:nil error:nil];
            write_file(one, @"first");
            err = transfer(@[one], sub_dir, YES, NO, FilesConflictKeepBoth, nil);
            check(err == nil && ![fm fileExistsAtPath:one.path] && [read_file(landed) isEqualToString:@"first"],
                  @"exFAT: move within the volume");
            write_file(one, @"second");
            err = transfer(@[one], sub_dir, YES, NO, FilesConflictOverwrite, nil);
            check(err == nil && ![fm fileExistsAtPath:one.path] && [read_file(landed) isEqualToString:@"second"],
                  @"exFAT: move replacing an item");
            write_file(one, @"third");
            check(files_rename_new(one, landed) == -1 && errno == EEXIST && [read_file(landed) isEqualToString:@"second"],
                  @"exFAT: a taken name is refused");
            err = transfer(@[one], sub_dir, NO, NO, FilesConflictKeepBoth, nil);
            check(err == nil && [read_file(landed) isEqualToString:@"second"]
                  && [fm contentsOfDirectoryAtPath:sub_dir.path error:nil].count >= 2, @"exFAT: copy keeping both");
            run_hdiutil(@[@"detach", @"-quiet", fat_mnt.path]);
        } else {
            check(NO, @"attach the exFAT test disk image");
        }

        /* Folder size: nested files add up; symbolic links are not followed. */
        NSURL *sized = [root URLByAppendingPathComponent:@"sized"];
        NSURL *deep  = [sized URLByAppendingPathComponent:@"deep"];
        [fm createDirectoryAtURL:deep withIntermediateDirectories:YES attributes:nil error:nil];
        write_file([sized URLByAppendingPathComponent:@"ten"], @"0123456789");
        write_file([deep URLByAppendingPathComponent:@"five"], @"01234");
        [fm createSymbolicLinkAtURL:[sized URLByAppendingPathComponent:@"link"]
                 withDestinationURL:[NSURL fileURLWithPath:@"/System/Library/Kernels/kernel"]
                              error:nil];
        int64_t counted = 0;
        int64_t total   = files_folder_size(sized.fileSystemRepresentation, &counted, NULL);
        check(total == 15, [NSString stringWithFormat:@"folder size adds nested files, skips links (%lld)",
                            (long long)total]);
        check(counted == 2, [NSString stringWithFormat:@"folder size counts the files it added (%lld)",
                             (long long)counted]);
        check(files_folder_size([root URLByAppendingPathComponent:@"missing"].fileSystemRepresentation,
                                NULL, NULL) == -1, @"folder size of a missing folder is -1");

        /* Clean up: unlock everything first. */
        NSDirectoryEnumerator *e = [fm enumeratorAtURL:root includingPropertiesForKeys:nil
                                               options:0 errorHandler:nil];
        chflags(root.fileSystemRepresentation, 0);
        for (NSURL *u in e) lchflags(u.fileSystemRepresentation, 0);
        [fm removeItemAtURL:root error:nil];

        return check_result();
    }
}
