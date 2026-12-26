/*
 * focus_keeper.h — keeps Do Not Disturb on for as long as it is wanted, and
 * remembers whose it is: only one that this app switched on is switched off
 * again.  One the user already had on stays on, whatever happens here.
 */
#import <Foundation/Foundation.h>

/* focus_switch (focus.h), or a stand-in for the tests. */
typedef NSString * (^focus_switch_block)(BOOL on, BOOL *changed);

@interface focus_keeper : NSObject

/* Called on the main thread when a switch failed, with what went wrong. */
@property (nonatomic, copy) void (^on_problem)(NSString *problem);

/*
 * init_with_switch: — a keeper that wants nothing yet.
 *
 * Inputs:
 *   flip — switches Do Not Disturb; called on a background queue, one call
 *          at a time
 *
 * Output:
 *   the keeper.
 */
- (instancetype)init_with_switch:(focus_switch_block)flip;

/*
 * set_wanted: — whether Do Not Disturb is wanted from now on.  Returns at
 * once.  If the answer changes again before it could be acted on, only the
 * last one counts.
 *
 * Inputs:
 *   wanted — YES to have it on
 */
- (void)set_wanted:(BOOL)wanted;

/*
 * release_and_wait — want it no longer, and wait until that is done: for
 * quitting, when nothing runs afterwards.
 */
- (void)release_and_wait;

@end
