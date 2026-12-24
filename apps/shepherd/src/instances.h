/*
 * instances.h — the Claude Code instances running on this Mac.
 *
 * Every running instance keeps a file in ~/.claude/sessions, <pid>.json: its
 * session, its folder, its name and whether it is busy.  What it is busy
 * with, and its tokens, come from the session's transcript.
 */
#import <Cocoa/Cocoa.h>

/* What an instance is up to, in the order the dashboard lists them. */
typedef NS_ENUM(NSInteger, instance_state) {
    instance_state_waiting,     /* for the user: a question, a permission */
    instance_state_busy,
    instance_state_idle,
};

@interface instance_record : NSObject
@property (nonatomic) pid_t pid;
@property (nonatomic, copy) NSString *session_id;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *folder;
@property (nonatomic, copy) NSString *tty;             /* "/dev/ttys001"; "" for none         */
@property (nonatomic, copy) NSString *transcript;      /* nil before the session has one      */
@property (nonatomic, copy) NSString *model;           /* nil before the first answer         */
@property (nonatomic, copy) NSString *activity;        /* what it is doing, or since when idle */
@property (nonatomic) instance_state state;
@property (nonatomic) int64_t started;                 /* seconds since the epoch             */
@property (nonatomic) int64_t context_tokens;          /* transcript_reader's                 */
@property (nonatomic) int64_t input_tokens;
@property (nonatomic) int64_t output_tokens;
@property (nonatomic) int64_t cache_write_tokens;
@property (nonatomic) int64_t cache_read_tokens;

/* Tokens sent, written to the cache and generated: all but the re-reading
 * of the cache, which counts the same tokens again on every request. */
@property (nonatomic, readonly) int64_t used_tokens;

/* The pid as a string: tells the rows of a list apart. */
@property (nonatomic, readonly) NSString *row_id;
@end

/*
 * instance_monitor — reads the instances again and again, keeping its place
 * in each transcript.  One thread at a time.
 */
@interface instance_monitor : NSObject

/*
 * read — the instances running now.
 *
 * Output: a record for each, unordered.
 */
- (NSArray<instance_record *> *)read;

@end

/*
 * instance_state_text — a state in a word.
 *
 * Inputs:
 *   state — the state
 *
 * Output: "Needs you", "Busy" or "Idle".
 */
NSString *instance_state_text(instance_state state);

/*
 * instance_quit — ask an instance to quit, as closing its terminal does: it
 * saves its session, which can be resumed.
 *
 * Inputs:
 *   record — the instance
 *
 * Output: YES if it was asked; NO if it is no longer running or may not be.
 */
BOOL instance_quit(instance_record *record);
