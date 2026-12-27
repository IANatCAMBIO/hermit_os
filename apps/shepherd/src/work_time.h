/*
 * work_time.h — how long something was worked on, from the moments at which
 * anything was written about it: from the first to the last of them, and the
 * active part of that, without the breaks.
 *
 * Moments may come in any order and more than once: a transcript's are not
 * quite in order, and a copied session repeats them.
 */
#import <Foundation/Foundation.h>

@interface work_time : NSObject

/* Seconds since the epoch; 0 before anything is added. */
@property (nonatomic, readonly) int64_t first;
@property (nonatomic, readonly) int64_t last;

/* Seconds, without each stretch of over five minutes with nothing written. */
@property (nonatomic, readonly) int64_t active;

/*
 * add: — take a moment in.
 *
 * Inputs:
 *   time — the moment, in seconds since the epoch
 */
- (void)add:(int64_t)time;

@end

/*
 * time_text — a length of time, in its two largest units.
 *
 * Inputs:
 *   seconds — the length
 *
 * Output: e.g. "< 1 min", "45 min", "3 h 5 min", "2 d 4 h".
 */
NSString *time_text(int64_t seconds);
