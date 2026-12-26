/*
 * graph_view.h — a small graph of up to a few values over the last half
 * hour: a title with each value now, one scale, and a line for each.  With
 * the mouse over it, the values are those of that moment.
 */
#import <Cocoa/Cocoa.h>

#include "shared_look.h"

@interface graph_view : NSView

/*
 * init_with_title:names:colours:format: — an empty graph.
 *
 * Inputs:
 *   title   — what is measured
 *   names   — the lines' names
 *   colours — their colours, one each (static storage)
 *   format  — a value as text
 *
 * Output: the graph.
 */
- (instancetype)init_with_title:(NSString *)title names:(NSArray<NSString *> *)names
                        colours:(const shared_color_t *)colours format:(NSString *(^)(double value))format;

/*
 * add: — the next sample.
 *
 * Inputs:
 *   values — a value for each line
 */
- (void)add:(NSArray<NSNumber *> *)values;

@end
