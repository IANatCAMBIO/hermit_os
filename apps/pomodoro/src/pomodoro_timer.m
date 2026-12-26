/*
 * pomodoro_timer.m — see pomodoro_timer.h.
 */
#import "pomodoro_timer.h"

#import "app_prefs.h"
#import "identity.h"

#include <time.h>

static const uint64_t ns_per_second = 1000000000;

/*
 * clock_now — a clock that setting the time does not touch and that goes on
 * while the Mac sleeps.
 *
 * Output:
 *   nanoseconds since some moment.
 */
static uint64_t
clock_now(void)
{
    return clock_gettime_nsec_np(CLOCK_MONOTONIC);
}

@implementation pomodoro_timer {
    focus_keeper *_keeper;
    BOOL (^_permitted)(void);
    NSTimer *_clock;                /* nil unless running                     */
    uint64_t _counted;              /* clock_now up to which time has counted */
}

/* init_with_keeper:permitted: — see pomodoro_timer.h. */
- (instancetype)
init_with_keeper:(focus_keeper *)keeper permitted:(BOOL (^)(void))permitted
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    pomodoro_state_init(&_state);
    _keeper = keeper;
    _permitted = [permitted copy];

    __weak pomodoro_timer *weak_self = self;

    keeper.on_problem = ^(NSString *problem) {
        [weak_self give_up:@"Do Not Disturb could not be switched"
                    detail:[problem stringByAppendingString:
                               @"\n\nThe option has been turned off. If Do Not Disturb is still on, turn it off in "
                               @"Control Center."]];
    };
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(prefs_changed:) name:app_prefs_changed
                                             object:nil];
    return self;
}

/*
 * dealloc — stop the clock.
 */
- (void)
dealloc
{
    [_clock invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/* working — see pomodoro_timer.h. */
- (BOOL)
working
{
    return _state.running && _state.phase == POMODORO_PHASE_WORK;
}

/* seconds_left — see pomodoro_timer.h. */
- (double)
seconds_left
{
    double since = _clock == nil ? 0 : (double)(clock_now() - _counted) / (double)ns_per_second;

    return _state.remaining_seconds - fmin(since, 1);
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/* toggle — see pomodoro_timer.h. */
- (void)
toggle
{
    pomodoro_state_toggle(&_state);
    [self changed];
}

/* reset — see pomodoro_timer.h. */
- (void)
reset
{
    pomodoro_state_reset(&_state);
    [self changed];
}

/* advance: — see pomodoro_timer.h. */
- (void)
advance:(int)seconds
{
    enum pomodoro_event event = pomodoro_state_elapse(&_state, seconds);

    if (event != POMODORO_EVENT_NONE && _on_phase_end != nil) {
        _on_phase_end(event);
    }
    [self changed];
}

/* stop_for_quit — see pomodoro_timer.h. */
- (void)
stop_for_quit
{
    _state.running = false;
    [self run_clock];
    [_keeper release_and_wait];
}

/* ── Following the state ────────────────────────────────────────────────── */

/*
 * changed — bring the clock and Do Not Disturb in line with the state and
 * the options, and tell the owner.  Every change comes through here.
 */
- (void)
changed
{
    [self run_clock];
    [_keeper set_wanted:self.working && app_prefs_do_not_disturb()];
    if (_on_change != nil) {
        _on_change();
    }
}

/*
 * run_clock — have the clock tick only while something is counting.
 */
- (void)
run_clock
{
    __weak pomodoro_timer *weak_self = self;

    if (_state.running && _clock == nil) {
        _counted = clock_now();
        _clock = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
            [weak_self tick];
        }];
        _clock.tolerance = 0.05;
        /* Common modes: an open menu must not hold it up. */
        [NSRunLoop.mainRunLoop addTimer:_clock forMode:NSRunLoopCommonModes];
    } else if (!_state.running && _clock != nil) {
        [_clock invalidate];
        _clock = nil;
    }
}

/*
 * tick — count the whole seconds that have really passed, which after a late
 * tick or a sleep is more than one; the fraction is left for the next.
 */
- (void)
tick
{
    uint64_t seconds = (clock_now() - _counted) / ns_per_second;

    if (seconds > 0) {
        _counted += seconds * ns_per_second;
        [self advance:(int)MIN(seconds, (uint64_t)INT_MAX)];
    }
}

/*
 * prefs_changed: — an option was set.  Do Not Disturb needs a permission:
 * without it the option does not stay on.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
prefs_changed:(NSNotification *)note
{
    if (app_prefs_do_not_disturb() && !_permitted()) {
        [self give_up:@"Accessibility permission needed"
               detail:@POMODORO_APP_NAME " switches Do Not Disturb in Control Center for you, which needs the "
                       "Accessibility permission.\n\nTurn on " POMODORO_APP_NAME " in System Settings ▸ Privacy & "
                       "Security ▸ Accessibility, then choose the option again."];
        return;
    }
    [self changed];
}

/*
 * give_up: — turn the Do Not Disturb option off and say why.
 *
 * Inputs:
 *   title  — the headline
 *   detail — the rest
 */
- (void)
give_up:(NSString *)title detail:(NSString *)detail
{
    app_prefs_set_do_not_disturb(NO);
    if (_on_problem != nil) {
        _on_problem(title, detail);
    }
}

@end
