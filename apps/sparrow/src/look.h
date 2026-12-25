/*
 * look.h — the sizes and timings of what only Sparrow has, in points and
 * seconds; what every app has is in shared_look.h.
 */
#ifndef SPARROW_LOOK_H
#define SPARROW_LOOK_H

/* The rules window. */
static const double look_window_w      = 980.0;
static const double look_window_h      = 560.0;
static const double look_window_min_w  = 640.0;
static const double look_window_min_h  = 320.0;
static const double look_pane_min_w    = 420.0;
static const double look_row_h         = 22.0;
static const double look_row_icon      = 16.0;
static const double look_cell_gap      = 6.0;    /* a program's icon to its name      */
static const double look_search_wait_s = 0.15;   /* typing pauses before a search     */

/* The alert. */
static const double look_alert_w       = 460.0;
static const double look_alert_icon    = 48.0;
static const double look_alert_margin  = 20.0;
static const double look_alert_gap     = 12.0;   /* between its parts                 */
static const double look_alert_label_w = 72.0;   /* "Program", "Signed by", …         */
static const double look_alert_name    = 13.0;   /* the program's name, bold          */

/* The dialogs: a rule, a program's details, the first run. */
static const double look_form_w        = 420.0;
static const double look_form_label_w  = 64.0;
static const double look_form_gap      = 8.0;
static const double look_port_w        = 72.0;

/* The settings. */
static const double look_list_field_w  = 360.0;  /* a list's file or address          */

/* The sparrow in the menu bar. */
static const double look_menu_bar_icon = 20.0;

#endif /* SPARROW_LOOK_H */
