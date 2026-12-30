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
static const double look_tokens_s     = 5.0;    /* changes to transcripts are gathered this long, then counted */
static const double look_tokens_idle_s = 60.0;  /* ... and without any, a new day is looked for this often */

/* The graph of the last days' use. */
static const double look_chart_h      = 164.0;
static const double look_chart_inset  = 16.0;   /* around it                              */
static const double look_chart_title_gap = 8.0; /* between its title, the menu and itself */
static const double look_chart_line_h = 18.0;   /* a day's number over its bar, its name under */
static const double look_chart_band_w = 96.0;   /* a day's share of the width, at most    */
static const double look_chart_bar_w  = 24.0;   /* a bar, at most ...                     */
static const double look_chart_bar_share = 0.7; /* ... and its share of its day's width   */
static const double look_chart_text_gap = 4.0;  /* between one day's text and the next's  */
static const double look_chart_radius = 4.0;    /* a bar's top corners                    */

#endif /* SHEPHERD_LOOK_H */
