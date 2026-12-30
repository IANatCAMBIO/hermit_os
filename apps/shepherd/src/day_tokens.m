/*
 * day_tokens.m — how many tokens Claude Code has used each day, and
 * how long it was worked with.
 */
#import "day_tokens.h"

#import "claude_paths.h"
#import "transcript_lines.h"
#import "transcript_reader.h"
#import "work_time.h"

static const NSTimeInterval save_every = 60;    /* seconds between writes of the file */

/*
 * day_format — how a day is written in the file.
 *
 * Output: the formatter, for days as they are here.
 */
static NSDateFormatter *
day_format(void)
{
    NSDateFormatter *format = [[NSDateFormatter alloc] init];

    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    format.dateFormat = @"yyyy-MM-dd";
    return format;
}

/*
 * file_keys — what is asked of a file to tell whether to read it.
 *
 * Output: the keys.
 */
static NSArray<NSURLResourceKey> *
file_keys(void)
{
    return @[ NSURLIsRegularFileKey, NSURLContentModificationDateKey ];
}

@implementation usage_day

/*
 * init_with_date:ident:tokens:active:first:last: — a day.
 *
 * Inputs:
 *   date   — its midnight
 *   ident  — the day as day_format has it
 *   tokens — what was used on it
 *   active, first, last — its time; 0 if not known
 *
 * Output: the record.
 */
- (instancetype)
init_with_date:(NSDate *)date ident:(NSString *)ident tokens:(int64_t)tokens active:(int64_t)active
         first:(int64_t)first last:(int64_t)last
{
    self = [super init];
    if (self != nil) {
        _date = date;
        _row_id = [ident copy];
        _tokens = tokens;
        _active = active;
        _first = first;
        _last = last;
    }
    return self;
}

/*
 * span — see day_tokens.h.
 */
- (int64_t)
span
{
    return self.last - self.first;
}

@end

@implementation day_tokens {
    NSString *_path;
    NSMutableDictionary<NSString *, usage_day *> *_days;    /* what is kept, by day */
    BOOL _changed;                  /* _days is not what the file has          */
    NSDate *_saved_at;              /* nil: to be saved at the next chance     */

    NSDate *_since;                 /* the start of the first day being counted;
                                     * earlier ones are done with.  nil: not read */
    NSMutableDictionary<NSString *, transcript_lines *> *_files;    /* by path */

    /* Each message's tokens, by its id: a message is written as several
     * lines, and a session copied or branched repeats its messages. */
    NSMutableDictionary<NSString *, NSNumber *> *_messages;
    NSMutableDictionary<NSString *, NSNumber *> *_counted;  /* by day, from _since on */
    NSMutableDictionary<NSString *, work_time *> *_times;   /* the same            */
    NSMutableDictionary<NSNumber *, NSString *> *_minutes;  /* the day here of a minute since the epoch */
    NSDateFormatter *_format;
}

/*
 * init_with_path: — see day_tokens.h.
 */
- (instancetype)
init_with_path:(NSString *)path
{
    self = [super init];
    if (self != nil) {
        _path = [path copy];
        _format = day_format();
    }
    return self;
}

/*
 * load — read the file.  What is not a day and a number in it is left out.
 *
 * Output: the day to count from: the last in it, which may not have been over
 *         when it was written; the distant past if there is none, or if one
 *         is from before the times were kept.
 */
- (NSDate *)
load
{
    NSDictionary *kept = claude_json_object([NSData dataWithContentsOfFile:_path]);
    NSDate *last = NSDate.distantPast;
    BOOL timed = YES;

    _days = [NSMutableDictionary dictionary];
    for (NSString *ident in kept) {
        NSDate *date = [_format dateFromString:ident];
        NSDictionary *day = claude_dictionary(kept, ident);
        int64_t tokens = day != nil ? claude_number(day, @"tokens") : claude_number(kept, ident);

        if (date != nil && tokens > 0) {
            _days[ident] = [[usage_day alloc] init_with_date:date ident:ident tokens:tokens
                                                      active:claude_number(day, @"active")
                                                       first:claude_number(day, @"first")
                                                        last:claude_number(day, @"last")];
            last = [last laterDate:date];
            timed = timed && day != nil;
        }
    }
    return timed ? last : NSDate.distantPast;
}

/*
 * save — write the file, if the days have changed; not every time while a
 * session works.
 */
- (void)
save
{
    NSMutableDictionary<NSString *, NSDictionary *> *kept = [NSMutableDictionary dictionary];
    NSData *data;

    if (!_changed || (_saved_at != nil && -_saved_at.timeIntervalSinceNow < save_every)) {
        return;
    }
    for (usage_day *day in _days.allValues) {
        kept[day.row_id] = @{ @"tokens" : @(day.tokens), @"active" : @(day.active), @"first" : @(day.first),
                              @"last" : @(day.last) };
    }
    data = [NSJSONSerialization dataWithJSONObject:kept
                                           options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:NULL];
    [NSFileManager.defaultManager createDirectoryAtPath:_path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:NULL];
    /* If it cannot be written, it is tried again in a while. */
    _changed = ![data writeToFile:_path atomically:YES];
    _saved_at = NSDate.date;
}

/*
 * start_from: — count afresh from the start of a day; those before it are
 * done with.
 *
 * Inputs:
 *   midnight — the start of the day
 */
- (void)
start_from:(NSDate *)midnight
{
    _since = midnight;
    _files = [NSMutableDictionary dictionary];
    _messages = [NSMutableDictionary dictionary];
    _counted = [NSMutableDictionary dictionary];
    _times = [NSMutableDictionary dictionary];
    _minutes = [NSMutableDictionary dictionary];
    _saved_at = nil;
}

/*
 * read_on: — see day_tokens.h.
 */
- (NSArray<usage_day *> *)
read_on:(NSDate *)now
{
    return [self read_on:now changed:nil];
}

/*
 * read_on:changed: — see day_tokens.h.
 */
- (NSArray<usage_day *> *)
read_on:(NSDate *)now changed:(NSArray<NSString *> *)paths
{
    NSDate *midnight = [NSCalendar.currentCalendar startOfDayForDate:now];

    if (_since == nil) {
        [self start_from:[self load]];
        paths = nil;
    }
    if (![midnight isEqualToDate:_since]) {
        [self scan];                /* what the days before had still to come */
        [self start_from:midnight];
        paths = nil;
    }
    if (paths == nil) {
        [self scan];
    } else {
        for (NSString *path in paths) {
            [self look_at:[NSURL fileURLWithPath:path isDirectory:NO]];
        }
        [self keep_counted];
    }
    [self save];
    return _days.allValues;
}

/*
 * look_at: — count what was added to a file, if it is a transcript written
 * to since the first day being counted.
 *
 * Inputs:
 *   url — the file, which may be gone
 */
- (void)
look_at:(NSURL *)url
{
    @autoreleasepool {
        NSDictionary *values = [url.pathExtension isEqualToString:@"jsonl"]
                                   ? [url resourceValuesForKeys:file_keys() error:NULL] : nil;

        if ([values[NSURLIsRegularFileKey] boolValue] &&
            [values[NSURLContentModificationDateKey] compare:_since] != NSOrderedAscending) {
            [self read_file:url.path];
        }
    }
}

/*
 * keep_counted — keep what was counted, of each day.
 */
- (void)
keep_counted
{
    for (NSString *ident in _counted) {
        [self keep:ident];
    }
}

/*
 * scan — count what was added to any transcript, and keep it.
 */
- (void)
scan
{
    for (NSString *dir in claude_project_dirs()) {
        /* A session's subagents have transcripts of their own, in folders
         * under the project's. */
        NSDirectoryEnumerator<NSURL *> *tree =
            [NSFileManager.defaultManager enumeratorAtURL:[NSURL fileURLWithPath:dir] includingPropertiesForKeys:file_keys()
                                                  options:0 errorHandler:nil];

        for (NSURL *url in tree) {
            [self look_at:url];
        }
    }
    [self keep_counted];
}

/*
 * keep: — put what was counted of a day with what is kept of it.  Less than
 * that means that a transcript counted then is gone.
 *
 * Inputs:
 *   ident — the day
 */
- (void)
keep:(NSString *)ident
{
    usage_day *kept = _days[ident];
    work_time *time = _times[ident];
    int64_t tokens = MAX(kept.tokens, _counted[ident].longLongValue);
    int64_t active = MAX(kept.active, time.active), last = MAX(kept.last, time.last);
    int64_t first = kept.first > 0 ? MIN(kept.first, time.first) : time.first;

    if (kept == nil || tokens != kept.tokens || active != kept.active || first != kept.first || last != kept.last) {
        _days[ident] = [[usage_day alloc] init_with_date:[_format dateFromString:ident] ident:ident tokens:tokens
                                                  active:active first:first last:last];
        _changed = YES;
    }
}

/*
 * day_of: — the day here on which something was written.
 *
 * Inputs:
 *   time — when, in seconds since the epoch
 *
 * Output: the day as the file has it.
 */
- (NSString *)
day_of:(int64_t)time
{
    NSNumber *minute = @(time / 60);
    NSString *day = _minutes[minute];

    if (day == nil) {
        day = [_format stringFromDate:[NSDate dateWithTimeIntervalSince1970:time]];
        _minutes[minute] = day;
    }
    return day;
}

/*
 * read_file: — count what was added to a transcript.
 *
 * Inputs:
 *   path — the transcript
 */
- (void)
read_file:(NSString *)path
{
    if (_files[path] == nil) {
        _files[path] = [[transcript_lines alloc] init_with_path:path types:transcript_timed_types()];
    }
    [_files[path] read:^(NSDictionary *record) {
        NSDictionary *message = claude_dictionary(record, @"message");
        NSString *ident = claude_string(message, @"id"), *day;
        int64_t time = claude_time(record);
        transcript_usage usage = transcript_usage_of(message);
        int64_t used = usage.input + usage.output + usage.cache_write;
        int64_t before = ident != nil ? self->_messages[ident].longLongValue : 0;

        if (time == 0 || time < self->_since.timeIntervalSince1970) {
            return;
        }
        day = [self day_of:time];
        if (self->_times[day] == nil) {
            self->_times[day] = [[work_time alloc] init];
        }
        [self->_times[day] add:time];
        if (ident == nil || used <= before) {
            return;
        }
        self->_messages[ident] = @(used);
        self->_counted[day] = @(self->_counted[day].longLongValue + used - before);
    } restarted:nil];
}

@end

/*
 * usage_last_days — see day_tokens.h.
 */
NSArray<usage_day *> *
usage_last_days(NSArray<usage_day *> *days, NSDate *now, NSInteger count)
{
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *midnight = [calendar startOfDayForDate:now];
    NSDateFormatter *format = day_format();
    NSMutableArray<usage_day *> *last = [NSMutableArray array];

    for (NSInteger ago = count - 1; ago >= 0; ago--) {
        NSDate *date = [calendar dateByAddingUnit:NSCalendarUnitDay value:-ago toDate:midnight options:0];
        NSString *ident = [format stringFromDate:date];
        NSUInteger index = [days indexOfObjectPassingTest:^BOOL(usage_day *day, NSUInteger at, BOOL *stop) {
            return [day.row_id isEqualToString:ident];
        }];

        [last addObject:index != NSNotFound ? days[index]
                                            : [[usage_day alloc] init_with_date:date ident:ident tokens:0 active:0 first:0
                                                                           last:0]];
    }
    return last;
}

/*
 * token_text — see day_tokens.h.
 */
NSString *
token_text(int64_t tokens)
{
    static const struct {
        double size;
        const char *letter;
    } units[] = { { 1e9, "B" }, { 1e6, "M" }, { 1e3, "k" } };

    for (size_t i = 0; i < sizeof(units) / sizeof(units[0]); i++) {
        /* A little less than a unit would round up to "1000k". */
        if (tokens >= units[i].size * 0.99995 && tokens >= 1000) {
            int64_t tenths = llround((double)tokens / units[i].size * 10);

            return tenths % 10 == 0 ? [NSString stringWithFormat:@"%lld%s", tenths / 10, units[i].letter]
                                    : [NSString stringWithFormat:@"%lld.%lld%s", tenths / 10, tenths % 10,
                                                                 units[i].letter];
        }
    }
    return [NSString stringWithFormat:@"%lld", tokens];
}

/*
 * token_exact_text — see day_tokens.h.
 */
NSString *
token_exact_text(int64_t tokens)
{
    return [NSNumberFormatter localizedStringFromNumber:@(tokens) numberStyle:NSNumberFormatterDecimalStyle];
}
