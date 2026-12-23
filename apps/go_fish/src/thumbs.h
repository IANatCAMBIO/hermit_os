/* thumbs.h — the thumbnail captures and their cache. */
#pragma once

#import <Cocoa/Cocoa.h>

@class gf_entry;

/*
 * The captured thumbnails by window ID, the IDs oldest first, and when each was
 * captured. Main thread only.
 */
extern NSMutableDictionary<NSNumber *, NSImage *> *g_thumb_cache;
extern NSMutableArray<NSNumber *>                 *g_thumb_lru;
extern NSMutableDictionary<NSNumber *, NSDate *>  *g_thumb_age;

/* Capture one window in the background; the grid shows it when it lands. */
void gf_capture_async(CGWindowID win_id);

/* Capture the windows on screen, a few at a time. At launch. */
void gf_bootstrap_capture(void);

/* Capture what the entries miss, or have only an old picture of. */
void gf_fire_capture_refresh(NSArray<gf_entry *> *items);

/* Size captures for the attached displays. */
void gf_fit_thumbs_to_screens(void);

/* Let the cache go once the grid has been closed a while, or do not after all. */
void gf_schedule_thumb_purge(void);
void gf_cancel_thumb_purge(void);
