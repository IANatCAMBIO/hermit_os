/*
 * day_tokens.m — how many tokens Claude Code has used today.
 */
#import "day_tokens.h"

#import "claude_paths.h"
#import "transcript_lines.h"
#import "transcript_reader.h"

@implementation day_tokens {
    NSDate *_midnight;              /* the start of the day counted            */
    NSString *_from;                /* the same as a transcript's times start  */
    NSMutableDictionary<NSString *, transcript_lines *> *_files;    /* by path */

    /* Each message's tokens, by its id: a message is written as several
     * lines, and a session copied or branched repeats its messages. */
    NSMutableDictionary<NSString *, NSNumber *> *_messages;
    int64_t _total;
}

/*
 * start_day: — forget the day before.
 *
 * Inputs:
 *   midnight — the start of the new one
 */
- (void)
start_day:(NSDate *)midnight
{
    NSISO8601DateFormatter *format = [[NSISO8601DateFormatter alloc] init];
    NSString *text = [format stringFromDate:midnight];

    _midnight = midnight;
    /* Without the Z: a transcript's times go on with fractions of a second. */
    _from = [text substringToIndex:text.length - 1];
    _files = [NSMutableDictionary dictionary];
    _messages = [NSMutableDictionary dictionary];
    _total = 0;
}

/*
 * count_on: — see day_tokens.h.
 */
- (int64_t)
count_on:(NSDate *)now
{
    NSArray<NSURLResourceKey> *keys = @[ NSURLIsRegularFileKey, NSURLContentModificationDateKey ];
    NSDate *midnight = [NSCalendar.currentCalendar startOfDayForDate:now];

    if (![midnight isEqualToDate:_midnight]) {
        [self start_day:midnight];
    }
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
                    [values[NSURLContentModificationDateKey] compare:midnight] != NSOrderedAscending) {
                    [self read_file:url.path];
                }
            }
        }
    }
    return _total;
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

        /* Both are UTC in one format, so their order is that of the text. */
        if (ident == nil || time == nil || [time compare:self->_from options:NSLiteralSearch] == NSOrderedAscending ||
            used <= before) {
            return;
        }
        self->_messages[ident] = @(used);
        self->_total += used - before;
    } restarted:nil];
}

@end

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
