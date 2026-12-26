/*
 * pomodoro_timer.h — the running timer: pomodoro_state's rules on a real
 * clock, with Do Not Disturb kept on during a pomodoro if that is chosen.
 * Main thread only.
 */
#import <Foundation/Foundation.h>

#import "focus_keeper.h"

#include "pomodoro_state.h"

@interface pomodoro_timer : NSObject

@property (nonatomic, readonly) struct pomodoro_state state;

/* YES while a pomodoro (not a break) is counting down. */
@property (nonatomic, readonly) BOOL working;

/* Seconds left in the phase, with the fraction, for drawing. */
@property (nonatomic, readonly) double seconds_left;

/* The state changed: each second while running, and on any command. */
@property (nonatomic, copy) void (^on_change)(void);

/* A phase ran out; on_change follows. */
@property (nonatomic, copy) void (^on_phase_end)(enum pomodoro_event event);

/* Do Not Disturb cannot be switched, and the option has been turned off:
 * a headline and the detail. */
@property (nonatomic, copy) void (^on_problem)(NSString *title, NSString *detail);

/*
 * init_with_keeper:permitted: — a fresh pomodoro, paused.
 *
 * Inputs:
 *   keeper    — keeps Do Not Disturb on; its on_problem is set here
 *   permitted — whether the app may switch it, asking the user if macOS has
 *               not yet (focus_permitted)
 *
 * Output:
 *   the timer.
 */
- (instancetype)init_with_keeper:(focus_keeper *)keeper permitted:(BOOL (^)(void))permitted;

/*
 * toggle — start, or pause.
 */
- (void)toggle;

/*
 * reset — put the phase back to its full length, paused.
 */
- (void)reset;

/*
 * advance: — let whole seconds pass, as the clock does.
 *
 * Inputs:
 *   seconds — how many
 */
- (void)advance:(int)seconds;

/*
 * stop_for_quit — stop, and wait until Do Not Disturb is as it was found.
 */
- (void)stop_for_quit;

@end
