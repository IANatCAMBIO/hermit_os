/*
 * pomodoro_state.c — see pomodoro_state.h.
 */
#include "pomodoro_state.h"

#include <stdio.h>

/*
 * enter_phase — switch to a phase at its full length.
 *
 * Inputs:
 *   state   — the state to change
 *   phase   — the phase
 *   running — whether it starts counting at once
 */
static void
enter_phase(struct pomodoro_state *state, enum pomodoro_phase phase, bool running)
{
    state->phase = phase;
    state->remaining_seconds = phase == POMODORO_PHASE_WORK ? POMODORO_WORK_SECONDS : POMODORO_BREAK_SECONDS;
    state->running = running;
}

/* pomodoro_state_init — see pomodoro_state.h. */
void
pomodoro_state_init(struct pomodoro_state *state)
{
    state->completed_pomodoros = 0;
    enter_phase(state, POMODORO_PHASE_WORK, false);
}

/* pomodoro_phase_name — see pomodoro_state.h. */
const char *
pomodoro_phase_name(enum pomodoro_phase phase)
{
    return phase == POMODORO_PHASE_WORK ? "Pomodoro" : "Short Break";
}

/* pomodoro_state_toggle — see pomodoro_state.h. */
void
pomodoro_state_toggle(struct pomodoro_state *state)
{
    state->running = !state->running;
}

/* pomodoro_state_reset — see pomodoro_state.h. */
void
pomodoro_state_reset(struct pomodoro_state *state)
{
    enter_phase(state, state->phase, false);
}

/* pomodoro_state_elapse — see pomodoro_state.h. */
enum pomodoro_event
pomodoro_state_elapse(struct pomodoro_state *state, int seconds)
{
    if (!state->running || seconds <= 0) {
        return POMODORO_EVENT_NONE;
    }
    if (seconds < state->remaining_seconds) {
        state->remaining_seconds -= seconds;
        return POMODORO_EVENT_NONE;
    }
    if (state->phase == POMODORO_PHASE_WORK) {
        state->completed_pomodoros++;
        enter_phase(state, POMODORO_PHASE_BREAK, true);
        return POMODORO_EVENT_WORK_ENDED;
    }
    enter_phase(state, POMODORO_PHASE_WORK, false);
    return POMODORO_EVENT_BREAK_ENDED;
}

/* pomodoro_state_format — see pomodoro_state.h. */
void
pomodoro_state_format(const struct pomodoro_state *state, char *buf, size_t len)
{
    snprintf(buf, len, "%02d:%02d", state->remaining_seconds / 60, state->remaining_seconds % 60);
}
