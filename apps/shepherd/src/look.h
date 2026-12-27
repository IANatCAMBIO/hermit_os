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
static const double look_state_icon   = 9.0;    /* the state dot's point size            */
static const double look_editor_font  = 12.0;
static const double look_editor_inset = 8.0;
static const double look_editor_min_h = 80.0;
static const double look_list_share   = 0.45;   /* the list's share over the editor      */

static const double look_refresh_s    = 1.0;    /* the dashboard is read this often      */
static const double look_hidden_s     = 3.0;    /* ... and this often with the window hidden */
static const double look_sessions_s   = 15.0;   /* and the session history this often    */

static const double look_menu_bar_icon = 18.0;
static const double look_tokens_s     = 5.0;    /* the tokens used are counted this often */

/* The graph of the last days' use. */
static const int    look_chart_days   = 7;
static const double look_chart_h      = 190.0;
static const double look_chart_inset  = 16.0;   /* around it                              */
static const double look_chart_title_h = 26.0;  /* the title, and the air under it        */
static const double look_chart_line_h = 18.0;   /* a day's number over its bar, its name under */
static const double look_chart_band_w = 96.0;   /* a day's share of the width, at most    */
static const double look_chart_bar_w  = 24.0;
static const double look_chart_radius = 4.0;    /* a bar's top corners                    */

#endif /* SHEPHERD_LOOK_H */
