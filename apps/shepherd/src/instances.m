/*
 * instances.m — the Claude Code instances running on this Mac.
 */
#import "instances.h"

#import "claude_paths.h"
#import "transcript_reader.h"

#include <signal.h>
#include <time.h>
#include <xlocale.h>

#include "processes.h"

/* The registry and the kernel round a start time their own ways. */
static const time_t start_slack = 2;

static NSString *const registry_dir = @"sessions";

@implementation instance_record

/*
 * used_tokens — see instances.h.
 */
- (int64_t)
used_tokens
{
    return self.input_tokens + self.output_tokens + self.cache_write_tokens;
}

/*
 * row_id — see instances.h.
 */
- (NSString *)
row_id
{
    return [NSString stringWithFormat:@"%d", self.pid];
}

@end

/*
 * same_process — whether a process is the one a registry file is about: the
 * file of an instance that was killed stays behind, and its pid is used again.
 *
 * Inputs:
 *   info    — the process
 *   started — the file's "procStart", e.g. "Thu Dec 24 16:59:16 2026", UTC;
 *             nil in files that have none
 *
 * Output: YES if it is, or there is no telling.
 */
static BOOL
same_process(const process_info_t *info, NSString *started)
{
    struct tm parts = { 0 };

    if (started == nil || strptime_l(started.UTF8String, "%a %b %d %H:%M:%S %Y", &parts, NULL) == NULL) {
        return YES;
    }
    return labs(timegm(&parts) - info->started) <= start_slack;
}

/*
 * span_text — a length of time, roughly: "5 min", "3 h", "2 days".
 *
 * Inputs:
 *   seconds — the length
 *
 * Output: the text.
 */
static NSString *
span_text(int64_t seconds)
{
    if (seconds < 60) {
        return @"less than a minute";
    }
    if (seconds < 3600) {
        return [NSString stringWithFormat:@"%lld min", seconds / 60];
    }
    if (seconds < 2 * 86400) {
        return [NSString stringWithFormat:@"%lld h", seconds / 3600];
    }
    return [NSString stringWithFormat:@"%lld days", seconds / 86400];
}

@implementation instance_monitor {
    NSMutableDictionary<NSString *, transcript_reader *> *_readers;   /* by transcript */
}

/*
 * init — a monitor that has read nothing.
 *
 * Output: the monitor.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _readers = [NSMutableDictionary dictionary];
    }
    return self;
}

/*
 * read — see instances.h.
 */
- (NSArray<instance_record *> *)
read
{
    NSString *dir = claude_path(registry_dir);
    NSMutableArray<instance_record *> *records = [NSMutableArray array];
    NSMutableSet<NSString *> *followed = [NSMutableSet set];

    for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL]) {
        NSString *path = [dir stringByAppendingPathComponent:file];
        instance_record *record = [file.pathExtension isEqualToString:@"json"]
            ? [self record_from:claude_json_object([NSData dataWithContentsOfFile:path])] : nil;

        if (record != nil) {
            [records addObject:record];
            [followed addObject:record.transcript ?: @""];
        }
    }
    for (NSString *path in _readers.allKeys) {
        if (![followed containsObject:path]) {
            [_readers removeObjectForKey:path];
        }
    }
    return records;
}

/*
 * record_from: — the instance a registry file is about.
 *
 * Inputs:
 *   entry — the file's object, or nil
 *
 * Output: the record, or nil if it is not running.
 */
- (instance_record *)
record_from:(NSDictionary *)entry
{
    instance_record *record = [[instance_record alloc] init];
    NSString *status = claude_string(entry, @"status");
    process_info_t info;

    record.pid = (pid_t)claude_number(entry, @"pid");
    record.session_id = claude_string(entry, @"sessionId");
    record.folder = claude_string(entry, @"cwd") ?: @"";
    if (record.session_id == nil || record.pid <= 0 || !process_read(record.pid, &info) ||
        !same_process(&info, claude_string(entry, @"procStart"))) {
        return nil;
    }
    record.tty = @(info.tty);
    record.started = info.started;
    record.name = claude_string(entry, @"name") ?: record.folder.lastPathComponent;
    record.transcript = claude_transcript_path(record.session_id, record.folder);

    transcript_reader *reader = [self reader_for:record.transcript];

    [reader update];
    record.model = reader.model;
    record.context_tokens = reader.context_tokens;
    record.input_tokens = reader.input_tokens;
    record.output_tokens = reader.output_tokens;
    record.cache_write_tokens = reader.cache_write_tokens;
    record.cache_read_tokens = reader.cache_read_tokens;
    if (status == nil || [status isEqualToString:@"idle"]) {
        int64_t since = claude_number(entry, @"statusUpdatedAt") / 1000;

        record.state = instance_state_idle;
        record.activity = since > 0 ? [@"Idle for " stringByAppendingString:span_text(time(NULL) - since)] : @"";
    } else if ([status isEqualToString:@"busy"] && !reader.asks_user) {
        record.state = instance_state_busy;
        record.activity = reader.activity ?: @"Starting";
    } else {
        /* Any other word is a kind of waiting. */
        NSString *reason = claude_one_line(claude_string(entry, @"waitingFor"));

        record.state = instance_state_waiting;
        record.activity = reason.length > 0 ? [@"Waiting for you: " stringByAppendingString:reason]
                                            : reader.activity ?: @"Waiting for you";
    }
    return record;
}

/*
 * reader_for: — the reader of a transcript, kept between reads.
 *
 * Inputs:
 *   path — the transcript; may be nil
 *
 * Output: the reader; nil for no transcript.
 */
- (transcript_reader *)
reader_for:(NSString *)path
{
    if (path != nil && _readers[path] == nil) {
        _readers[path] = [[transcript_reader alloc] init_with_path:path];
    }
    return path != nil ? _readers[path] : nil;
}

@end

/*
 * instance_state_text — see instances.h.
 */
NSString *
instance_state_text(instance_state state)
{
    switch (state) {
    case instance_state_waiting:
        return @"Needs you";
    case instance_state_busy:
        return @"Busy";
    case instance_state_idle:
        return @"Idle";
    }
    return @"";
}

/*
 * instance_quit — see instances.h.  The pid may be another process's by now.
 */
BOOL
instance_quit(instance_record *record)
{
    process_info_t info;

    return process_read(record.pid, &info) && info.started == (time_t)record.started &&
           kill(record.pid, SIGTERM) == 0;
}
