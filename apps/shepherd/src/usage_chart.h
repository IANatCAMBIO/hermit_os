/*
 * usage_chart.h — a graph of the tokens used on each of the last days: a bar
 * a day, its number over it.  Where the days are too narrow for that, only the
 * highest bar has its number and one day a week its name.  Hover for the exact
 * number.
 */
#import <Cocoa/Cocoa.h>

#import "day_tokens.h"

@interface usage_chart : NSView

/* The days, the oldest first, the last of them today (usage_last_days). */
@property (nonatomic, copy) NSArray<usage_day *> *days;

/*
 * init — the graph, empty, as high as it will be.
 *
 * Output: the view.
 */
- (instancetype)init;

@end
