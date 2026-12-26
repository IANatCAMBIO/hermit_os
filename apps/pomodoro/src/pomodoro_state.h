/*
 * pomodoro_state.h — the timer's rules, in plain C: a 25-minute pomodoro
 * (work) and a 5-minute short break take turns.  The caller owns the clock:
 * it says how many whole seconds have passed and is told what happened.
 */
#ifndef POMODORO_STATE_H
#define POMODORO_STATE_H

#include <stdbool.h>
#include <stddef.h>

#define POMODORO_WORK_SECONDS  (25 * 60)
#define POMODORO_BREAK_SECONDS (5 * 60)

enum pomodoro_phase {
    POMODORO_PHASE_WORK,
    POMODORO_PHASE_BREAK
};

enum pomodoro_event {
    POMODORO_EVENT_NONE,
    POMODORO_EVENT_WORK_ENDED,
    POMODORO_EVENT_BREAK_ENDED
};

struct pomodoro_state {
    enum pomodoro_phase phase;
    int remaining_seconds;
    bool running;
    int completed_pomodoros;
};

/*
 * pomodoro_state_init — a fresh pomodoro, paused, with none completed.
 *
 * Inputs:
 *   state — the state to fill in
 */
void pomodoro_state_init(struct pomodoro_state *state);

/*
 * pomodoro_phase_name — what the user calls a phase.
 *
 * Inputs:
 *   phase — the phase
 *
 * Output:
 *   a static string, never NULL.
 */
const char *pomodoro_phase_name(enum pomodoro_phase phase);

/*
 * pomodoro_state_toggle — start counting the phase down, or pause it where
 * it is.
 *
 * Inputs:
 *   state — the state to change
 */
void pomodoro_state_toggle(struct pomodoro_state *state);

/*
 * pomodoro_state_reset — put the current phase back to its full length,
 * paused.  The completed count is kept.
 *
 * Inputs:
 *   state — the state to change
 */
void pomodoro_state_reset(struct pomodoro_state *state);

/*
 * pomodoro_state_elapse — let time pass.  A pomodoro that runs out is
 * counted and its break starts at once; a break that runs out leaves a
 * fresh pomodoro paused, for the user to start.  Time beyond the end of a
 * phase is dropped, so a Mac that slept does not run through several.
 *
 * Inputs:
 *   state   — the state to change
 *   seconds — whole seconds since the last call; ignored while paused
 *
 * Output:
 *   what ended, or POMODORO_EVENT_NONE.
 */
enum pomodoro_event pomodoro_state_elapse(struct pomodoro_state *state, int seconds);

/*
 * pomodoro_state_format — the remaining time as "MM:SS".
 *
 * Inputs:
 *   state — the state
 *   buf   — receives the text
 *   len   — its size; 6 bytes hold any phase
 */
void pomodoro_state_format(const struct pomodoro_state *state, char *buf, size_t len);

#endif /* POMODORO_STATE_H */
