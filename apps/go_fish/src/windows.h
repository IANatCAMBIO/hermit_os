// windows.h — the windows of every app, by Accessibility.
#pragma once

#import <Cocoa/Cocoa.h>

// Per-app AX messaging timeout. Keeps a single unresponsive app from stalling
// the entire window snapshot. The app still appears in the grid as a
// placeholder entry (unresponsive=1, axRef=NULL).
static const float kAXAppTimeout = 0.1f; // seconds

// The limit for every call that sets none of its own (gf_setupMRUTracking).
static const float kAXDefaultTimeout = 0.5f; // seconds

// Drop what is remembered of an app's main window. When it quits.
void gf_forgetMainWindowName(pid_t pid);

// The windows on screen, front to back; see windows.m.
NSArray<NSNumber *> *gf_onScreenWindows(
        NSDictionary<NSNumber *, NSNumber *> **out_index);
