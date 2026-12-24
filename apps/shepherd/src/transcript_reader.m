/*
 * transcript_reader.m — follows one session's transcript.
 */
#import "transcript_reader.h"

#import "claude_paths.h"

#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const size_t read_block = 4u << 20;
static const NSUInteger detail_max = 200;   /* characters of a command or a prompt shown */

/* How each tool's call is put into words: the verb, and the input that says
 * the rest, the first of the two that is there. */
static const struct {
    NSString * __unsafe_unretained tool;
    NSString * __unsafe_unretained verb;
    NSString * __unsafe_unretained keys[2];
    BOOL is_path;       /* the input is a path: its last part is enough */
} tool_words[] = {
    { @"Bash", @"Running:", { @"description", @"command" }, NO },
    { @"Read", @"Reading", { @"file_path", nil }, YES },
    { @"Edit", @"Editing", { @"file_path", nil }, YES },
    { @"Write", @"Writing", { @"file_path", nil }, YES },
    { @"NotebookEdit", @"Editing", { @"notebook_path", nil }, YES },
    { @"Grep", @"Searching for", { @"pattern", nil }, NO },
    { @"Glob", @"Finding files:", { @"pattern", nil }, NO },
    { @"Agent", @"Agent:", { @"description", @"prompt" }, NO },
    { @"Task", @"Agent:", { @"description", @"prompt" }, NO },
    { @"WebSearch", @"Searching the web:", { @"query", nil }, NO },
    { @"WebFetch", @"Fetching", { @"url", nil }, NO },
    { @"Skill", @"Using the skill", { @"skill", nil }, NO },
    { @"AskUserQuestion", @"Asking you a question", { nil, nil }, NO },
    { @"ExitPlanMode", @"Waiting for you to approve its plan", { nil, nil }, NO },
};

/* The tools that wait for the user. */
static NSString *const asking_tools[] = { @"AskUserQuestion", @"ExitPlanMode" };

/* One request's token counts. */
typedef struct {
    int64_t input;
    int64_t output;
    int64_t cache_write;
    int64_t cache_read;
} usage_t;

@implementation transcript_reader {
    NSString *_path;
    off_t _offset;                  /* the start of the first line not read yet */
    usage_t _total;
    usage_t _last;                  /* the last message's, already in the total */
    NSString *_message_id;          /* that message                             */
    NSString *_phase;               /* what it is doing between tool calls      */
    NSMutableArray<NSString *> *_call_ids;   /* tool calls without a result, oldest first ... */
    NSMutableDictionary<NSString *, NSDictionary *> *_calls;   /* ... and each one's block    */
}

/*
 * init_with_path: — see transcript_reader.h.
 */
- (instancetype)
init_with_path:(NSString *)path
{
    self = [super init];
    if (self != nil) {
        _path = [path copy];
        [self reset];
    }
    return self;
}

/*
 * reset — forget everything read.
 */
- (void)
reset
{
    _offset = 0;
    _total = (usage_t){ 0 };
    _last = (usage_t){ 0 };
    _message_id = nil;
    _model = nil;
    _phase = @"Thinking";
    _call_ids = [NSMutableArray array];
    _calls = [NSMutableDictionary dictionary];
}

/*
 * input_tokens and the rest — see transcript_reader.h.
 */
- (int64_t)
input_tokens
{
    return _total.input;
}

- (int64_t)
output_tokens
{
    return _total.output;
}

- (int64_t)
cache_write_tokens
{
    return _total.cache_write;
}

- (int64_t)
cache_read_tokens
{
    return _total.cache_read;
}

- (int64_t)
context_tokens
{
    return _last.input + _last.output + _last.cache_write + _last.cache_read;
}

/*
 * activity — see transcript_reader.h.  Calls made together are started in
 * order, so the oldest without a result is the one running.
 */
- (NSString *)
activity
{
    NSDictionary *call = _calls[_call_ids.firstObject ?: @""];
    NSString *text;

    if (call == nil) {
        return _phase;
    }
    text = transcript_tool_text(claude_string(call, @"name"), claude_dictionary(call, @"input"));
    return _call_ids.count == 1 ? text
        : [text stringByAppendingFormat:@" (and %lu more)", (unsigned long)_call_ids.count - 1];
}

/*
 * asks_user — see transcript_reader.h.
 */
- (BOOL)
asks_user
{
    for (NSDictionary *call in _calls.allValues) {
        for (size_t i = 0; i < sizeof(asking_tools) / sizeof(asking_tools[0]); i++) {
            if ([call[@"name"] isEqual:asking_tools[i]]) {
                return YES;
            }
        }
    }
    return NO;
}

/*
 * update — see transcript_reader.h.
 */
- (void)
update
{
    int file = open(_path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    struct stat info;
    NSMutableData *held = [NSMutableData data];   /* from _offset on */

    if (file < 0) {
        return;
    }
    if (fstat(file, &info) != 0) {
        close(file);
        return;
    }
    if (info.st_size < _offset) {
        [self reset];
    }
    for (;;) {
        NSUInteger have = held.length;
        ssize_t got;

        held.length = have + read_block;
        got = pread(file, (char *)held.mutableBytes + have, read_block, _offset + (off_t)have);
        held.length = have + (got > 0 ? (NSUInteger)got : 0);
        if (got <= 0) {
            break;
        }
        @autoreleasepool {
            size_t used = [self read_lines:held];

            _offset += (off_t)used;
            [held replaceBytesInRange:NSMakeRange(0, used) withBytes:NULL length:0];
        }
    }
    close(file);
}

/*
 * read_lines: — take in the whole lines at the start of some text.
 *
 * Inputs:
 *   text — the text, starting at the start of a line
 *
 * Output: how many bytes they were; what follows is a line still being
 *         written.
 */
- (size_t)
read_lines:(NSData *)text
{
    const char *start = text.bytes, *line = start, *end = start + text.length, *stop;

    while (line < end && (stop = memchr(line, '\n', (size_t)(end - line))) != NULL) {
        size_t length = (size_t)(stop - line);

        /* Most lines are records of other kinds; parsing them would be most
         * of the work. */
        if (memmem(line, length, "\"type\":\"assistant\"", 18) != NULL ||
            memmem(line, length, "\"type\":\"user\"", 13) != NULL) {
            [self read_record:claude_json_object([NSData dataWithBytesNoCopy:(void *)line length:length
                                                                freeWhenDone:NO])];
        }
        line = stop + 1;
    }
    return (size_t)(line - start);
}

/*
 * read_record: — take in one line.
 *
 * Inputs:
 *   record — the line's object, or nil
 */
- (void)
read_record:(NSDictionary *)record
{
    NSString *type = claude_string(record, @"type");
    NSDictionary *message = claude_dictionary(record, @"message");

    if (message == nil || [record[@"isSidechain"] isEqual:@YES]) {
        return;
    }
    if ([type isEqualToString:@"assistant"]) {
        [self read_answer:message];
    } else if ([type isEqualToString:@"user"]) {
        [self read_input:message];
    }
}

/*
 * read_answer: — take in a message of the model's.  A message is written as
 * several lines, one per block, each with the counts so far, so a line of
 * the same message replaces the counts of the one before.
 *
 * Inputs:
 *   message — the message
 */
- (void)
read_answer:(NSDictionary *)message
{
    NSString *ident = claude_string(message, @"id");
    NSDictionary *usage = claude_dictionary(message, @"usage");
    usage_t counts = {
        claude_number(usage, @"input_tokens"), claude_number(usage, @"output_tokens"),
        claude_number(usage, @"cache_creation_input_tokens"), claude_number(usage, @"cache_read_input_tokens"),
    };

    /* An error is noted as an answer with no tokens; it says nothing about
     * the context or the model. */
    if (counts.input + counts.output + counts.cache_write + counts.cache_read > 0) {
        usage_t before = ident != nil && [ident isEqualToString:_message_id] ? _last : (usage_t){ 0 };

        _total.input       += counts.input - before.input;
        _total.output      += counts.output - before.output;
        _total.cache_write += counts.cache_write - before.cache_write;
        _total.cache_read  += counts.cache_read - before.cache_read;
        _last = counts;
        _message_id = ident;
        _model = [claude_string(message, @"model") copy];
    }
    for (NSDictionary *block in claude_array(message, @"content")) {
        NSString *kind = [block isKindOfClass:NSDictionary.class] ? claude_string(block, @"type") : nil;
        NSString *call = [kind isEqualToString:@"tool_use"] ? claude_string(block, @"id") : nil;

        if (call != nil && _calls[call] == nil) {
            _calls[call] = block;
            [_call_ids addObject:call];
        }
        _phase = [kind isEqualToString:@"text"] ? @"Writing its reply" : @"Thinking";
    }
}

/*
 * read_input: — take in what the model was given: tool results, which end
 * their calls, or a prompt, which ends every call still open (they were
 * interrupted).
 *
 * Inputs:
 *   message — the message
 */
- (void)
read_input:(NSDictionary *)message
{
    BOOL results = NO;

    for (NSDictionary *block in claude_array(message, @"content")) {
        NSString *call = [block isKindOfClass:NSDictionary.class] ? claude_string(block, @"tool_use_id") : nil;

        if (call != nil) {
            results = YES;
            [_calls removeObjectForKey:call];
            [_call_ids removeObject:call];
        }
    }
    if (!results && claude_string(message, @"content") != nil) {
        [_calls removeAllObjects];
        [_call_ids removeAllObjects];
    }
    _phase = @"Thinking";
}

@end

/*
 * transcript_tool_text — see transcript_reader.h.
 */
NSString *
transcript_tool_text(NSString *name, NSDictionary *input)
{
    for (size_t i = 0; i < sizeof(tool_words) / sizeof(tool_words[0]); i++) {
        NSString *detail = nil;

        if (![name isEqualToString:tool_words[i].tool]) {
            continue;
        }
        for (int k = 0; k < 2 && detail.length == 0 && tool_words[i].keys[k] != nil; k++) {
            detail = claude_one_line(claude_string(input, tool_words[i].keys[k]));
        }
        if (tool_words[i].is_path) {
            detail = detail.lastPathComponent;
        }
        if (detail.length > detail_max) {
            detail = [[detail substringToIndex:detail_max] stringByAppendingString:@"…"];
        }
        return detail.length > 0 ? [NSString stringWithFormat:@"%@ %@", tool_words[i].verb, detail]
                                 : [tool_words[i].verb stringByTrimmingCharactersInSet:
                                       [NSCharacterSet characterSetWithCharactersInString:@":"]];
    }
    if ([name hasPrefix:@"mcp__"]) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"__"];

        if (parts.count >= 3) {
            NSArray<NSString *> *tool = [parts subarrayWithRange:NSMakeRange(2, parts.count - 2)];

            return [NSString stringWithFormat:@"Using %@: %@", parts[1], [tool componentsJoinedByString:@"__"]];
        }
    }
    return name.length > 0 ? [@"Using " stringByAppendingString:name] : @"Using a tool";
}
