/*
 * look.h — the sizes and timings of what only Sparrow has, in points and
 * seconds; what every app has is in shared_look.h.
 */
#ifndef SPARROW_LOOK_H
#define SPARROW_LOOK_H

/* The connections window. */
static const double look_connections_w     = 960.0;
static const double look_connections_h     = 460.0;
static const double look_connections_min_w = 520.0;
static const double look_connections_min_h = 260.0;
static const double look_list_min_w        = 300.0;
static const double look_inspector_w       = 280.0;   /* until dragged                     */
static const double look_inspector_min_w   = 220.0;
static const double look_inspector_pad     = 12.0;
static const double look_inspector_gap     = 10.0;    /* between its parts                 */
static const double look_caption_gap       = 1.0;     /* a value to the caption over it    */
static const double look_map_h             = 180.0;
static const double look_map_degrees       = 10.0;    /* how much of the world it shows    */
static const double look_read_every_s      = 2.0;     /* between two readings ...          */
static const double look_read_leeway_s     = 0.5;     /* ... which may be this late        */
static const double look_active_s          = 15.0;    /* active until quiet for this long  */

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
static const double look_warning_icon  = 24.0;   /* a known threat's sign             */
static const double look_warning_pad   = 10.0;
static const double look_warning_r     = 6.0;    /* its box's corners                 */
static const double look_warning_tint  = 0.12;   /* its box's red, how strong         */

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
