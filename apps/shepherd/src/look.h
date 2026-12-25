/*
 * look.h — the sizes and timings of what only Shepherd has, in points and
 * seconds; what every app has is in shared_look.h.
 */
#ifndef SHEPHERD_LOOK_H
#define SHEPHERD_LOOK_H

static const double look_window_w     = 1120.0;
static const double look_window_h     = 620.0;
static const double look_window_min_w = 640.0;
static const double look_window_min_h = 360.0;
static const double look_pane_min_w   = 380.0;
static const double look_row_h        = 22.0;
static const double look_state_icon   = 9.0;    /* the state dot's point size            */
static const double look_editor_font  = 12.0;
static const double look_editor_inset = 8.0;
static const double look_editor_min_h = 80.0;
static const double look_list_share   = 0.45;   /* the list's share over the editor      */

static const double look_refresh_s    = 1.0;    /* the dashboard is read this often      */
static const double look_hidden_s     = 3.0;    /* ... and this often with the window hidden */
static const double look_sessions_s   = 15.0;   /* and the session history this often    */

static const double look_menu_bar_icon = 18.0;
static const double look_tokens_s     = 5.0;    /* the menu bar's tokens are counted this often */

#endif /* SHEPHERD_LOOK_H */
