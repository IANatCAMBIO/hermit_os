/*
 * day_tokens.h — how many tokens Claude Code has used each day, and how long it
 * was worked with, in every session on this Mac, running or not, their
 * subagents included.
 *
 * Used is what the dashboard means by it: input, output and what was written
 * to the cache, not what was read from it.
 *
 * The time is that of all sessions together (work_time): two at work at once
 * count once.
 *
 * Claude Code deletes old transcripts, so the days are kept in a file of
 * Shepherd's own, a JSON object by day: {"2026-12-27": {"tokens": 24609,
 * "active": 5400, "first": 1798380000, "last": 1798390800}}.  Before the times
 * were kept, a day was its tokens alone: {"2026-12-27": 24609}.
 */
#import <Foundation/Foundation.h>

/* A day and what was done on it.  Does not change once made. */
@interface usage_day : NSObject
@property (nonatomic, readonly, copy) NSString *row_id;     /* "2026-12-27", here         */
@property (nonatomic, readonly) NSDate *date;               /* its midnight               */
@property (nonatomic, readonly) int64_t tokens;
@property (nonatomic, readonly) int64_t active;             /* work_time's; these are 0   */
@property (nonatomic, readonly) int64_t first;              /* ... if not known           */
@property (nonatomic, readonly) int64_t last;
@property (nonatomic, readonly) int64_t span;               /* seconds from first to last */
@end

/* Use from one thread at a time. */
@interface day_tokens : NSObject

/*
 * init_with_path: — the days, not yet read.
 *
 * Inputs:
 *   path — the file they are kept in; made, with its folder, when needed
 *
 * Output: the object.
 */
- (instancetype)init_with_path:(NSString *)path;

/*
 * read_on: — bring the days up to date with the transcripts, and keep them.
 * The first call reads what was written since the last day in the file, or
 * every transcript there is if there is no file, or one without the times;
 * later ones only what was added since.  A day's tokens and time never go down,
 * even if a transcript is deleted.
 *
 * Inputs:
 *   now — a moment of today, which starts at midnight here
 *
 * Output: the days on which any were used, in no order.
 */
- (NSArray<usage_day *> *)read_on:(NSDate *)now;

/*
 * read_on:changed: — the same, looking only at the files said to have
 * changed.  Every transcript is still looked at on the first call and on the
 * first of a day.
 *
 * Inputs:
 *   now   — a moment of today
 *   paths — files under Claude Code's projects that may have changed, those
 *           that are not transcripts too; nil for every transcript
 *
 * Output: the days on which any were used, in no order.
 */
- (NSArray<usage_day *> *)read_on:(NSDate *)now changed:(NSArray<NSString *> *)paths;

@end

/*
 * usage_last_days — the last few days, those without use among them.
 *
 * Inputs:
 *   days  — read_on:'s
 *   now   — a moment of the last of them
 *   count — how many
 *
 * Output: that many days, the oldest first.
 */
NSArray<usage_day *> *usage_last_days(NSArray<usage_day *> *days, NSDate *now, NSInteger count);

/*
 * token_text — a number of tokens, short.
 *
 * Inputs:
 *   tokens — the number
 *
 * Output: e.g. "950", "1k", "1.5k", "1.2M".
 */
NSString *token_text(int64_t tokens);

/*
 * token_exact_text — a number of tokens in full, as this Mac writes numbers.
 *
 * Inputs:
 *   tokens — the number
 *
 * Output: e.g. "24,609".
 */
NSString *token_exact_text(int64_t tokens);
