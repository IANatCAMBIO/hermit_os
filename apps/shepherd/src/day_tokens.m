/*
 * day_tokens.m — how many tokens Claude Code has used each day.
 */
#import "day_tokens.h"

#import "claude_paths.h"
#import "transcript_lines.h"
#import "transcript_reader.h"

static const NSTimeInterval save_every = 60;    /* seconds between writes of the file */
static const NSUInteger minute_length = 16;     /* of "2026-12-27T14:05"              */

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

@implementation usage_day

/*
 * init_with_date:ident:tokens: — a day.
 *
 * Inputs:
 *   date   — its midnight
 *   ident  — the day as day_format has it
 *   tokens — what was used on it
 *
 * Output: the record.
 */
- (instancetype)
init_with_date:(NSDate *)date ident:(NSString *)ident tokens:(int64_t)tokens
{
    self = [super init];
    if (self != nil) {
        _date = date;
        _row_id = [ident copy];
        _tokens = tokens;
    }
    return self;
}

@end

@implementation day_tokens {
    NSString *_path;
    NSMutableDictionary<NSString *, NSNumber *> *_days;     /* what is kept, by day */
    BOOL _changed;                  /* _days is not what the file has          */
    NSDate *_saved_at;              /* nil: to be saved at the next chance     */

    NSDate *_since;                 /* the start of the first day being counted;
                                     * earlier ones are done with.  nil: not read */
    NSString *_from;                /* the same as a transcript's times start  */
    NSMutableDictionary<NSString *, transcript_lines *> *_files;    /* by path */

    /* Each message's tokens, by its id: a message is written as several
     * lines, and a session copied or branched repeats its messages. */
    NSMutableDictionary<NSString *, NSNumber *> *_messages;
    NSMutableDictionary<NSString *, NSNumber *> *_counted;  /* by day, from _since on */
    NSMutableDictionary<NSString *, NSString *> *_minutes;  /* the day here of a UTC minute */
    NSISO8601DateFormatter *_times;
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
        _times = [[NSISO8601DateFormatter alloc] init];
        _format = day_format();
    }
    return self;
}

/*
 * load — read the file.  What is not a day and a number in it is left out.
 *
 * Output: the last day in it, which may not have been over when it was
 *         written; the distant past if there is none.
 */
- (NSDate *)
load
{
    NSDictionary *kept = claude_json_object([NSData dataWithContentsOfFile:_path]);
    NSDate *last = NSDate.distantPast;

    _days = [NSMutableDictionary dictionary];
    for (NSString *ident in kept) {
        NSDate *date = [_format dateFromString:ident];
        int64_t tokens = claude_number(kept, ident);

        if (date != nil && tokens > 0) {
            _days[ident] = @(tokens);
            last = [last laterDate:date];
        }
    }
    return last;
}

/*
 * save — write the file, if the days have changed; not every time while a
 * session works.
 */
- (void)
save
{
    NSData *data;

    if (!_changed || (_saved_at != nil && -_saved_at.timeIntervalSinceNow < save_every)) {
        return;
    }
    data = [NSJSONSerialization dataWithJSONObject:_days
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
    NSString *text = [_times stringFromDate:midnight];

    _since = midnight;
    /* Without the Z: a transcript's times go on with fractions of a second. */
    _from = [text substringToIndex:text.length - 1];
    _files = [NSMutableDictionary dictionary];
    _messages = [NSMutableDictionary dictionary];
    _counted = [NSMutableDictionary dictionary];
    _minutes = [NSMutableDictionary dictionary];
    _saved_at = nil;
}

/*
 * read_on: — see day_tokens.h.
 */
- (NSArray<usage_day *> *)
read_on:(NSDate *)now
{
    NSDate *midnight = [NSCalendar.currentCalendar startOfDayForDate:now];
    NSMutableArray<usage_day *> *days = [NSMutableArray array];

    if (_since == nil) {
        [self start_from:[self load]];
    }
    if (![midnight isEqualToDate:_since]) {
        [self scan];                /* what the days before had still to come */
        [self start_from:midnight];
    }
    [self scan];
    [self save];
    for (NSString *ident in _days) {
        [days addObject:[[usage_day alloc] init_with_date:[_format dateFromString:ident] ident:ident
                                                   tokens:_days[ident].longLongValue]];
    }
    return days;
}

/*
 * scan — count what was added to the transcripts.
 */
- (void)
scan
{
    NSArray<NSURLResourceKey> *keys = @[ NSURLIsRegularFileKey, NSURLContentModificationDateKey ];

    for (NSString *dir in claude_project_dirs()) {
        /* A session's subagents have transcripts of their own, in folders
         * under the project's. */
        NSDirectoryEnumerator<NSURL *> *tree =
            [NSFileManager.defaultManager enumeratorAtURL:[NSURL fileURLWithPath:dir] includingPropertiesForKeys:keys
                                                  options:0 errorHandler:nil];

        for (NSURL *url in tree) {
            @autoreleasepool {
                NSDictionary *values = [url.pathExtension isEqualToString:@"jsonl"]
                                           ? [url resourceValuesForKeys:keys error:NULL] : nil;

                if ([values[NSURLIsRegularFileKey] boolValue] &&
                    [values[NSURLContentModificationDateKey] compare:_since] != NSOrderedAscending) {
                    [self read_file:url.path];
                }
            }
        }
    }
}

/*
 * day_of: — the day here on which something was written.
 *
 * Inputs:
 *   time — when, as a transcript has it: "2026-12-27T14:05:09.123Z"
 *
 * Output: the day as the file has it, or nil if that is no time.
 */
- (NSString *)
day_of:(NSString *)time
{
    NSString *minute = time.length > minute_length ? [time substringToIndex:minute_length] : nil;
    NSString *day = minute != nil ? _minutes[minute] : nil;

    if (minute != nil && day == nil) {
        NSDate *date = [_times dateFromString:[minute stringByAppendingString:@":00Z"]];

        day = date != nil ? [_format stringFromDate:date] : nil;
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
        _files[path] = [[transcript_lines alloc] init_with_path:path types:@[ @"assistant" ]];
    }
    [_files[path] read:^(NSDictionary *record) {
        NSDictionary *message = claude_dictionary(record, @"message");
        NSString *ident = claude_string(message, @"id"), *time = claude_string(record, @"timestamp");
        transcript_usage usage = transcript_usage_of(message);
        int64_t used = usage.input + usage.output + usage.cache_write;
        int64_t before = ident != nil ? self->_messages[ident].longLongValue : 0;
        NSString *day;

        /* Both are UTC in one format, so their order is that of the text. */
        if (ident == nil || time == nil || [time compare:self->_from options:NSLiteralSearch] == NSOrderedAscending ||
            used <= before || (day = [self day_of:time]) == nil) {
            return;
        }
        self->_messages[ident] = @(used);
        self->_counted[day] = @(self->_counted[day].longLongValue + used - before);
        /* Less than what is kept: a transcript counted then is gone. */
        if (self->_counted[day].longLongValue > self->_days[day].longLongValue) {
            self->_days[day] = self->_counted[day];
            self->_changed = YES;
        }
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
                                            : [[usage_day alloc] init_with_date:date ident:ident tokens:0]];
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
