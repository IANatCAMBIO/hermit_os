/*
 * look.h — the sizes, colours and timings of what only Drives has, in points
 * and seconds; what every app has is in shared_look.h.
 */
#ifndef DRIVES_LOOK_H
#define DRIVES_LOOK_H

#include "shared_look.h"

static const double look_window_w     = 860.0;
static const double look_window_h     = 420.0;
static const double look_window_min_w = 560.0;
static const double look_window_min_h = 260.0;

/* What the window says in place of a list. */
static const double look_empty_icon   = 96.0;
static const double look_empty_w      = 360.0;
static const double look_empty_gap    = 12.0;

static const double look_menu_bar_icon = 18.0;
static const double look_poll_s        = 60.0;  /* Google is asked for changes this often */

/* The Activity window. */
static const double look_activity_w      = 760.0;
static const double look_activity_h      = 620.0;
static const double look_activity_min_w  = 480.0;
static const double look_activity_min_h  = 420.0;
static const double look_activity_inset  = 16.0;
static const double look_graph_h         = 130.0;
static const double look_graph_line      = 2.0;
static const double look_graph_title_h   = 22.0;
static const double look_graph_scale_w   = 64.0;    /* the scale's numbers, at the right  */
static const double look_graph_key       = 9.0;     /* a series' dot                      */
static const double look_graph_font      = 11.0;
static const double look_log_font        = 11.0;
static const double look_log_min_h       = 120.0;
static const double look_sample_s        = 3.0;     /* a sample is taken this often       */
enum { look_samples_max = 600 };                    /* and this many are shown: half an hour */

/* The series: told apart by people who see colours differently, too. */
static const shared_color_t look_series_1 = { { 0.145, 0.490, 0.878, 1 }, { 0.200, 0.549, 0.929, 1 } };
static const shared_color_t look_series_2 = { { 0.957, 0.447, 0.188, 1 }, { 0.906, 0.400, 0.141, 1 } };

#endif /* DRIVES_LOOK_H */
