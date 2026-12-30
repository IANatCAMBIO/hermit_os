/*
 * usage_monitor.h — counts the tokens used each day as Claude Code writes its
 * transcripts, away from the main thread, as long as Shepherd runs.
 */
#import "day_tokens.h"

@interface usage_monitor : NSObject

/*
 * init_with_read: — start counting.
 *
 * Inputs:
 *   read — given the days each time they have been counted, on the main thread
 *
 * Output: the monitor, which counts until it is released, on the main thread.
 */
- (instancetype)init_with_read:(void (^)(NSArray<usage_day *> *days))read;

@end
