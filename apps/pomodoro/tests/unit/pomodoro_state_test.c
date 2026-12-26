/*
 * pomodoro_state_test.c — the timer's rules.
 */
#include "check.h"
#include "pomodoro_state.h"

/*
 * check_time — the time left, as shown.
 *
 * Inputs:
 *   state — the state
 *   want  — the text it should give
 */
static void
check_time(const struct pomodoro_state *state, const char *want)
{
    char text[8];

    pomodoro_state_format(state, text, sizeof text);
    check_str(text, want, want);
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
    struct pomodoro_state s;

    pomodoro_state_init(&s);
    check(s.phase == POMODORO_PHASE_WORK && !s.running, "it opens on a paused pomodoro");
    check_time(&s, "25:00");
    check(pomodoro_state_elapse(&s, 10) == POMODORO_EVENT_NONE && s.remaining_seconds == 25 * 60,
          "no time passes while paused");

    pomodoro_state_toggle(&s);
    check(s.running, "toggling starts it");
    check(pomodoro_state_elapse(&s, 61) == POMODORO_EVENT_NONE, "nothing happens in the middle");
    check_time(&s, "23:59");
    check(pomodoro_state_elapse(&s, 0) == POMODORO_EVENT_NONE && pomodoro_state_elapse(&s, -5) == POMODORO_EVENT_NONE &&
          s.remaining_seconds == 25 * 60 - 61, "no time, or less, changes nothing");

    pomodoro_state_toggle(&s);
    pomodoro_state_elapse(&s, 5);
    check(!s.running && s.remaining_seconds == 25 * 60 - 61, "toggling again pauses it where it is");

    pomodoro_state_toggle(&s);
    check(pomodoro_state_elapse(&s, 8 * 60 * 60) == POMODORO_EVENT_WORK_ENDED, "a long sleep ends the pomodoro only");
    check(s.phase == POMODORO_PHASE_BREAK && s.running && s.completed_pomodoros == 1,
          "it is counted, and the break starts by itself");
    check_time(&s, "05:00");

    check(pomodoro_state_elapse(&s, 5 * 60) == POMODORO_EVENT_BREAK_ENDED, "the break ends on the second");
    check(s.phase == POMODORO_PHASE_WORK && !s.running && s.completed_pomodoros == 1,
          "the next pomodoro waits, and a break is not counted");

    pomodoro_state_toggle(&s);
    pomodoro_state_elapse(&s, 100);
    pomodoro_state_reset(&s);
    check(!s.running && s.completed_pomodoros == 1, "a reset pauses, and keeps the count");
    check_time(&s, "25:00");

    check_str(pomodoro_phase_name(POMODORO_PHASE_WORK), "Pomodoro", "a pomodoro's name");
    check_str(pomodoro_phase_name(POMODORO_PHASE_BREAK), "Short Break", "a break's name");
    return check_result();
}
