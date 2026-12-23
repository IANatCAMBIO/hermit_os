#pragma once

#include "backend.h"

/*
 * Switcher state machine — the event-driven core that owns the window list,
 * the selected index, and the open/closed state. Called by the
 * hotkey handler (hotkeys.m) and the grid (panel_view.m).
 *
 * All are invoked on the main thread (the hotkey handler, the release poll and
 * the panel mouse handlers all run on the main run loop). They guard the shared state
 * with an internal mutex regardless.
 *
 * None of them block on window enumeration: gf_on_hotkey starts the snapshot and
 * returns, and the grid appears when the list lands. Presses, a hotkey release,
 * or a cancel arriving before then are held and applied on arrival.
 *
 *   shift: nonzero reverses cycle direction.
 *   scope: 0 = all regular apps (Cmd+Tab), 1 = frontmost app only (Cmd+`).
 *
 * gf_on_hotkey / gf_on_commit / gf_on_cancel / gf_on_close return 1 if they handled
 * the event and 0 otherwise.
 */

int  gf_on_hotkey(int shift, int scope);
int  gf_on_commit(void);
int  gf_on_cancel(void);
void gf_set_selection(int idx);
int  gf_on_close(int idx);
/* Close the grid, then focus entry idx's app with its windows arranged as asked. */
void gf_on_focus(int idx, gf_arrange_t arrange);
/*
 * Re-sort the live window list by the current sort mode and refresh the panel.
 * Called when the user clicks the sort toggle in the grid.
 */
void gf_toggle_sort(void);
