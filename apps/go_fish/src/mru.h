// mru.h — which window was used last.
#pragma once

#import <Cocoa/Cocoa.h>

// Window IDs, most recently used first. Main thread only.
extern NSMutableArray<NSNumber *> *gMRU;

// The window gf_activateWindow last pushed ahead of its activation, and when.
extern CGWindowID     gLastEagerPushWinID;
extern CFAbsoluteTime gLastEagerPushTime;

// Start following which window has the focus. Once, at launch.
void gf_setupMRUTracking(void);

// Put a window at the front of the list.
void gf_pushMRU(CGWindowID winID);

// Add windows the list does not have yet at its end, in the order given.
void gf_seedMRUTail(NSArray<NSNumber *> *ordered);

// Ignore focus changes for a moment: windows are being rearranged, not used.
void gf_muteMRU(void);
