/*
 * transcript_reader.h — follows one session's transcript as Claude Code
 * writes it: what the session is doing and how many tokens it has used.
 *
 * A transcript is a file of JSON objects, one per line, only ever added to.
 * Each update reads what was added since the last, so following a session
 * costs little however long it has grown.  Use from one thread at a time.
 */
#import <Foundation/Foundation.h>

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
 * transcript_tool_text — what a tool call does, in a few words.
 *
 * Inputs:
 *   name  — the tool, e.g. @"Bash", @"mcp__jira__search"
 *   input — its input; may be nil
 *
 * Output: the words, on one line.
 */
NSString *transcript_tool_text(NSString *name, NSDictionary *input);
