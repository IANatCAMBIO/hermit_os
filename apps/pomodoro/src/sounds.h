/*
 * sounds.h — what is heard: the ticking, and the bell at a phase's end.
 * Main thread only.
 */
#import <Foundation/Foundation.h>

#include "pomodoro_state.h"

/*
 * sounds_set_ticking — start the ticking, or stop it.  Doing so again
 * changes nothing.
 *
 * Inputs:
 *   on — whether it should be heard
 */
void sounds_set_ticking(BOOL on);

/*
 * sounds_ring — ring for the end of a phase: Glass for a pomodoro, Blow for
 * a break.
 *
 * Inputs:
 *   event — which ended
 */
void sounds_ring(enum pomodoro_event event);
