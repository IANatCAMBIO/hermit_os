/*
 * session_history.m — every session kept on this Mac.
 */
#import "session_history.h"

#import "claude_paths.h"
#import "transcript_lines.h"
#import "work_time.h"

#include <sys/stat.h>

/* A transcript's title is written again and again as it grows, so its end
 * has it; its folder is in its first records. */
static const NSUInteger tail_size = 128u << 10;
static const NSUInteger head_size = 256u << 10;

/* Longer project names are cut short and given a hash of Claude Code's own. */
static const NSUInteger project_name_max = 200;

/* What a title is taken from, the best first: a name the user gave, the
 * title Claude gave, the last prompt. */
static const struct {
    NSString * __unsafe_unretained type;
    NSString * __unsafe_unretained key;
} title_records[] = {
    { @"custom-title", @"customTitle" },
    { @"agent-name", @"agentName" },
    { @"ai-title", @"aiTitle" },
    { @"last-prompt", @"lastPrompt" },
};
enum { title_record_count = sizeof(title_records) / sizeof(title_records[0]) };

@interface session_record ()
/* What the times are read with, handed on to the session's next record. */
@property (nonatomic) work_time *time;
@property (nonatomic) NSMutableDictionary<NSString *, transcript_lines *> *files;   /* by path */
@end

@implementation session_record

/*
 * row_id — see session_history.h.
 */
- (NSString *)
row_id
{
    return self.session_id;
}

/*
 * span — see session_history.h.
 */
- (int64_t)
span
{
    return self.last - self.first;
}

@end

/*
 * read_part — part of a file.
 *
 * Inputs:
 *   path   — the file
 *   offset — where to start
 *   length — how much to read at most
 *
 * Output: the bytes, or nil.
 */
static NSData *
read_part(NSString *path, uint64_t offset, NSUInteger length)
{
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *data = [file seekToOffset:offset error:NULL] ? [file readDataUpToLength:length error:NULL] : nil;

    [file closeAndReturnError:NULL];
    return data;
}

/*
 * each_line — call a block with each line of some text that contains a word.
 *
 * Inputs:
 *   text — the text
 *   word — the word
 *   body — given the line's object (nil if it is not a whole JSON object);
 *          returns NO to stop
 */
static void
each_line(NSData *text, const char *word, BOOL (^body)(NSDictionary *record))
{
    const char *line = text.bytes, *end = line + text.length;

    while (line < end) {
        const char *stop = memchr(line, '\n', (size_t)(end - line)) ?: end;
        size_t length = (size_t)(stop - line);

        if (memmem(line, length, word, strlen(word)) != NULL &&
            !body(claude_json_object([NSData dataWithBytesNoCopy:(void *)line length:length freeWhenDone:NO]))) {
            return;
        }
        line = stop + 1;
    }
}

/*
 * read_title — a session's title.
 *
 * Inputs:
 *   path — the transcript
 *   size — its size
 *
 * Output: the title.
 */
static NSString *
read_title(NSString *path, int64_t size)
{
    NSString *__strong found[title_record_count] = { nil };
    NSString *__strong *titles = found;
    uint64_t offset = size > (int64_t)tail_size ? (uint64_t)size - tail_size : 0;
    NSData *tail = read_part(path, offset, tail_size);

    for (int i = 0; i < title_record_count; i++) {
        NSString *word = [NSString stringWithFormat:@"\"type\":\"%@\"", title_records[i].type];

        each_line(tail, word.UTF8String, ^BOOL(NSDictionary *record) {
            NSString *title = claude_one_line(claude_string(record, title_records[i].key));

            if ([claude_string(record, @"type") isEqualToString:title_records[i].type] && title.length > 0) {
                titles[i] = title;      /* the last one counts */
            }
            return YES;
        });
        if (titles[i] != nil) {
            return titles[i];
        }
    }
    return @"Untitled session";
}

/*
 * read_folder — the folder a session was started in.  The session may have
 * moved about since; the first folder that gives the project's name is it.
 *
 * Inputs:
 *   path — the transcript
 *
 * Output: the folder; "" if the transcript does not say.
 */
static NSString *
read_folder(NSString *path)
{
    NSString *project = path.stringByDeletingLastPathComponent.lastPathComponent;
    __block NSString *first = nil, *match = nil;

    each_line(read_part(path, 0, head_size), "\"cwd\":\"", ^BOOL(NSDictionary *record) {
        NSString *folder = claude_string(record, @"cwd");

        first = first ?: folder;
        match = folder != nil && [claude_project_name(folder) isEqualToString:project] ? folder : nil;
        return match == nil;
    });
    return match ?: first ?: @"";
}

/*
 * read_time — how long a session was worked on: read what was added to its
 * transcript and its subagents' since the last time.
 *
 * Inputs:
 *   record — the session, its transcript set; its times are set
 *   before — its record of the earlier read, or nil
 */
static void
read_time(session_record *record, session_record *before)
{
    NSString *agents = [record.transcript.stringByDeletingPathExtension stringByAppendingPathComponent:@"subagents"];
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithObject:record.transcript];
    work_time *time = before.time ?: [[work_time alloc] init];

    record.time = time;
    record.files = before.files ?: [NSMutableDictionary dictionary];
    for (NSString *file in [NSFileManager.defaultManager enumeratorAtPath:agents]) {
        if ([file.pathExtension isEqualToString:@"jsonl"]) {
            [paths addObject:[agents stringByAppendingPathComponent:file]];
        }
    }
    for (NSString *path in paths) {
        if (record.files[path] == nil) {
            record.files[path] = [[transcript_lines alloc] init_with_path:path types:transcript_timed_types()];
        }
        [record.files[path] read:^(NSDictionary *line) {
            int64_t moment = claude_time(line);

            if (moment > 0) {
                [time add:moment];
            }
        } restarted:nil];
    }
    record.active = time.active;
    record.first = time.first;
    record.last = time.last;
}

/*
 * session_history_read — see session_history.h.
 */
NSArray<session_record *> *
session_history_read(NSArray<session_record *> *known)
{
    NSMutableDictionary<NSString *, session_record *> *sessions = [NSMutableDictionary dictionary];
    NSMutableArray<session_record *> *changed = [NSMutableArray array];
    NSDictionary<NSString *, session_record *> *before =
        [NSDictionary dictionaryWithObjects:known ?: @[] forKeys:[known valueForKey:@"transcript"] ?: @[]];

    for (NSString *dir in claude_project_dirs()) {
        for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]) {
            NSString *path = [dir stringByAppendingPathComponent:file];
            struct stat info;

            if (![file.pathExtension isEqualToString:@"jsonl"] ||
                stat(path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) {
                continue;
            }
            @autoreleasepool {
                session_record *record = before[path];

                if (record == nil || record.modified != info.st_mtimespec.tv_sec || record.size != info.st_size) {
                    NSString *folder = record.folder;

                    record = [[session_record alloc] init];
                    record.transcript = path;
                    record.session_id = file.stringByDeletingPathExtension;
                    record.modified = info.st_mtimespec.tv_sec;
                    record.size = info.st_size;
                    record.title = read_title(path, info.st_size);
                    record.folder = folder.length > 0 ? folder : read_folder(path);
                    [changed addObject:record];
                }
                /* A session given another folder has two transcripts: the
                 * one it went on in is the session. */
                if (sessions[record.session_id] == nil ||
                    sessions[record.session_id].modified < record.modified) {
                    sessions[record.session_id] = record;
                }
            }
        }
    }
    /* Whole transcripts are read the first time, which is seconds of work one
     * after the other; none has to do with another. */
    dispatch_apply(changed.count, DISPATCH_APPLY_AUTO, ^(size_t i) {
        @autoreleasepool {
            read_time(changed[i], before[changed[i].transcript]);
        }
    });
    return sessions.allValues;
}

/*
 * session_trash — see session_history.h.
 */
BOOL
session_trash(session_record *record, NSError **error)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *extras = record.transcript.stringByDeletingPathExtension;

    if (![files trashItemAtURL:[NSURL fileURLWithPath:record.transcript] resultingItemURL:NULL error:error]) {
        return NO;
    }
    return ![files fileExistsAtPath:extras] ||
           [files trashItemAtURL:[NSURL fileURLWithPath:extras] resultingItemURL:NULL error:error];
}

/*
 * session_adopt — see session_history.h.
 */
BOOL
session_adopt(session_record *record, NSString *folder, NSError **error)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *project = claude_project_name(folder);
    NSString *dir = [record.transcript.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent
                        stringByAppendingPathComponent:project];
    NSString *copy = [dir stringByAppendingPathComponent:record.transcript.lastPathComponent];
    NSString *extras = record.transcript.stringByDeletingPathExtension;

    if (project.length > project_name_max) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInvalidFileNameError
                                     userInfo:@{ NSLocalizedDescriptionKey : @"That folder's path is too long." }];
        }
        return NO;
    }
    if ([files fileExistsAtPath:copy]) {
        return YES;
    }
    if (![files createDirectoryAtPath:dir withIntermediateDirectories:YES
                           attributes:@{ NSFilePosixPermissions : @0700 } error:error] ||
        ![files copyItemAtPath:record.transcript toPath:copy error:error]) {
        return NO;
    }
    /* The copy is the session from now on: it has to be the newer one. */
    [files setAttributes:@{ NSFileModificationDate : NSDate.date } ofItemAtPath:copy error:NULL];
    return ![files fileExistsAtPath:extras] ||
           [files copyItemAtPath:extras toPath:copy.stringByDeletingPathExtension error:error];
}
