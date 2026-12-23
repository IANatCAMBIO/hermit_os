/* windows.h — the windows of every app, by Accessibility. */
#pragma once

#import <Cocoa/Cocoa.h>

/*
 * Per-app AX messaging timeout. Keeps a single unresponsive app from stalling
 * the entire window snapshot. The app still appears in the grid as a
 * placeholder entry (unresponsive=1, ax_ref=NULL).
 */
static const float ax_app_timeout = 0.1f; /* seconds */

/* The limit for every call that sets none of its own (gf_setup_mru_tracking). */
static const float ax_default_timeout = 0.5f; /* seconds */

/* Drop what is remembered of an app's main window. When it quits. */
void gf_forget_main_window_name(pid_t pid);

/* The windows on screen, front to back; see windows.m. */
NSArray<NSNumber *> *gf_on_screen_windows(
        NSDictionary<NSNumber *, NSNumber *> **out_index);
