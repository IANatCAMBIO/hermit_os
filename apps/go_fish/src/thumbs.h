// thumbs.h — the thumbnail captures and their cache.
#pragma once

#import <Cocoa/Cocoa.h>

@class GFEntry;

// The captured thumbnails by window ID, the IDs oldest first, and when each was
// captured. Main thread only.
extern NSMutableDictionary<NSNumber *, NSImage *> *gThumbCache;
extern NSMutableArray<NSNumber *>                 *gThumbLRU;
extern NSMutableDictionary<NSNumber *, NSDate *>  *gThumbAge;

// Capture one window in the background; the grid shows it when it lands.
void gf_captureAsync(CGWindowID winID);

// Capture the windows on screen, a few at a time. At launch.
void gf_bootstrapCapture(void);

// Capture what the entries miss, or have only an old picture of.
void gf_fireCaptureRefresh(NSArray<GFEntry *> *items);

// Size captures for the attached displays.
void gf_fitThumbsToScreens(void);

// Let the cache go once the grid has been closed a while, or do not after all.
void gf_scheduleThumbPurge(void);
void gf_cancelThumbPurge(void);
