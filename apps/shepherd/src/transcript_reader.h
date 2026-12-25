/*
 * transcript_reader.h — follows one session's transcript as Claude Code
 * writes it: what the session is doing and how many tokens it has used.
 * Use from one thread at a time.
 */
#import <Foundation/Foundation.h>

/* One message's token counts. */
typedef struct {
    int64_t input;
    int64_t output;
    int64_t cache_write;
    int64_t cache_read;
} transcript_usage;

@interface transcript_reader : NSObject

/* What the last request sent and got back: how full the context window is. */
@property (nonatomic, readonly) int64_t context_tokens;

/* The whole session's, by kind.  Subagents keep transcripts of their own and
 * are not in these. */
@property (nonatomic, readonly) int64_t input_tokens;
@property (nonatomic, readonly) int64_t output_tokens;
@property (nonatomic, readonly) int64_t cache_write_tokens;
@property (nonatomic, readonly) int64_t cache_read_tokens;

/* The model that answered last, e.g. "claude-opus-5-6"; nil before any. */
@property (nonatomic, readonly, copy) NSString *model;

/* What a busy session is doing: "Reading main.m", "Thinking". */
@property (nonatomic, readonly) NSString *activity;

/* YES while a question or a plan waits for the user's answer. */
@property (nonatomic, readonly) BOOL asks_user;

/*
 * init_with_path: — a reader at the start of a transcript.
 *
 * Inputs:
 *   path — the transcript
 *
 * Output: the reader.
 */
- (instancetype)init_with_path:(NSString *)path;

/*
 * update — read what has been added.  A file that cannot be read leaves
 * everything as it was; one that has become shorter is read again from the
 * start.
 */
- (void)update;

@end

/*
 * transcript_usage_of — the tokens a message of the model's took.
 *
 * Inputs:
 *   message — the record's message; may be nil
 *
 * Output: the counts; zeros if it has none.
 */
transcript_usage transcript_usage_of(NSDictionary *message);

/*
 * transcript_tool_text — what a tool call does, in a few words.
 *
 * Inputs:
 *   name  — the tool, e.g. @"Bash", @"mcp__jira__search"
 *   input — its input; may be nil
 *
 * Output: the words, on one line.
 */
NSString *transcript_tool_text(NSString *name, NSDictionary *input);
