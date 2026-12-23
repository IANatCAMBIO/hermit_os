#import "archive.h"
#import "file_jobs.h"
#import "shared_ui.h"
#import "shared_tool_panel.h"
#import "util.h"
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

NSString * const FilesArchiveErrorDomain = @"FilesArchiveErrorDomain";

static NSString * const zip_tool   = @"/usr/bin/zip";
static NSString * const tar_tool   = @"/usr/bin/tar";

/* Most tool output kept for an error message, in bytes. */
#define TOOL_OUTPUT_LIMIT 65536
#define ERROR_TEXT_LIMIT  1000

/* Milliseconds between looks at whether to stop while a tool is silent, and
 * how long a tool told to stop is given before it is killed. */
#define STOP_POLL_MS 100
#define STOP_GRACE_MS 2000

/* What the tools print before each entry they add. */
static const char zip_entry_mark[] = "  adding: ";
static const char tar_entry_mark[] = "a ";

/*
 * Names Files recognises as archives. The first entry of a format is the
 * extension it creates; later ones (.tgz) are only recognised.
 */
static const struct {
    const char         *suffix;
    FilesArchiveFormat  format;
} archive_suffixes[] = {
    { ".tar.gz", FilesArchiveFormatTarGz },
    { ".tgz",    FilesArchiveFormatTarGz },
    { ".tar",    FilesArchiveFormatTar   },
    { ".zip",    FilesArchiveFormatZip   },
};
#define ARCHIVE_SUFFIX_COUNT (sizeof archive_suffixes / sizeof archive_suffixes[0])

/*
 * archive_suffix_of — the archive extension a file name ends with.
 *
 * Inputs:
 *   name   — file name; may be nil
 *   format — receives the extension's format; may be NULL
 *
 * Output: the matching suffix from archive_suffixes (e.g. ".tar.gz"), or
 * NULL if the name is nil or not an archive's.
 */
static const char *
archive_suffix_of(NSString *name, FilesArchiveFormat *format)
{
    const char *s = name.UTF8String;
    if (!s) return NULL;  /* a nil name (an URL with no last component) */
    size_t n = strlen(s);
    for (size_t i = 0; i < ARCHIVE_SUFFIX_COUNT; i++) {
        size_t m = strlen(archive_suffixes[i].suffix);
        if (n >= m && strcasecmp(s + n - m, archive_suffixes[i].suffix) == 0) {
            if (format) *format = archive_suffixes[i].format;
            return archive_suffixes[i].suffix;
        }
    }
    return NULL;
}

/*
 * creation_suffix — the extension a format's archives get.
 *
 * Inputs:
 *   format — archive format
 *
 * Output: e.g. @".tar.gz".
 */
static NSString *
creation_suffix(FilesArchiveFormat format)
{
    for (size_t i = 0; i < ARCHIVE_SUFFIX_COUNT; i++) {
        if (archive_suffixes[i].format == format) {
            return @(archive_suffixes[i].suffix);
        }
    }
    return @"";
}

/*
 * archive_error — builds an error in FilesArchiveErrorDomain.
 *
 * Inputs:
 *   code — error code
 *   text — message for FilesArchiveErrorFailed; empty for a generic one
 *
 * Output: the error, with a user-facing localizedDescription.
 */
static NSError *
archive_error(FilesArchiveErrorCode code, NSString *text)
{
    NSString *desc = text.length > 0 ? text : @"The archive tool failed.";
    return [NSError errorWithDomain:FilesArchiveErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: desc}];
}

/*
 * errno_error — an NSPOSIXErrorDomain error for the current errno.
 *
 * Output: the error.
 */
static NSError *
errno_error(void)
{
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
}

/*
 * run_outcome_t — how run_tool ended.
 */
typedef NS_ENUM(NSInteger, run_outcome_t) {
    run_exited,              /* the tool ran and exited; see its status */
    run_needs_password,      /* it asked for a password and none was given */
    run_password_rejected,   /* it asked again after being given one */
    run_cancelled,           /* the caller said to stop */
    run_not_started,         /* the terminal or the process could not be set up */
};

/*
 * free_argv — frees an argument vector made by run_tool.
 *
 * Inputs:
 *   argv — NULL-terminated array of malloc'd strings
 */
static void
free_argv(char **argv)
{
    for (char **p = argv; *p; p++) free(*p);
    free(argv);
}

/*
 * has_prompt — whether tool output holds a password prompt ("Enter
 * password: ", "[a.zip] x password: ", "password incorrect--reenter: ")
 * not yet answered.
 *
 * Inputs:
 *   out  — all output so far
 *   from — offset to look from (just past the last prompt answered)
 *   end  — receives the offset just past the prompt found
 *
 * Output: YES if a prompt was found.
 */
static BOOL
has_prompt(NSData *out, NSUInteger from, NSUInteger *end)
{
    static NSData *patterns[2];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns[0] = [@"assword: " dataUsingEncoding:NSASCIIStringEncoding];
        patterns[1] = [@"reenter: " dataUsingEncoding:NSASCIIStringEncoding];
    });
    if (from >= out.length) return NO;
    NSRange hit    = NSMakeRange(NSNotFound, 0);
    NSRange window = NSMakeRange(from, out.length - from);
    for (int i = 0; i < 2; i++) {
        NSRange r = [out rangeOfData:patterns[i] options:0 range:window];
        if (r.location != NSNotFound && (hit.location == NSNotFound || r.location < hit.location)) {
            hit = r;
        }
    }
    if (hit.location == NSNotFound) return NO;
    *end = hit.location + hit.length;
    return YES;
}

/*
 * starts_with — whether a line of tool output starts with a mark.
 *
 * Inputs:
 *   line — the line, possibly not yet complete
 *   mark — the mark
 *
 * Output: YES if it does.
 */
static BOOL
starts_with(NSData *line, const char *mark)
{
    size_t n = strlen(mark);
    return line.length >= n && memcmp(line.bytes, mark, n) == 0;
}

/*
 * entry_name — the name in a line a tool prints for an entry, without what
 * zip adds once it has compressed it (" (deflated 5%)").
 *
 * Inputs:
 *   line — a line that starts with mark
 *   mark — the tool's mark
 *
 * Output: the name, or nil if it is not text.
 */
static NSString *
entry_name(NSData *line, const char *mark)
{
    size_t n = strlen(mark);
    NSString *name = [[NSString alloc] initWithData:[line subdataWithRange:NSMakeRange(n, line.length - n)]
                                           encoding:NSUTF8StringEncoding];
    NSRange note = [name rangeOfString:@"(" options:NSBackwardsSearch];
    if (mark == zip_entry_mark && note.length > 0 &&
        [name hasSuffix:@"%)"]) name = [name substringToIndex:note.location];
    return [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

/*
 * wait_for_echo_off — waits until the tool has switched terminal echo off
 * to read a password. It prints its prompt first and only then clears
 * ECHO, discarding input typed in between; typing sooner loses the
 * password and leaves the tool waiting for it for good.
 *
 * Inputs:
 *   master — pseudo-terminal master descriptor
 */
static void
wait_for_echo_off(int master)
{
    for (int i = 0; i < 400; i++) {  /* 2 s at most; then type anyway */
        struct termios t;
        if (tcgetattr(master, &t) == 0 && !(t.c_lflag & ECHO)) return;
        usleep(5000);
    }
}

/*
 * run_tool — runs a command-line tool on a pseudo-terminal and waits for
 * it. zip reads its password from the terminal, not a pipe, and
 * a command-line password would show in `ps`; so the tool gets a terminal
 * of its own as stdin, stdout, stderr and controlling terminal, and the
 * password is typed into it when a prompt appears. Output (stderr
 * included) is collected for error messages, but for the lines that name the
 * entries, which are counted. Blocks until the tool exits; call off the main
 * thread.
 *
 * Inputs:
 *   tool      — absolute path of the executable
 *   args      — arguments after the tool name
 *   cwd       — working directory for the tool; nil = ours
 *   password  — typed at each prompt, up to max_sends times; nil = none
 *   max_sends — password prompts to answer before the next one means the
 *               password was refused (zip -e asks twice)
 *   mark      — what an entry's line starts with
 *   entry     — called while the tool runs, at least every STOP_POLL_MS:
 *               the entries finished so far, and the name of the current
 *               one or nil; returns NO to stop the tool
 *   status    — receives the exit status (128 + signal if killed)
 *   text      — receives the output, tidied and without the password
 *
 * Output: run_exited, or why the tool was stopped early (it is killed at a
 * prompt it cannot answer, and when entry says so).
 */
static run_outcome_t
run_tool(NSString *tool, NSArray<NSString *> *args, NSURL *cwd, NSString *password,
         int max_sends, const char *mark, BOOL (^entry)(int64_t finished, NSString *name),
         int *status, NSString **text)
{
    /* Everything the child needs is prepared before fork: after it only
     * async-signal-safe calls are allowed, and ObjC is not among them. */
    char **argv = calloc(args.count + 2, sizeof(char *));
    argv[0]     = strdup(tool.fileSystemRepresentation);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup(args[i].fileSystemRepresentation);
    }
    char *dir = cwd ? strdup(cwd.fileSystemRepresentation) : NULL;
    const char *pw = password.length > 0 ? password.UTF8String : NULL;

    int master = posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0 || grantpt(master) != 0 || unlockpt(master) != 0) {
        if (master >= 0) close(master);
        free_argv(argv);
        free(dir);
        return run_not_started;
    }
    fcntl(master, F_SETFD, FD_CLOEXEC);
    char slave[128];
    strlcpy(slave, ptsname(master), sizeof slave);

    pid_t pid = fork();
    if (pid < 0) {
        close(master);
        free_argv(argv);
        free(dir);
        return run_not_started;
    }
    if (pid == 0) {
        /* Signal dispositions and the blocked set survive exec; this process
         * may have SIGTERM blocked or SIGPIPE ignored, which the tool must
         * not inherit (it could not be stopped at a prompt). */
        sigset_t none;
        sigemptyset(&none);
        sigprocmask(SIG_SETMASK, &none, NULL);
        signal(SIGTERM, SIG_DFL);
        signal(SIGPIPE, SIG_DFL);
        setsid();
        if (dir && chdir(dir) != 0) _exit(126);
        int s = open(slave, O_RDWR);
        if (s < 0) _exit(126);
        ioctl(s, TIOCSCTTY, 0);
        dup2(s, 0);
        dup2(s, 1);
        dup2(s, 2);
        if (s > 2) close(s);
        execv(argv[0], argv);
        _exit(127);
    }

    NSMutableData *out  = [NSMutableData data];  /* complete lines but the entries' */
    NSMutableData *line = [NSMutableData data];  /* the line being printed */
    int64_t finished    = 0;
    int stopping_ms     = -1;                    /* since it was told to stop */
    NSUInteger scan_from = 0;
    int sends            = 0;
    run_outcome_t outcome = run_exited;
    char chunk[4096];
    for (;;) {
        struct pollfd wait = { .fd = master, .events = POLLIN };
        int ready = poll(&wait, 1, STOP_POLL_MS);
        if (ready < 0 && errno == EINTR) continue;
        NSString *name = nil;
        if (ready == 0) {
            if (stopping_ms >= 0 && (stopping_ms += STOP_POLL_MS) >= STOP_GRACE_MS) kill(pid, SIGKILL);
            /* Silent: at work on the entry it has just named. */
            if (starts_with(line, mark)) name = entry_name(line, mark);
        } else {
            ssize_t n = read(master, chunk, sizeof chunk);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) break;  /* EOF/EIO: every holder of the terminal has gone */
            for (const char *p = chunk, *stop = chunk + n; p < stop; ) {
                const char *newline = memchr(p, '\n', (size_t)(stop - p));
                const char *next    = newline ? newline + 1 : stop;
                [line appendBytes:p length:(NSUInteger)(next - p)];
                p = next;
                if (!newline) break;
                if (starts_with(line, mark)) {
                    finished++;
                } else if (out.length < TOOL_OUTPUT_LIMIT) {
                    [out appendData:line];
                }
                line.length = 0;
            }
        }
        if (stopping_ms < 0 && !entry(finished, name)) {
            outcome     = run_cancelled;
            stopping_ms = 0;
            kill(pid, SIGTERM);
        }
        if (outcome != run_exited || line.length == 0 || starts_with(line, mark)) continue;
        NSMutableData *seen = [out mutableCopy];
        [seen appendData:line];
        NSUInteger end;
        if (!has_prompt(seen, scan_from, &end)) continue;
        scan_from = end;
        if (pw && sends < max_sends) {
            wait_for_echo_off(master);
            write(master, pw, strlen(pw));
            write(master, "\n", 1);
            sends++;
        } else {
            outcome     = pw ? run_password_rejected : run_needs_password;
            stopping_ms = 0;
            kill(pid, SIGTERM);
        }
    }
    close(master);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    *status = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
    free_argv(argv);
    free(dir);

    [out appendData:line];
    NSString *s = [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding]
                  ?: [[NSString alloc] initWithData:out encoding:NSISOLatin1StringEncoding];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    if (password.length > 0) s = [s stringByReplacingOccurrencesOfString:password withString:@""];
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (s.length > ERROR_TEXT_LIMIT) s = [s substringToIndex:ERROR_TEXT_LIMIT];
    *text = s;
    return outcome;
}

/*
 * staging_url — a hidden, unique name in dir for work in progress, on the
 * same volume as its final place so rename(2) can finish the job.
 *
 * Inputs:
 *   dir  — folder the result will go in
 *   name — final name
 *   tag  — label embedded in the name ("extract" or "tmp")
 *
 * Output: URL that does not exist yet.
 */
static NSURL *
staging_url(NSURL *dir, NSString *name, NSString *tag)
{
    return [dir URLByAppendingPathComponent:
            [NSString stringWithFormat:@".%@.files-%@-%@", name, tag, NSUUID.UUID.UUIDString]];
}

/*
 * remove_quietly — deletes a staging item left by a failed job; nothing to
 * report if that fails too.
 *
 * Inputs:
 *   url — item to delete
 */
static void
remove_quietly(NSURL *url)
{
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
}

/*
 * move_into_place — renames src to dir/name without replacing anything.
 *
 * Inputs:
 *   src      — staged item
 *   dir      — destination folder
 *   name     — wanted name
 *   suffixed — YES: if name is taken try "name 2", "name 3", …; NO: fail
 *              with EEXIST instead
 *   err      — receives the error on failure
 *
 * Output: the item's new URL, or nil.
 */
static NSURL *
move_into_place(NSURL *src, NSURL *dir, NSString *name, BOOL suffixed, NSError **err)
{
    for (int n = 1; ; n++) {
        NSString *candidate = n == 1 ? name : [NSString stringWithFormat:@"%@ %d", name, n];
        NSURL *dst = [dir URLByAppendingPathComponent:candidate];
        if (files_rename_new(src, dst) == 0) {
            return dst;
        }
        if (errno != EEXIST || !suffixed) {
            *err = errno_error();
            return nil;
        }
    }
}

/*
 * count_entries — how many entries an archive of some items has: the items
 * and everything in the folders among them.
 *
 * Inputs:
 *   items — the items
 *   stop  — asked now and then; YES ends the count early
 *
 * Output: the number of entries.
 */
static int64_t
count_entries(NSArray<NSURL *> *items, BOOL (^stop)(void))
{
    int64_t n = 0;
    for (NSURL *item in items) {
        n++;
        struct stat st;
        if (lstat(item.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) continue;
        NSDirectoryEnumerator *inside =
            [NSFileManager.defaultManager enumeratorAtURL:item includingPropertiesForKeys:@[]
                                                  options:0 errorHandler:^BOOL(NSURL *url, NSError *err) {
            return YES;
        }];
        while (inside.nextObject) {
            if (++n % 256 == 0 && stop()) return n;
        }
    }
    return n;
}

/*
 * create_sync — does the work of +create_from:…. Blocks; call off the main
 * thread.
 *
 * Inputs:
 *   items    — items to archive, all in one folder
 *   name     — archive file name
 *   format   — archive format
 *   password — for zip; nil or empty for none
 *   progress — as +create_from:…'s
 *   err      — receives the error on failure
 *
 * Output: the archive's URL, or nil.
 */
static NSURL *
create_sync(NSArray<NSURL *> *items, NSString *name, FilesArchiveFormat format,
            NSString *password, files_archive_progress_t progress, NSError **err)
{
    if (items.count == 0) {
        *err = archive_error(FilesArchiveErrorFailed, @"Nothing to archive.");
        return nil;
    }
    BOOL zip = format == FilesArchiveFormatZip;
    if (password.length > 0 && !zip) {
        *err = archive_error(FilesArchiveErrorFailed,
                             @"Only zip archives can be password protected.");
        return nil;
    }
    NSURL *dir = items.firstObject.URLByDeletingLastPathComponent;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSURL *item in items) {
        if (![item.URLByDeletingLastPathComponent.path isEqualToString:dir.path]) {
            *err = archive_error(FilesArchiveErrorFailed,
                                 @"The items to archive are not all in the same folder.");
            return nil;
        }
        [names addObject:item.lastPathComponent];
    }

    NSURL *staging = staging_url(dir, name, @"tmp");
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    if (zip) {
        [args addObjectsFromArray:@[@"-r", @"-y"]];
        if (password.length > 0) [args addObject:@"-e"];
        [args addObject:staging.path];
    } else {
        [args addObjectsFromArray:@[format == FilesArchiveFormatTarGz ? @"-cvzf" : @"-cvf",
                                    staging.path, @"--no-mac-metadata"]];
    }
    [args addObject:@"--"];
    [args addObjectsFromArray:names];

    int64_t total = count_entries(items, ^BOOL { return !progress(nil, -1); });
    int status = 0;
    NSString *text = nil;
    run_outcome_t outcome = run_tool(zip ? zip_tool : tar_tool, args, dir,
                                     password, 2, zip ? zip_entry_mark : tar_entry_mark,
                                     ^BOOL(int64_t finished, NSString *entry) {
        /* One entry says nothing of how far along it is. */
        return progress(entry, total > 1 ? MIN(1.0, (double)finished / (double)total) : -1);
    }, &status, &text);
    if (outcome != run_exited || status != 0) {
        remove_quietly(staging);
        *err = outcome == run_cancelled
            ? [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]
            : archive_error(FilesArchiveErrorFailed,
                            outcome == run_not_started ? @"Could not start the archive tool." : text);
        return nil;
    }
    NSError *mv_err = nil;
    NSURL *result = move_into_place(staging, dir, name, NO, &mv_err);
    if (!result) {
        remove_quietly(staging);
        *err = mv_err.code == EEXIST
            ? archive_error(FilesArchiveErrorFailed,
                            [NSString stringWithFormat:@"\"%@\" already exists.", name])
            : mv_err;
    }
    return result;
}

/*
 * run_in_background — runs work on a user-initiated queue, as a job Files
 * waits for before it quits (file_jobs.h), and delivers its result on the
 * main queue.
 *
 * Inputs:
 *   work       — produces the result URL, or nil with an error; stops when
 *                the flag it is given is non-zero
 *   completion — called on the main queue
 */
static void
run_in_background(NSURL *(^work)(atomic_int *cancel, NSError **err),
                  void (^completion)(NSURL *url, NSError *err))
{
    files_job_t *job   = files_job_begin(NULL);
    atomic_int *cancel = files_job_cancel_flag(job);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSURL *url   = work(cancel, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(url, url ? nil : err);
            files_job_end(job);
        });
    });
}

/* ── Create Archive panel ────────────────────────────────────────────── */

static const CGFloat field_w = 260.0;
static const CGFloat field_h = 21.0;
static const CGFloat text_pt = 11.0;   /* every control, as in the other tool windows */

/*
 * FilesArchiveDialog — the Create Archive tool panel: its controls, their
 * actions, and the validation of what was entered.
 */
@interface FilesArchiveDialog : NSObject
@property (nonatomic, strong) SharedToolPanel   *panel;
@property (nonatomic, strong) NSPopUpButton     *format_popup;
@property (nonatomic, strong) NSTextField       *name_field;
@property (nonatomic, strong) NSButton          *password_check;
@property (nonatomic, strong) NSSecureTextField *password_field;
@property (nonatomic, strong) NSSecureTextField *verify_field;
@property (nonatomic, strong) NSTextField       *note;
@property (nonatomic, strong) NSURL             *folder;   /* where the archive will be made */
@property (nonatomic)         FilesArchiveFormat format;   /* the format the name field matches */
@end

@implementation FilesArchiveDialog

/*
 * make_label — a right-aligned caption for a grid row.
 *
 * Inputs:
 *   text — caption
 *
 * Output: label field.
 */
static NSTextField *
make_label(NSString *text)
{
    NSTextField *label = [NSTextField labelWithString:text];
    label.font      = [NSFont systemFontOfSize:text_pt];
    label.alignment = NSTextAlignmentRight;
    return label;
}

/*
 * style_field — gives a text field or popup the tool windows' small size and
 * a fixed width and height (without a fixed height the grid squeezes the
 * text out of its box).
 *
 * Inputs:
 *   control — field or popup button
 */
static void
style_field(NSControl *control)
{
    control.font        = [NSFont systemFontOfSize:text_pt];
    control.controlSize = NSControlSizeSmall;
    control.translatesAutoresizingMaskIntoConstraints = NO;
    [control.widthAnchor constraintEqualToConstant:field_w].active  = YES;
    [control.heightAnchor constraintEqualToConstant:field_h].active = YES;
}

/*
 * init_for:handler: — builds the panel and its controls.
 *
 * Inputs:
 *   items   — items to be archived (non-empty, all in one folder)
 *   handler — as for +prompt_create_for:window:handler:
 *
 * Output: the dialog, set to zip with a default name.
 */
- (instancetype)
init_for:(NSArray<NSURL *> *)items
 handler:(void (^)(NSString *, FilesArchiveFormat, NSString *))handler
{
    self = [super init];
    if (!self) return nil;
    self.folder = items.firstObject.URLByDeletingLastPathComponent;
    self.format = FilesArchiveFormatZip;

    self.format_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    NSArray<NSString *> *titles = @[@"Zip (.zip)", @"Tar, gzip compressed (.tar.gz)",
                                    @"Tar, uncompressed (.tar)"];
    FilesArchiveFormat formats[] = { FilesArchiveFormatZip, FilesArchiveFormatTarGz,
                                     FilesArchiveFormatTar };
    for (NSUInteger i = 0; i < titles.count; i++) {
        [self.format_popup addItemWithTitle:titles[i]];
        self.format_popup.lastItem.tag = formats[i];
    }
    self.format_popup.target = self;
    self.format_popup.action = @selector(format_changed:);

    self.name_field = [NSTextField textFieldWithString:
                       [FilesArchive default_name_for:items format:self.format]];
    self.password_field = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    self.verify_field   = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    for (NSControl *c in @[self.format_popup, self.name_field,
                           self.password_field, self.verify_field]) {
        style_field(c);
    }

    self.password_check = [NSButton checkboxWithTitle:@"Password protect"
                                               target:self
                                               action:@selector(controls_changed:)];
    self.password_check.font        = [NSFont systemFontOfSize:text_pt];
    self.password_check.controlSize = NSControlSizeSmall;
    self.note = [NSTextField wrappingLabelWithString:@""];
    self.note.font                    = [NSFont systemFontOfSize:NSFont.smallSystemFontSize - 1];
    self.note.textColor               = NSColor.secondaryLabelColor;
    self.note.preferredMaxLayoutWidth = field_w;

    NSView *none = NSGridCell.emptyContentView;
    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[make_label(@"Format:"),   self.format_popup],
        @[make_label(@"Name:"),     self.name_field],
        @[none,                     self.password_check],
        @[make_label(@"Password:"), self.password_field],
        @[make_label(@"Verify:"),   self.verify_field],
        @[none,                     self.note],
    ]];
    grid.columnSpacing = 8;
    grid.rowSpacing    = 8;
    grid.rowAlignment  = NSGridRowAlignmentNone;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    for (NSUInteger r = 0; r < 5; r++) [grid rowAtIndex:r].yPlacement = NSGridCellPlacementCenter;

    NSString *what = items.count == 1
        ? [NSString stringWithFormat:@"\"%@\"", items.firstObject.lastPathComponent]
        : [NSString stringWithFormat:@"%lu items", (unsigned long)items.count];
    self.panel = [SharedToolPanel
        panel_with_title:@"Create Archive"
                headline:[NSString stringWithFormat:@"Archive %@", what]
                subtitle:[NSString stringWithFormat:@"In \"%@\"", self.folder.lastPathComponent]
                  symbol:@"archivebox"
                 content:grid
                 buttons:@[@"Create", @"Cancel"]
             destructive:-1
                 handler:^NSString *(NSInteger index) {
        if (index != 0) return nil;
        NSString *problem = [self validation_error];
        if (problem) return problem;
        handler([self final_name], self.format,
                self.password_field.enabled ? self.password_field.stringValue : nil);
        return nil;
    }];
    self.panel.window.initialFirstResponder = self.name_field;

    [self controls_changed:nil];
    return self;
}

/*
 * show_over: — shows the panel with the name's base selected, ready to type.
 *
 * Inputs:
 *   parent — window to centre over; may be nil
 */
- (void)
show_over:(NSWindow *)parent
{
    [self.panel show_over:parent];
    NSString *name = self.name_field.stringValue;
    const char *suffix = archive_suffix_of(name, NULL);
    [self.panel.window makeFirstResponder:self.name_field];
    [self.name_field.currentEditor setSelectedRange:
        NSMakeRange(0, name.length - (suffix ? strlen(suffix) : 0))];
}

/*
 * controls_changed: — enables the password controls only for zip with
 * "Password protect" ticked, and words the note under them.
 *
 * Inputs:
 *   sender — the control that changed (unused)
 */
- (void)
controls_changed:(id)sender
{
    BOOL zip = self.format_popup.selectedItem.tag == FilesArchiveFormatZip;
    self.password_check.enabled = zip;
    BOOL on = zip && self.password_check.state == NSControlStateValueOn;
    self.password_field.enabled = on;
    self.verify_field.enabled   = on;
    self.note.stringValue = zip
        ? @"Zip password protection uses the older ZipCrypto scheme, which is weak."
        : @"Only zip archives can be password protected.";
}

/*
 * format_changed: — swaps the name's extension to the new format's, if it
 * still has the old format's, then updates the password controls.
 *
 * Inputs:
 *   sender — the format popup
 */
- (void)
format_changed:(id)sender
{
    FilesArchiveFormat now = (FilesArchiveFormat)self.format_popup.selectedItem.tag;
    NSString *name   = self.name_field.stringValue;
    FilesArchiveFormat have;
    const char *suffix = archive_suffix_of(name, &have);
    if (suffix && have == self.format) {
        name = [[name substringToIndex:name.length - strlen(suffix)]
                stringByAppendingString:creation_suffix(now)];
        self.name_field.stringValue = name;
    }
    self.format = now;
    [self controls_changed:sender];
}

/*
 * final_name — the typed name, trimmed, with the format's extension added
 * unless it already ends in one of that format's.
 *
 * Output: file name to create.
 */
- (NSString *)
final_name
{
    NSString *name = [self.name_field.stringValue
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    FilesArchiveFormat have;
    if (name.length > 0 && !(archive_suffix_of(name, &have) && have == self.format)) {
        name = [name stringByAppendingString:creation_suffix(self.format)];
    }
    return name;
}

/*
 * validation_error — why Create cannot go ahead yet.
 *
 * Output: a sentence for the panel, or nil if the name and password are
 * acceptable.
 */
- (NSString *)
validation_error
{
    NSString *name = [self final_name];
    if (name.length == 0) return @"Enter a name for the archive.";
    if ([name containsString:@"/"]) return @"The name cannot contain \"/\".";
    struct stat st;
    NSURL *target = [self.folder URLByAppendingPathComponent:name];
    if (lstat(target.fileSystemRepresentation, &st) == 0) {
        return [NSString stringWithFormat:@"\"%@\" already exists in this folder.", name];
    }
    if (self.password_field.enabled) {
        if (self.password_field.stringValue.length == 0) return @"Enter a password.";
        if (![self.password_field.stringValue isEqualToString:self.verify_field.stringValue]) {
            return @"The passwords do not match.";
        }
    }
    return nil;
}

@end

@implementation FilesArchive

/*
 * create_from:name:format:password:progress:completion: — see archive.h.
 */
+ (void)
create_from:(NSArray<NSURL *> *)items
       name:(NSString *)name
     format:(FilesArchiveFormat)format
   password:(NSString *)password
   progress:(files_archive_progress_t)progress
 completion:(void (^)(NSURL *archive, NSError *err))completion
{
    run_in_background(^NSURL *(atomic_int *cancel, NSError **err) {
        return create_sync(items, name, format, password, ^BOOL(NSString *entry, double fraction) {
            return !atomic_load(cancel) && (!progress || progress(entry, fraction));
        }, err);
    }, completion);
}

/*
 * default_name_for:format: — see archive.h.
 */
+ (NSString *)
default_name_for:(NSArray<NSURL *> *)items format:(FilesArchiveFormat)format
{
    NSString *base = items.count == 1 ? items.firstObject.lastPathComponent : @"Archive";
    return [base stringByAppendingString:creation_suffix(format)];
}

/*
 * prompt_create_for:window:handler: — see archive.h.
 */
+ (void)
prompt_create_for:(NSArray<NSURL *> *)items
           window:(NSWindow *)window
          handler:(void (^)(NSString *, FilesArchiveFormat, NSString *))handler
{
    [[[FilesArchiveDialog alloc] init_for:items handler:handler] show_over:window];
}

@end
