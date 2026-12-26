/*
 * day_tokens.h — how many tokens Claude Code has used today, in every
 * session on this Mac, running or not, their subagents included.
 *
 * Used is what the dashboard means by it: input, output and what was written
 * to the cache, not what was read from it.  Use from one thread at a time.
 */
#import <Foundation/Foundation.h>

@interface day_tokens : NSObject

/*
 * count_on: — read what the transcripts say was used on a day so far.  Only
 * what was added to them since the last call is read, until the day changes.
 *
 * Inputs:
 *   now — a moment of the day, which starts at midnight here
 *
 * Output: the tokens.
 */
- (int64_t)count_on:(NSDate *)now;

@end

/*
 * token_text — a number of tokens, short.
 *
 * Inputs:
 *   tokens — the number
 *
 * Output: e.g. "950", "1k", "1.5k", "1.2M".
 */
NSString *token_text(int64_t tokens);
