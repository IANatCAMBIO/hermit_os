// thumbs.m — the thumbnail captures and their cache.

#import <Cocoa/Cocoa.h>

#import "mru.h"
#import "panel.h"
#import "panel_view.h"
#import "private_api.h"
#import "thumbs.h"

// Thumbnail cache. Populated lazily as windows are focused or activated, and
// at startup via a staggered bootstrap pass. Touched only on the main thread.
NSMutableDictionary<NSNumber *, NSImage *> *gThumbCache = nil; // winID -> NSImage
NSMutableArray<NSNumber *>                 *gThumbLRU   = nil; // winIDs, oldest first
NSMutableDictionary<NSNumber *, NSDate *>  *gThumbAge   = nil; // winID -> last-captured time
// Longest side of a captured thumbnail, in pixels. Set on the main thread by
// gf_fitThumbsToScreens, read by the capture queues.
static atomic_int                                  gThumbMaxPx      = 0;
static const NSUInteger                            kThumbCap        = 30;
static const NSTimeInterval                        kThumbStaleAfter = 30.0; // seconds
// After the panel has been closed this long, drop the whole cache so an idle
// go_fish returns to its baseline footprint instead of pinning ~tens of MB of
// bitmaps. Cancelled whenever the panel reopens; quick re-opens stay warm.
static NSTimer                                    *gThumbPurgeTimer = nil;
static const NSTimeInterval                        kThumbIdlePurgeAfter = 45.0; // seconds

/*
 * gf_fitThumbsToScreens — size thumbnail captures for the attached displays.
 *
 * Sets gThumbMaxPx to the pixel width of the largest tile any of them can
 * show. When that grows, the cached thumbnails are marked stale so the next
 * refresh captures them again at the new size. Main thread only.
 */
void gf_fitThumbsToScreens(void) {
    CGFloat maxPx = kMinFullTileW;
    for (NSScreen *s in [NSScreen screens]) {
        maxPx = MAX(maxPx, gf_fullTileWidth(s) * s.backingScaleFactor);
    }
    int px = (int)ceil(maxPx);
    if (px > atomic_exchange(&gThumbMaxPx, px)) [gThumbAge removeAllObjects];
}

// Main-thread only. Kick off background thumbnail refresh for any cache
// misses or stale entries. Each completion path updates the live panel.
void gf_fireCaptureRefresh(NSArray<GFEntry *> *items) {
    NSDate *now = [NSDate date];
    for (GFEntry *e in items) {
        if (e.minimized || e.windowID == 0 || e.unresponsive) continue;
        if (!e.thumbLoaded) {
            gf_captureAsync(e.windowID);
            continue;
        }
        NSDate *age = gThumbAge[@(e.windowID)];
        if (!age || [now timeIntervalSinceDate:age] > kThumbStaleAfter) {
            gf_captureAsync(e.windowID);
        }
    }
}

// Main-thread only. Cache-purge bookkeeping; see kThumbIdlePurgeAfter.
void gf_cancelThumbPurge(void) {
    if (gThumbPurgeTimer) {
        [gThumbPurgeTimer invalidate];
        gThumbPurgeTimer = nil;
    }
}

void gf_scheduleThumbPurge(void) {
    gf_cancelThumbPurge();
    gThumbPurgeTimer = [NSTimer scheduledTimerWithTimeInterval:kThumbIdlePurgeAfter
                                                       repeats:NO
                                                         block:^(NSTimer *_t) {
        gThumbPurgeTimer = nil;
        // Re-check: a show may have raced in just before the timer fired.
        if (atomic_load(&gActive)) return;
        [gThumbCache removeAllObjects];
        [gThumbLRU   removeAllObjects];
        [gThumbAge   removeAllObjects];
    }];
}

// Downscale a captured CGImage into an NSImage no longer than gThumbMaxPx on
// either side, the largest a tile is ever drawn on the attached displays.
// Anything larger would just waste cache memory.
static NSImage *gf_makeThumbFromCG(CGImageRef src) {
    if (!src) return nil;
    size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
    CGFloat maxPx = atomic_load(&gThumbMaxPx);
    CGFloat scale = MIN(maxPx / sw, maxPx / sh);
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

// Synchronous capture (callable from any queue). nil on failure.
static NSImage *gf_captureSync(CGWindowID winID) {
    if (winID == 0 || !gCGWindowListCreateImage) return nil;
    CGImageRef src = gCGWindowListCreateImage(
        CGRectNull,
        kCGWindowListOptionIncludingWindow,
        winID,
        kCGWindowImageBoundsIgnoreFraming | kCGWindowImageNominalResolution);
    if (!src) return nil;
    NSImage *thumb = gf_makeThumbFromCG(src);
    CGImageRelease(src);
    return thumb;
}

// Main thread only: insert into the cache with LRU bookkeeping. One stored
// while the panel is closed (at launch, or as apps are activated) is purged
// like the rest once the switcher has stayed unused a while.
static void gf_storeThumb(CGWindowID winID, NSImage *thumb) {
    if (!thumb || winID == 0 || !gThumbCache) return;
    NSNumber *key = @(winID);
    gThumbCache[key] = thumb;
    gThumbAge[key]   = [NSDate date];
    [gThumbLRU removeObject:key];
    [gThumbLRU addObject:key];
    while (gThumbLRU.count > kThumbCap) {
        NSNumber *oldest = gThumbLRU.firstObject;
        if (!oldest) break;
        [gThumbCache removeObjectForKey:oldest];
        [gThumbAge   removeObjectForKey:oldest];
        [gThumbLRU   removeObjectAtIndex:0];
    }
    if (!atomic_load(&gActive) && !gThumbPurgeTimer) gf_scheduleThumbPurge();
}

// Capture in background, then cache + refresh the visible panel entry (if any).
void gf_captureAsync(CGWindowID winID) {
    if (winID == 0 || !gCGWindowListCreateImage) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        @autoreleasepool {
            NSImage *thumb = gf_captureSync(winID);
            if (!thumb) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    gf_storeThumb(winID, thumb);
                    if (atomic_load(&gActive) && gPanelView) {
                        for (GFEntry *e in gPanelView.entries) {
                            if (e.windowID == winID) {
                                e.image = thumb;
                                e.thumbLoaded = YES;
                                [gPanelView setNeedsDisplay:YES];
                                break;
                            }
                        }
                    }
                }
            });
        }
    });
}

// Startup pre-warm. Serialized through a utility-priority queue so all the
// CGImage captures don't pile up in memory simultaneously.
void gf_bootstrapCapture(void) {
    NSArray<NSNumber *> *ids = [gMRU copy];
    if (ids.count == 0) return;
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("gofish.thumbcapture.bootstrap", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(q, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    });
    for (NSNumber *wid in ids) {
        CGWindowID winID = wid.unsignedIntValue;
        dispatch_async(q, ^{
            @autoreleasepool {
                NSImage *thumb = gf_captureSync(winID);
                if (!thumb) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    gf_storeThumb(winID, thumb);
                });
            }
        });
    }
}
