/*
 * look.h — the sizes and timings of what only Audit has, in points and
 * seconds; what every app has is in shared_look.h.
 */
#ifndef AUDIT_LOOK_H
#define AUDIT_LOOK_H

#include "shared_look.h"

static const double look_window_w     = 1100.0;
static const double look_window_h     = 680.0;
static const double look_window_min_w = 920.0;      /* the columns at their narrowest */
static const double look_window_min_h = 460.0;

static const double look_menu_bar_icon = 20.0;

/* A look at everything once an hour, whenever in that time suits macOS. */
static const double look_check_s       = 3600.0;
static const double look_check_slack_s = 1200.0;

/* A step of the setup checklist: its mark, and the room for its button. */
static const double look_setup_mark     = 18.0;
static const double look_setup_mark_pt  = 14.0;
static const double look_setup_gap      = 8.0;
static const double look_setup_button_w = 130.0;

/* The bar over the list of the baseline, the changes and the findings. */
static const double look_ask_h     = 36.0;
static const double look_ask_inset = 12.0;

/* The widest these columns get: the advice needs the room. */
static const double look_item_max_w   = 270.0;
static const double look_value_max_w  = 150.0;

/* What there is to say about the selected item, under the list. */
static const double look_detail_h     = 92.0;
static const double look_detail_inset = 8.0;

/* A finding of a security audit, under the list of them. */
static const double look_issue_h           = 300.0;     /* until the divider is dragged */
static const double look_issue_min_h       = 120.0;     /* and the list's */
static const double look_issue_button_w    = 190.0;
static const double look_issue_title_max_w = 420.0;
static const double look_issue_title_font  = 15.0;

enum { look_events_max = 2000 };                    /* kept in memory while the window is open */

#endif /* AUDIT_LOOK_H */
