/*
 * look.h — the sizes of what only AppCleaner has, in points; what every app
 * has is in shared_look.h.
 */
#ifndef CLEANER_LOOK_H
#define CLEANER_LOOK_H

static const double look_dropzone_side = 200.0;

static const double look_list_w     = 360.0;
static const double look_list_h     = 480.0;
static const double look_list_min_w = 280.0;
static const double look_list_min_h = 200.0;
static const double look_row_h      = 52.0;
static const double look_icon_side  = 36.0;

/* The review panel.  Its width is the user's from then on; the one for
 * orphan files starts wider: more paths, longer paths. */
static const double look_review_w           = 720.0;
static const double look_orphan_w           = 860.0;
static const double look_review_min_w       = 420.0;
static const double look_review_list_h      = 260.0;  /* the list's share before it is resized */
static const double look_orphan_list_h      = 520.0;
static const double look_review_icon_side   = 64.0;
static const double look_review_margin      = 20.0;
static const double look_note_inset         = 102.0;  /* lines a note up under the path column */

static const double look_progress_w = 460.0;

#endif /* CLEANER_LOOK_H */
