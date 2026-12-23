/* mru.h — which window was used last. */
#pragma once

#import <Cocoa/Cocoa.h>

/* Window IDs, most recently used first. Main thread only. */
extern NSMutableArray<NSNumber *> *g_mru;

/* The window gf_activate_window last pushed ahead of its activation, and when. */
extern CGWindowID     g_last_eager_push_win_id;
extern CFAbsoluteTime g_last_eager_push_time;

/* Start following which window has the focus. Once, at launch. */
void gf_setup_mru_tracking(void);

/* Put a window at the front of the list. */
void gf_push_mru(CGWindowID win_id);

/* Add windows the list does not have yet at its end, in the order given. */
void gf_seed_mru_tail(NSArray<NSNumber *> *ordered);

/* Ignore focus changes for a moment: windows are being rearranged, not used. */
void gf_mute_mru(void);
