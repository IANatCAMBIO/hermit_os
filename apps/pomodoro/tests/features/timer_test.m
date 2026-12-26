/*
 * timer_test.m — the timer with its options, on a stand-in for Do Not
 * Disturb: the Mac's own is not touched.
 */
#import "app_prefs.h"
#import "check.h"
#import "pomodoro_timer.h"

/* The stand-in, and what the timer said. */
static _Atomic BOOL focus_on;       /* the Mac's Do Not Disturb           */
static _Atomic int presses;         /* how often the switch was pressed   */
static BOOL broken, permitted;
static NSString *said;

/*
 * flip — the stand-in for focus_switch.
 *
 * Inputs, output: as focus_switch's.
 */
static NSString *
flip(BOOL on, BOOL *changed)
{
    if (broken) {
        return @"It is stuck.";
    }
    *changed = focus_on != on;
    if (*changed) {
        focus_on = on;
        presses++;
    }
    return nil;
}

/*
 * new_timer — a timer on the stand-in, with everything as at first.
 *
 * Inputs:
 *   already — whether the user has Do Not Disturb on
 *
 * Output:
 *   the timer.
 */
static pomodoro_timer *
new_timer(BOOL already)
{
    app_prefs_set_do_not_disturb(NO);
    broken = NO;
    permitted = YES;
    said = nil;
    focus_on = already;
    presses = 0;

    focus_keeper *keeper = [[focus_keeper alloc] init_with_switch:^(BOOL on, BOOL *changed) {
        return flip(on, changed);
    }];
    pomodoro_timer *timer = [[pomodoro_timer alloc] init_with_keeper:keeper permitted:^{
        return permitted;
    }];

    timer.on_problem = ^(NSString *title, NSString *detail) {
        said = title;
    };
    return timer;
}

/*
 * check_clock — the real clock drives it.
 */
static void
check_clock(void)
{
    pomodoro_timer *timer = new_timer(NO);

    [timer toggle];
    check_spin(1.3);
    check(timer.state.remaining_seconds == POMODORO_WORK_SECONDS - 1, @"a second takes a second");
    check(timer.seconds_left < POMODORO_WORK_SECONDS - 1 && timer.seconds_left > POMODORO_WORK_SECONDS - 2,
          @"the dial is between two seconds");
    [timer toggle];
    check_spin(1.2);
    check(timer.state.remaining_seconds == POMODORO_WORK_SECONDS - 1, @"paused, it stands still");
}

/*
 * check_focus — Do Not Disturb follows the pomodoro.
 */
static void
check_focus(void)
{
    pomodoro_timer *timer = new_timer(NO);
    __block int ended = 0;

    timer.on_phase_end = ^(enum pomodoro_event event) {
        ended++;
    };
    [timer toggle];
    check_spin(0.1);
    check(!focus_on, @"with the option off, nothing is switched");
    app_prefs_set_do_not_disturb(YES);
    check_spin(0.1);
    check(focus_on, @"the option takes effect in a running pomodoro");
    [timer toggle];
    check_spin(0.1);
    check(!focus_on, @"pausing switches it off");
    [timer toggle];
    check_spin(0.1);
    [timer advance:POMODORO_WORK_SECONDS];
    check_spin(0.1);
    check(ended == 1 && !timer.working && timer.state.running && !focus_on, @"the break switches it off");
    [timer advance:POMODORO_BREAK_SECONDS];
    [timer toggle];
    [timer stop_for_quit];
    check(!focus_on, @"quitting waits until it is off");
}

/*
 * check_own — the user's own Do Not Disturb is left on.
 */
static void
check_own(void)
{
    pomodoro_timer *timer = new_timer(YES);

    app_prefs_set_do_not_disturb(YES);
    [timer toggle];
    check_spin(0.1);
    [timer toggle];
    check_spin(0.1);
    check(focus_on && presses == 0, @"pausing leaves the user's own on");
    [timer toggle];
    check_spin(0.1);
    [timer stop_for_quit];
    check(focus_on && presses == 0, @"so does quitting in the middle of a pomodoro");
}

/*
 * check_refusals — without the permission, or when the switch fails, the
 * option goes off and the user is told.
 */
static void
check_refusals(void)
{
    pomodoro_timer *timer = new_timer(NO);

    permitted = NO;
    app_prefs_set_do_not_disturb(YES);
    check(!app_prefs_do_not_disturb(), @"without the permission the option does not stay on");
    check_str(said, @"Accessibility permission needed", @"and the user is told why");

    timer = new_timer(NO);
    broken = YES;
    app_prefs_set_do_not_disturb(YES);
    [timer toggle];
    check_spin(0.1);
    check(!app_prefs_do_not_disturb() && timer.working, @"a failure turns the option off; the pomodoro goes on");
    check_str(said, @"Do Not Disturb could not be switched", @"and the user is told that");
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(void)
{
    @autoreleasepool {
        check_sandbox();
        check_clock();
        check_focus();
        check_own();
        check_refusals();
    }
    return check_result();
}
