/*
 * transcript_lines.h — follows a transcript as Claude Code writes it.
 *
 * A transcript is a file of JSON objects, one per line, only ever added to.
 * Each read gives the lines added since the last, so following one costs
 * little however long it has grown.  Use from one thread at a time.
 */
#import <Foundation/Foundation.h>

/*
 * transcript_timed_types — the types of the records that show a session at
 * work: prompts, tools' results and Claude's answers, all with a time.
 *
 * Output: the types.
 */
NSArray<NSString *> *transcript_timed_types(void);

@interface transcript_lines : NSObject

/*
 * init_with_path:types: — a follower at the start of a transcript.
 *
 * Inputs:
 *   path  — the transcript
 *   types — the types of the records wanted, e.g. @"assistant"; most lines
 *           are of others, and parsing them would be most of the work
 *
 * Output: the follower.
 */
- (instancetype)init_with_path:(NSString *)path types:(NSArray<NSString *> *)types;

/*
 * read:restarted: — read what has been added.  A file that cannot be read
 * has nothing added.
 *
 * Inputs:
 *   each      — given each whole line's object, in order
 *   restarted — called first if the file has become shorter, and so is read
 *               again from its start; may be nil
 */
- (void)read:(void (^)(NSDictionary *record))each restarted:(void (^)(void))restarted;

@end
