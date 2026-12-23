/* thumbs.m — the thumbnail captures and their cache. */

#import <Cocoa/Cocoa.h>

#import "mru.h"
#import "panel.h"
#import "panel_view.h"
#import "private_api.h"
#import "thumbs.h"

/*
 * Thumbnail cache. Populated lazily as windows are focused or activated, and
 * at startup via a staggered bootstrap pass. Touched only on the main thread.
 */
NSMutableDictionary<NSNumber *, NSImage *> *g_thumb_cache = nil; /* win_id -> NSImage */
NSMutableArray<NSNumber *>                 *g_thumb_lru   = nil; /* win_ids, oldest first */
NSMutableDictionary<NSNumber *, NSDate *>  *g_thumb_age   = nil; /* win_id -> last-captured time */
/*
 * Longest side of a captured thumbnail, in pixels. Set on the main thread by
 * gf_fit_thumbs_to_screens, read by the capture queues.
 */
static atomic_int                                  g_thumb_max_px    = 0;
static const NSUInteger                            thumb_cap         = 30;
static const NSTimeInterval                        thumb_stale_after = 30.0; /* seconds */
/*
 * After the panel has been closed this long, drop the whole cache so an idle
 * go_fish returns to its baseline footprint instead of pinning ~tens of MB of
 * bitmaps. Cancelled whenever the panel reopens; quick re-opens stay warm.
 */
static NSTimer                                    *g_thumb_purge_timer = nil;
static const NSTimeInterval                        thumb_idle_purge_after = 45.0; /* seconds */

/*
 * gf_fit_thumbs_to_screens — size thumbnail captures for the attached displays.
 *
 * Sets g_thumb_max_px to the pixel width of the largest tile any of them can
 * show. When that grows, the cached thumbnails are marked stale so the next
 * refresh captures them again at the new size. Main thread only.
 */
void
gf_fit_thumbs_to_screens(void)
{
    CGFloat max_px = min_full_tile_w;
    for (NSScreen *s in [NSScreen screens]) {
        max_px = MAX(max_px, gf_full_tile_width(s) * s.backingScaleFactor);
    }
    int px = (int)ceil(max_px);
    if (px > atomic_exchange(&g_thumb_max_px, px)) [g_thumb_age removeAllObjects];
}

/*
 * Main-thread only. Kick off background thumbnail refresh for any cache
 * misses or stale entries. Each completion path updates the live panel.
 */
void
gf_fire_capture_refresh(NSArray<gf_entry *> *items)
{
    NSDate *now = [NSDate date];
    for (gf_entry *e in items) {
        if (e.minimized || e.window_id == 0 || e.unresponsive) continue;
        if (!e.thumb_loaded) {
            gf_capture_async(e.window_id);
            continue;
        }
        NSDate *age = g_thumb_age[@(e.window_id)];
        if (!age || [now timeIntervalSinceDate:age] > thumb_stale_after) {
            gf_capture_async(e.window_id);
        }
    }
}

/* Main-thread only. Cache-purge bookkeeping; see thumb_idle_purge_after. */
void
gf_cancel_thumb_purge(void)
{
    if (g_thumb_purge_timer) {
        [g_thumb_purge_timer invalidate];
        g_thumb_purge_timer = nil;
    }
}

void
gf_schedule_thumb_purge(void)
{
    gf_cancel_thumb_purge();
    g_thumb_purge_timer = [NSTimer scheduledTimerWithTimeInterval:thumb_idle_purge_after
                                                          repeats:NO
                                                            block:^(NSTimer *_t) {
        g_thumb_purge_timer = nil;
        /* Re-check: a show may have raced in just before the timer fired. */
        if (atomic_load(&g_active)) return;
        [g_thumb_cache removeAllObjects];
        [g_thumb_lru   removeAllObjects];
        [g_thumb_age   removeAllObjects];
    }];
}

/*
 * Downscale a captured CGImage into an NSImage no longer than g_thumb_max_px on
 * either side, the largest a tile is ever drawn on the attached displays.
 * Anything larger would just waste cache memory.
 */
static NSImage *
gf_make_thumb_from_cg(CGImageRef src)
{
    if (!src) return nil;
    size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
    CGFloat max_px = atomic_load(&g_thumb_max_px);
    CGFloat scale  = MIN(max_px / sw, max_px / sh);
    CGImageRef thumb = NULL;
    if (scale >= 1.0) {
        thumb = CGImageRetain(src);
    } else {
        size_t dw = MAX((size_t)1, (size_t)(sw * scale));
        size_t dh = MAX((size_t)1, (size_t)(sh * scale));
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(NULL, dw, dh, 8, 0, cs,
            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (ctx) {
            CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
            CGContextDrawImage(ctx, CGRectMake(0, 0, dw, dh), src);
            thumb = CGBitmapContextCreateImage(ctx);
            CGContextRelease(ctx);
        }
    }
    if (!thumb) return nil;
    NSImage *ns = [[NSImage alloc] initWithCGImage:thumb
                                              size:NSMakeSize(CGImageGetWidth(thumb),
                                                              CGImageGetHeight(thumb))];
    CGImageRelease(thumb);
    return ns;
}

/* Synchronous capture (callable from any queue). nil on failure. */
static NSImage *
gf_capture_sync(CGWindowID win_id)
{
    if (win_id == 0 || !g_cg_window_list_create_image) return nil;
    CGImageRef src = g_cg_window_list_create_image(
        CGRectNull,
        kCGWindowListOptionIncludingWindow,
        win_id,
        kCGWindowImageBoundsIgnoreFraming | kCGWindowImageNominalResolution);
    if (!src) return nil;
    NSImage *thumb = gf_make_thumb_from_cg(src);
    CGImageRelease(src);
    return thumb;
}

/*
 * Main thread only: insert into the cache with LRU bookkeeping. One stored
 * while the panel is closed (at launch, or as apps are activated) is purged
 * like the rest once the switcher has stayed unused a while.
 */
static void
gf_store_thumb(CGWindowID win_id, NSImage *thumb)
{
    if (!thumb || win_id == 0 || !g_thumb_cache) return;
    NSNumber *key = @(win_id);
    g_thumb_cache[key] = thumb;
    g_thumb_age[key]   = [NSDate date];
    [g_thumb_lru removeObject:key];
    [g_thumb_lru addObject:key];
    while (g_thumb_lru.count > thumb_cap) {
        NSNumber *oldest = g_thumb_lru.firstObject;
        if (!oldest) break;
        [g_thumb_cache removeObjectForKey:oldest];
        [g_thumb_age   removeObjectForKey:oldest];
        [g_thumb_lru   removeObjectAtIndex:0];
    }
    if (!atomic_load(&g_active) && !g_thumb_purge_timer) gf_schedule_thumb_purge();
}

/* Capture in background, then cache + refresh the visible panel entry (if any). */
void
gf_capture_async(CGWindowID win_id)
{
    if (win_id == 0 || !g_cg_window_list_create_image) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        @autoreleasepool {
            NSImage *thumb = gf_capture_sync(win_id);
            if (!thumb) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    gf_store_thumb(win_id, thumb);
                    if (atomic_load(&g_active) && g_panel_view) {
                        for (gf_entry *e in g_panel_view.entries) {
                            if (e.window_id == win_id) {
                                e.image = thumb;
                                e.thumb_loaded = YES;
                                [g_panel_view setNeedsDisplay:YES];
                                break;
                            }
                        }
                    }
                }
            });
        }
    });
}

/*
 * Startup pre-warm. Serialized through a utility-priority queue so all the
 * CGImage captures don't pile up in memory simultaneously.
 */
void
gf_bootstrap_capture(void)
{
    NSArray<NSNumber *> *ids = [g_mru copy];
    if (ids.count == 0) return;
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("gofish.thumbcapture.bootstrap", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(q, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    for (NSNumber *wid in ids) {
        CGWindowID win_id = wid.unsignedIntValue;
        dispatch_async(q, ^{
            @autoreleasepool {
                NSImage *thumb = gf_capture_sync(win_id);
                if (!thumb) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    gf_store_thumb(win_id, thumb);
                });
            }
        });
    }
}
