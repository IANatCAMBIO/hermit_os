/* arrange.m — Minimize All, Cascade All and the grid's cascade and tile buttons. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "mru.h"
#import "windows.h"

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* qsort comparator: ascending by z_order (frontmost first). */
static int
gf_cmp_z_order(const void *a, const void *b)
{
    int za = ((const gf_window_t *)a)->z_order;
    int zb = ((const gf_window_t *)b)->z_order;
    return (za > zb) - (za < zb);
}

/*
 * gf_cmp_recency — qsort comparator: most recently used first, whether or not
 * the window is minimized. Windows never used fall back to z_order.
 *
 * Inputs:
 *   a, b — gf_window_t entries
 *
 * Output:
 *   Negative, zero or positive, as qsort expects.
 */
static int
gf_cmp_recency(const void *a, const void *b)
{
    int ra = ((const gf_window_t *)a)->mru_rank;
    int rb = ((const gf_window_t *)b)->mru_rank;
    return ra != rb ? (ra > rb) - (ra < rb) : gf_cmp_z_order(a, b);
}

void
gf_minimize_all(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *w = gf_enumerate_windows(&n, 0);
            if (!w) return;
            gf_mute_mru();
            for (int i = 0; i < n; i++) {
                if (!w[i].minimized && w[i].ax_ref) {
                    AXUIElementSetAttributeValue(
                        (AXUIElementRef)w[i].ax_ref,
                        kAXMinimizedAttribute, kCFBooleanTrue);
                    gf_mute_mru();   /* re-arm; the storm outlives the loop */
                }
                free(w[i].title);
                free(w[i].app_name);
                if (w[i].ax_ref) gf_release(w[i].ax_ref);
            }
            free(w);
        }
    });
}

/*
 * Placement writes go to the window element, not the application element:
 * AXUIElementSetMessagingTimeout applies only to the object it is called on
 * ("not for other accessibility objects that are equal to it"), so the old
 * code — which created a throwaway AXUIElementCreateApplication ref, set 2.0s
 * on it, and released it — never actually raised the timeout on anything we
 * wrote to. Placement is user-initiated and can afford to wait: a busy app
 * (Firefox mid-render, Electron on a heavy page) needs far longer than the
 * 0.1s enumeration budget to service a resize.
 */
static const float ax_place_timeout = 2.0f;      /* seconds */

/*
 * A frame has landed when both axes are within this many points of target.
 * Apps routinely round to their own content grid (Terminal snaps to character
 * cells), so an exact match is not a reachable goal.
 */
static const CGFloat place_tolerance = 2.0;

/*
 * The most a window may exceed its target size and still be taken for one that
 * rounded up to its content grid, which asking for a little less cures. Beyond
 * this the app is refusing the size (a minimum or fixed size).
 */
static const CGFloat place_max_rounding = 40.0;

/*
 * Write / read-back / rewrite budget per window. Converged windows return on
 * the first or second attempt; the backoff only gets paid by windows that are
 * still settling.
 */
static const int        place_attempts  = 8;
static const useconds_t place_settle_us = 50 * 1000;

/*
 * How long to wait for an animated state change (un-minimize, full-screen
 * exit) to finish. A full-screen exit is a Space transition and is the slow
 * one, at roughly a second.
 */
static const useconds_t place_transition_us = 1500 * 1000;

/*
 * Z-order sweep: how long to wait for a pending app activation to land, the
 * gap between individual raises, and how many times to re-sweep if the stack
 * still reads back wrong. See gf_restore_z_order.
 */
static const useconds_t raise_activate_us = 800 * 1000;
static const useconds_t raise_step_us     =  25 * 1000;
static const int        raise_passes      = 3;

/*
 * Serial queue for the placement loop. It must not run on the main queue: it
 * sleeps between retries and issues synchronous AX round-trips that can each
 * take hundreds of milliseconds. Serial so two cascades fired in quick
 * succession queue up instead of interleaving AX writes to the same windows.
 */
static dispatch_queue_t
gf_place_queue(void)
{
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.gofish.place", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

/*
 * Cascade staircase parameters. Computed once on the main thread (NSScreen and
 * NSEvent are main-thread affine) and consumed by the placement worker.
 */
typedef struct {
    CGFloat start_x, start_y;   /* AX-space top-left of the target visible area */
    CGFloat offset;             /* per-step diagonal shift */
    int     max_step;           /* steps before the staircase wraps */
    CGSize  size;               /* uniform window size */
} gf_cascade_geom_t;

/*
 * One window queued for placement. Built on the main thread from the
 * enumeration snapshot (which is freed immediately afterwards), handed to the
 * placement queue, then to the completion block, which owns and frees it.
 */
typedef struct {
    AXUIElementRef ax;          /* retained +1 */
    pid_t          pid;
    CGWindowID     wid;         /* 0 if unknown; used to verify the final stack */
    int            minimized;   /* was minimized at enumeration time */
    int            hidden;      /* owning app was hidden (Cmd-H) at enumeration time */
    char          *label;       /* malloc'd "App — Title", for diagnostics */
} gf_place_item_t;

/*
 * gf_target_area — visible area of the screen under the mouse, where bulk
 * placement arranges windows.
 *
 * Output:
 *   The area in AX coordinates: y-down with the origin at the primary
 *   screen's top-left, converted from AppKit's y-up bottom-left space.
 *
 * Must be called on the main thread.
 */
static CGRect
gf_target_area(void)
{
    NSPoint cursor = [NSEvent mouseLocation];
    NSScreen *screen = [NSScreen mainScreen];
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(cursor, s.frame)) { screen = s; break; }
    }
    NSRect vf = screen.visibleFrame;

    /* The AX-primary screen is the one whose AppKit origin is (0,0) — not
     * necessarily firstObject, especially after a monitor change. */
    CGFloat primary_h = [NSScreen mainScreen].frame.size.height;
    for (NSScreen *ps in [NSScreen screens])
        if (ps.frame.origin.x == 0.0 && ps.frame.origin.y == 0.0)
            { primary_h = ps.frame.size.height; break; }

    return CGRectMake(vf.origin.x, primary_h - NSMaxY(vf),
                      vf.size.width, vf.size.height);
}

/*
 * gf_cascade_geometry — staircase parameters for a target area.
 *
 * Inputs:
 *   area — area to cascade in, from gf_target_area
 *
 * Output:
 *   Parameters in AX coordinates.
 */
static gf_cascade_geom_t
gf_cascade_geometry(CGRect area)
{
    gf_cascade_geom_t g;
    g.start_x = area.origin.x;
    g.start_y = area.origin.y;
    g.offset  = 32.0;
    /* Wrap the staircase before it pushes windows off the visible area,
     * leaving ~300pt of vertical room for the trailing window's content. */
    CGFloat budget = MAX(area.size.height - 300.0, g.offset * 2);
    g.max_step = MAX(1, (int)(budget / g.offset));
    /* Uniform target size: 75% of the visible area, clamped so windows aren't
     * huge on big displays or unusable on small ones. */
    g.size.width  = MIN(MAX(area.size.width  * 0.75, 480.0), 1600.0);
    g.size.height = MIN(MAX(area.size.height * 0.75, 320.0), 1000.0);
    return g;
}

/*
 * gf_cascade_rect — target frame for one rung of the staircase.
 *
 * Inputs:
 *   g    — staircase parameters, must not be NULL
 *   step — rung index; wraps at g->max_step
 *
 * Output:
 *   The target frame in AX coordinates.
 */
static CGRect
gf_cascade_rect(const gf_cascade_geom_t *g, int step)
{
    int s = step % g->max_step;
    return CGRectMake(g->start_x + g->offset * s, g->start_y + g->offset * s,
                      g->size.width, g->size.height);
}

/*
 * gf_tile_columns — number of columns in a tiled grid.
 *
 * The grid is as close to square as the count allows, with the extra column
 * (or, on a portrait screen, the extra row) along the longer side.
 *
 * Inputs:
 *   area  — area to tile, from gf_target_area
 *   count — number of windows sharing the area, must be > 0
 *
 * Output:
 *   The column count, at least 1.
 */
static int
gf_tile_columns(CGRect area, int count)
{
    int longer  = (int)ceil(sqrt((double)count));
    int shorter = (count + longer - 1) / longer;
    return area.size.width >= area.size.height ? longer : shorter;
}

/*
 * gf_bool_attr — read a boolean AX attribute.
 *
 * Inputs:
 *   ax   — window element, must not be NULL
 *   attr — attribute to read
 *
 * Output:
 *   The value, or NO if the app does not expose the attribute.
 */
static BOOL
gf_bool_attr(AXUIElementRef ax, CFStringRef attr)
{
    CFTypeRef v = NULL;
    BOOL out = NO;
    if (AXUIElementCopyAttributeValue(ax, attr, &v) == kAXErrorSuccess && v) {
        out = CFGetTypeID(v) == CFBooleanGetTypeID() &&
              CFBooleanGetValue((CFBooleanRef)v);
        CFRelease(v);
    }
    return out;
}

/*
 * gf_set_bool_attr_and_wait — write a boolean AX attribute and wait for the app to
 * report the new value.
 *
 * Un-minimizing and leaving full screen are animated, and
 * AXUIElementSetAttributeValue returns as soon as the app accepts the message,
 * not when the transition has finished. Geometry written into that gap is
 * wasted: the restore animation completes afterwards and puts the window back
 * at its pre-minimize frame.
 *
 * Inputs:
 *   ax        — window element, must not be NULL
 *   attr      — boolean attribute to write
 *   desired   — value to write and then wait for
 *   timeout_us — give up after this long
 *
 * Output:
 *   YES if the attribute read back as desired. NO on timeout, or if the app
 *   does not expose the attribute — in both cases the caller should carry on.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL
gf_set_bool_attr_and_wait(AXUIElementRef ax, CFStringRef attr,
                          BOOL desired, useconds_t timeout_us)
{
    AXUIElementSetAttributeValue(ax, attr,
        desired ? kCFBooleanTrue : kCFBooleanFalse);

    const useconds_t step_us = 40 * 1000;
    for (useconds_t waited = 0; waited <= timeout_us; waited += step_us) {
        CFTypeRef v = NULL;
        if (AXUIElementCopyAttributeValue(ax, attr, &v) != kAXErrorSuccess || !v)
            return NO;                  /* unsupported — nothing to wait for */
        BOOL now = (CFGetTypeID(v) == CFBooleanGetTypeID())
                   ? CFBooleanGetValue((CFBooleanRef)v) : NO;
        CFRelease(v);
        if (now == desired) return YES;
        usleep(step_us);
    }
    return NO;
}

/*
 * gf_unhide_app_and_wait — bring a hidden (Cmd-H) app back on screen.
 *
 * A hidden app's windows report minimized=NO and are absent from the
 * WindowServer's on-screen list, so nothing about them can be placed until the
 * app is visible again. Unhiding is asynchronous, and geometry written before
 * it completes is discarded the same way a mid-restore write is, so wait for
 * the app to report itself visible before returning.
 *
 * -unhide only reverses the hide; unlike -activate it does not bring the app
 * forward, so the cascade's own activation still decides what ends up on top.
 *
 * Inputs:
 *   pid       — the owning process
 *   timeout_us — give up after this long
 *
 * Output:
 *   YES if the app is visible (including when it never was hidden), NO on
 *   timeout or if the process has gone away.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL
gf_unhide_app_and_wait(pid_t pid, useconds_t timeout_us)
{
    NSRunningApplication *app =
        [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) return NO;
    if (!app.hidden) return YES;
    [app unhide];

    const useconds_t step_us = 40 * 1000;
    for (useconds_t waited = 0; waited <= timeout_us; waited += step_us) {
        if (!app.hidden) return YES;
        usleep(step_us);
    }
    fprintf(stderr, "go_fish place: app pid %d never unhid\n", (int)pid);
    return NO;
}

/*
 * gf_read_frame — read a window's current AX position and size.
 *
 * Inputs:
 *   ax  — window element, must not be NULL
 *   out — receives the frame in AX coordinates on success, must not be NULL
 *
 * Output:
 *   YES if both attributes were read, NO otherwise (*out left untouched).
 */
static BOOL
gf_read_frame(AXUIElementRef ax, CGRect *out)
{
    CFTypeRef pos_ref = NULL, sz_ref = NULL;
    AXUIElementCopyAttributeValue(ax, kAXPositionAttribute, &pos_ref);
    AXUIElementCopyAttributeValue(ax, kAXSizeAttribute, &sz_ref);

    BOOL ok = NO;
    CGPoint pt; CGSize sz;
    if (pos_ref && sz_ref &&
        CFGetTypeID(pos_ref) == AXValueGetTypeID() &&
        CFGetTypeID(sz_ref)  == AXValueGetTypeID() &&
        AXValueGetValue((AXValueRef)pos_ref, kAXValueCGPointType, &pt) &&
        AXValueGetValue((AXValueRef)sz_ref,  kAXValueCGSizeType,  &sz)) {
        *out = CGRectMake(pt.x, pt.y, sz.width, sz.height);
        ok = YES;
    }
    if (pos_ref) CFRelease(pos_ref);
    if (sz_ref)  CFRelease(sz_ref);
    return ok;
}

/*
 * gf_grow_shrink — how much less than the target to ask for on one axis, after
 * a window settled larger than the target.
 *
 * Terminal rounds to the nearest character cell, so a window can come back up
 * to half a cell too big and cover the title bar of the tile below. Asking for
 * the overshoot less is not always enough to reach the next cell down, so the
 * reduction more than doubles each time.
 *
 * Inputs:
 *   shrink — reduction already in use, 0 at first
 *   actual — size the window settled at
 *   target — largest size wanted
 *
 * Output:
 *   The new reduction; shrink unchanged if the window fits, or if the app is
 *   refusing the size rather than rounding it.
 */
static CGFloat
gf_grow_shrink(CGFloat shrink, CGFloat actual, CGFloat target)
{
    CGFloat over = actual - target;
    if (over <= 0.5 || over > place_max_rounding || shrink > place_max_rounding) {
        return shrink;
    }
    return shrink * 2 + over;
}

/*
 * gf_place_window — force one window to a target frame, tolerating apps that
 * apply AX geometry writes asynchronously.
 *
 * A single size-then-position pass is not reliable, which is why the first
 * cascade misplaces windows and an immediate second cascade looks perfect —
 * the second run starts from windows that have already settled. Three things
 * go wrong on the first pass:
 *
 *   - kAXSize returns when the app accepts the message, not when the frame has
 *     actually changed. A window still at its old, oversized frame when the
 *     position write lands has that position clamped by the WindowServer to
 *     keep the window on screen, so it never reaches the cascade origin.
 *   - A window that was just un-minimized or taken out of full screen finishes
 *     its restore animation after our writes and overwrites them.
 *   - Apps that resize on their own run loop (Electron/Chromium, JetBrains)
 *     acknowledge the write well before the frame changes.
 *
 * So write, read back, and rewrite until the frame sticks. A window that
 * settles slightly larger than the target is asked for less until it fits (see
 * gf_grow_shrink).
 *
 * Inputs:
 *   ax     — window element with the placement messaging timeout already
 *            applied (see gf_restore_for_placement); must not be NULL
 *   target — desired frame in AX coordinates
 *   fit_height — YES if the window must not end up taller than the target; NO
 *            to accept the app's own rounding. The width always has to fit
 *   label  — "App — Title" for diagnostics, may be NULL
 *
 * Output:
 *   YES once the origin sits within place_tolerance of target. NO if position
 *   is not settable or the frame never converged. Size is best-effort: a
 *   window with a fixed or clamped size still counts as placed once its origin
 *   lands and its size stops changing.
 *
 * Must not be called on the main thread: it sleeps between attempts.
 */
static BOOL
gf_place_window(AXUIElementRef ax, CGRect target, BOOL fit_height,
                const char *label)
{
    Boolean pos_settable = false;
    AXError serr = AXUIElementIsAttributeSettable(ax, kAXPositionAttribute,
                                                  &pos_settable);
    if (serr != kAXErrorSuccess || !pos_settable) {
        fprintf(stderr,
            "go_fish place: skipping \"%s\" — position not settable (err=%d settable=%d)\n",
            label ?: "", (int)serr, (int)pos_settable);
        return NO;
    }
    Boolean sz_settable = false;
    AXError szerr = AXUIElementIsAttributeSettable(ax, kAXSizeAttribute,
                                                   &sz_settable);
    if (szerr != kAXErrorSuccess || !sz_settable) {
        fprintf(stderr,
            "go_fish place: size not settable for \"%s\" (err=%d settable=%d)\n",
            label ?: "", (int)szerr, (int)sz_settable);
    }

    CGSize last_size = CGSizeMake(-1.0, -1.0);
    CGSize shrink = CGSizeZero;
    for (int attempt = 0; attempt < place_attempts; attempt++) {
        /* Size first: shrinking before the move keeps an oversized window from
         * having its new position clamped back onto the screen. */
        if (sz_settable) {
            CGSize sz = CGSizeMake(target.size.width  - shrink.width,
                                   target.size.height - shrink.height);
            AXValueRef v = AXValueCreate(kAXValueCGSizeType, &sz);
            if (v) {
                AXUIElementSetAttributeValue(ax, kAXSizeAttribute, v);
                CFRelease(v);
            }
        }
        CGPoint pt = target.origin;
        AXValueRef pv = AXValueCreate(kAXValueCGPointType, &pt);
        if (!pv) return NO;
        AXError perr = AXUIElementSetAttributeValue(ax, kAXPositionAttribute, pv);
        CFRelease(pv);
        if (perr != kAXErrorSuccess) {
            fprintf(stderr,
                "go_fish place: failed to move \"%s\" — AXError=%d\n",
                label ?: "", (int)perr);
            return NO;
        }

        CGRect now;
        if (gf_read_frame(ax, &now)) {
            BOOL origin_ok =
                fabs(now.origin.x - target.origin.x) <= place_tolerance &&
                fabs(now.origin.y - target.origin.y) <= place_tolerance;
            BOOL on_target =
                fabs(now.size.width  - target.size.width)  <= place_tolerance &&
                fabs(now.size.height - target.size.height) <= place_tolerance;
            BOOL settled =
                fabs(now.size.width  - last_size.width)  <= place_tolerance &&
                fabs(now.size.height - last_size.height) <= place_tolerance;
            /* Only a settled size says how the app rounds; before that the
             * window may still be at its old frame. */
            CGSize next = shrink;
            if (sz_settable && (on_target || settled)) {
                next.width  = gf_grow_shrink(shrink.width,  now.size.width,
                                             target.size.width);
                if (fit_height) {
                    next.height = gf_grow_shrink(shrink.height, now.size.height,
                                                 target.size.height);
                }
            }
            /* The app has the final say on size: a fixed-size window, or one
             * whose minimum exceeds our target, reports the same wrong size
             * every attempt. Once asking for less is no use either, take it
             * as final. */
            if (origin_ok && (on_target || settled) &&
                CGSizeEqualToSize(next, shrink)) return YES;
            shrink = next;
            last_size = now.size;
        }
        usleep(place_settle_us * (attempt + 1));
    }

    fprintf(stderr,
        "go_fish place: \"%s\" never settled at %.0f,%.0f %.0fx%.0f\n",
        label ?: "", target.origin.x, target.origin.y,
        target.size.width, target.size.height);
    return NO;
}

/*
 * gf_release_place_item — release what one placement entry owns.
 *
 * Inputs:
 *   it — the entry, must not be NULL; its contents are invalid afterwards
 */
static void
gf_release_place_item(gf_place_item_t *it)
{
    if (it->ax) CFRelease(it->ax);
    free(it->label);
}

/*
 * gf_free_place_items — release a placement list and everything it owns.
 *
 * Inputs:
 *   items — list to free, may be NULL
 *   count — number of entries
 */
static void
gf_free_place_items(gf_place_item_t *items, int count)
{
    if (!items) return;
    for (int i = 0; i < count; i++) {
        gf_release_place_item(&items[i]);
    }
    free(items);
}

/*
 * gf_append_place_item — add one enumerated window to a placement list.
 *
 * Inputs:
 *   items  — list with room for at least *count + 1 entries
 *   count  — current length, incremented on success
 *   w      — the enumeration entry to copy from (its ax_ref is retained and its
 *            strings are duplicated, so w can be freed straight afterwards)
 *   hidden — 1 if w's app was hidden; the placement worker unhides it first
 */
static void
gf_append_place_item(gf_place_item_t *items, int *count,
                     const gf_window_t *w, int hidden)
{
    gf_place_item_t *it = &items[*count];
    it->ax        = (AXUIElementRef)CFRetain((CFTypeRef)w->ax_ref);
    it->pid       = (pid_t)w->pid;
    it->wid       = (CGWindowID)w->window_id;
    it->minimized = w->minimized;
    it->hidden    = hidden;
    it->label     = NULL;
    asprintf(&it->label, "%s — %s", w->app_name ?: "", w->title ?: "");
    (*count)++;
}

/*
 * gf_restore_for_placement — bring every listed window back on screen, so that
 * geometry written to it afterwards sticks.
 *
 * Inputs:
 *   items — placement list, must not be NULL
 *   count — number of entries
 *
 * Must not be called on the main thread: it sleeps.
 */
static void
gf_restore_for_placement(gf_place_item_t *items, int count)
{
    for (int i = 0; i < count; i++) {
        AXUIElementRef ax = items[i].ax;
        AXUIElementSetMessagingTimeout(ax, ax_place_timeout);
        gf_mute_mru();

        /* Unhide first: a hidden app's windows are off screen, and
         * un-minimizing one of them unhides the app as a side effect. Cheap to
         * repeat per window: it returns at once once visible. */
        if (items[i].hidden) {
            gf_unhide_app_and_wait(items[i].pid, place_transition_us);
        }
        /* Ask again whether it is minimized: restoring one tab restores its
         * whole group, and writing to another tab of that group afterwards
         * would switch the window over to it. */
        if (items[i].minimized && gf_bool_attr(ax, kAXMinimizedAttribute)) {
            gf_set_bool_attr_and_wait(ax, kAXMinimizedAttribute, NO,
                                      place_transition_us);
        }
        /* Best effort: not every app exposes AXFullScreen. */
        if (gf_bool_attr(ax, CFSTR("AXFullScreen"))) {
            gf_set_bool_attr_and_wait(ax, CFSTR("AXFullScreen"), NO,
                                      place_transition_us);
        }
    }
}

/*
 * gf_app_lists_window — whether an app still reports a window as one of its own.
 *
 * Apps leave background tabs out of this list, except while minimized.
 *
 * Inputs:
 *   it — the window to look for, must not be NULL
 *
 * Output:
 *   NO only if the app answered with a list that lacks the window.
 */
static BOOL
gf_app_lists_window(const gf_place_item_t *it)
{
    AXUIElementRef app = AXUIElementCreateApplication(it->pid);
    if (!app) return YES;
    AXUIElementSetMessagingTimeout(app, ax_place_timeout);
    CFTypeRef wins = NULL;
    BOOL listed = YES;
    if (AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, &wins) ==
            kAXErrorSuccess && wins) {
        if (CFGetTypeID(wins) == CFArrayGetTypeID()) {
            CFArrayRef list = (CFArrayRef)wins;
            listed = CFArrayContainsValue(list,
                CFRangeMake(0, CFArrayGetCount(list)), it->ax);
        }
        CFRelease(wins);
    }
    CFRelease(app);
    return listed;
}

/*
 * gf_drop_background_tabs — remove entries that are tabs behind another tab.
 *
 * A minimized window with tabs is enumerated once per tab, each looking like a
 * window of its own. Only once it is restored do the background tabs give
 * themselves away: they are not on screen and their app stops listing them.
 * Left in, each one would be given a place of its own in the arrangement that
 * nothing ever fills.
 *
 * Inputs:
 *   items — placement list, already restored; dropped entries are released and
 *           the rest keep their order
 *   count — number of entries
 *
 * Output:
 *   The number of entries left.
 *
 * Must not be called on the main thread: it sleeps while restored windows are
 * still on their way to the screen.
 */
static int
gf_drop_background_tabs(gf_place_item_t *items, int count)
{
    const useconds_t step_us = 50 * 1000;
    NSDictionary<NSNumber *, NSNumber *> *on_screen = nil;
    for (useconds_t waited = 0; ; waited += step_us) {
        gf_on_screen_windows(&on_screen);
        BOOL settled = YES;
        for (int i = 0; i < count && settled; i++) {
            settled = on_screen[@(items[i].wid)] || !gf_app_lists_window(&items[i]);
        }
        if (settled || waited >= place_transition_us) break;
        usleep(step_us);
    }

    int kept = 0;
    for (int i = 0; i < count; i++) {
        if (on_screen[@(items[i].wid)] || gf_app_lists_window(&items[i])) {
            items[kept++] = items[i];
        } else {
            gf_release_place_item(&items[i]);
        }
    }
    return kept;
}

/*
 * gf_place_cascade — lay windows out as a staircase.
 *
 * Inputs:
 *   items — placement list in back-to-front order, already restored
 *   count — number of entries
 *   g     — staircase parameters, must not be NULL
 *
 * Output:
 *   The number of windows that landed. Only those take up a step, so windows
 *   we failed to place don't leave gaps in the staircase.
 *
 * Must not be called on the main thread: it sleeps.
 */
static int
gf_place_cascade(gf_place_item_t *items, int count,
                 const gf_cascade_geom_t *g)
{
    int placed = 0;
    for (int i = 0; i < count; i++) {
        gf_mute_mru();
        if (gf_place_window(items[i].ax, gf_cascade_rect(g, placed), YES,
                            items[i].label)) {
            placed++;
        }
    }
    return placed;
}

/*
 * gf_place_tiles — lay windows out as a grid filling an area.
 *
 * Rows are laid from the bottom up. Each row but the top one takes the height
 * its windows round to, larger or smaller than an equal share, and sits
 * directly on the row beneath; the top row gets what is left. Fitting every
 * row to an equal share instead would waste most of a text line under each row
 * of Terminal windows. A last row with fewer windows stretches them to fill
 * the width.
 *
 * Inputs:
 *   items — placement list, already restored, least to most recently used;
 *           the most recent window takes the top-left tile
 *   count — number of entries, must be > 0
 *   area  — area to tile, from gf_target_area
 *
 * Output:
 *   The number of windows that landed. One that fails to settle leaves its
 *   tile empty rather than shifting the others.
 *
 * Must not be called on the main thread: it sleeps.
 */
static int
gf_place_tiles(gf_place_item_t *items, int count, CGRect area)
{
    int cols = gf_tile_columns(area, count);
    int rows = (count + cols - 1) / cols;
    CGFloat bottom = CGRectGetMaxY(area);
    int placed = 0;

    for (int row = rows - 1; row >= 0; row--) {
        int first  = row * cols;
        int in_row = MIN(cols, count - first);
        CGFloat share = floor((bottom - area.origin.y) / (row + 1));
        CGFloat row_h = share;

        /* Two passes: the first finds the height the row's windows round to,
         * the second moves them to where a row of that height belongs. The top
         * row has a fixed height to fit, so it needs only the second. */
        for (int pass = row > 0 ? 0 : 1; pass < 2; pass++) {
            CGFloat tallest = 0;
            for (int col = 0; col < in_row; col++) {
                gf_place_item_t *it = &items[count - 1 - (first + col)];
                /* Round the shared edges rather than the widths, so neighbours
                 * touch and the last column reaches the edge of the area. */
                CGFloat x0 = round(area.size.width * col       / in_row);
                CGFloat x1 = round(area.size.width * (col + 1) / in_row);
                CGRect target = CGRectMake(area.origin.x + x0, bottom - row_h,
                                           x1 - x0, row_h);
                gf_mute_mru();
                BOOL landed = gf_place_window(it->ax, target, pass == 1,
                                              it->label);
                if (pass == 1) {
                    placed += landed ? 1 : 0;
                    continue;
                }
                /* A height far from the share is a size limit, not rounding,
                 * and must not set the height of the whole row. */
                CGRect now;
                if (landed && gf_read_frame(it->ax, &now) &&
                    fabs(now.size.height - share) <= place_max_rounding) {
                    tallest = MAX(tallest, now.size.height);
                }
            }
            if (pass == 0 && tallest > 0) row_h = tallest;
        }
        bottom -= row_h;
    }
    return placed;
}

/*
 * gf_run_placement — arrange a prepared list of windows off the main thread.
 *
 * Inputs:
 *   items      — placement list in back-to-front order, must not be NULL
 *   count      — number of entries, must be > 0
 *   place      — lays out the `total` windows left once background tabs are
 *                dropped and returns how many landed; called off the main
 *                thread
 *   completion — run on the main thread once every window has been placed,
 *                with the list and its new length; takes ownership of items
 *                and must free it (normally via
 *                gf_free_place_items, or gf_restore_z_order which ends by calling
 *                it)
 *
 * Output:
 *   None. Returns immediately; the work runs on gf_place_queue.
 */
static void
gf_run_placement(gf_place_item_t *items, int count,
                 int (^place)(gf_place_item_t *list, int total),
                 void (^completion)(gf_place_item_t *, int))
{
    dispatch_async(gf_place_queue(), ^{
        @autoreleasepool {
            /* Everything is restored before anything is placed: the size of a
             * tile depends on how many real windows there turn out to be. */
            gf_restore_for_placement(items, count);
            int total = gf_drop_background_tabs(items, count);

            int placed = place(items, total);
            fprintf(stderr, "go_fish place: placed %d of %d\n", placed, total);

            dispatch_async(dispatch_get_main_queue(), ^{
                completion(items, total);
            });
        }
    });
}

/*
 * gf_wait_for_frontmost — block until pid owns the active app.
 *
 * Inputs:
 *   pid       — process expected to be frontmost
 *   timeout_us — give up after this long and let the caller proceed anyway
 *
 * Output:
 *   YES if pid became frontmost, NO on timeout.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL
gf_wait_for_frontmost(pid_t pid, useconds_t timeout_us)
{
    const useconds_t step_us = 25 * 1000;
    for (useconds_t waited = 0; waited <= timeout_us; waited += step_us) {
        @autoreleasepool {
            NSRunningApplication *front =
                [NSWorkspace sharedWorkspace].frontmostApplication;
            if (front && front.processIdentifier == pid) return YES;
        }
        usleep(step_us);
    }
    return NO;
}

/*
 * gf_z_order_correct — check the live window stack against the intended order.
 *
 * Reads the WindowServer's own front-to-back list rather than trusting that
 * our raises took effect, and confirms that our windows are encountered in
 * descending items[] order (items[] is back-to-front). Only the relative order
 * of our own windows is checked: other apps' windows may be interleaved, and a
 * window of ours that is missing from the live stack — one that never came
 * back from minimized, say — is skipped rather than failed, so an unplaceable
 * window can't make the sweep re-run forever.
 *
 * Inputs:
 *   items — placement list in back-to-front order, must not be NULL
 *   count — number of entries
 *
 * Output:
 *   YES if the order holds, or if the stack could not be read (in which case
 *   there is nothing to act on).
 */
static BOOL
gf_z_order_correct(gf_place_item_t *items, int count)
{
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (!list) return YES;

    int prev = count;                       /* last index seen, front to back */
    BOOL ok = YES;
    CFIndex n = CFArrayGetCount(list);
    for (CFIndex i = 0; i < n && ok; i++) {
        NSDictionary *info =
            (__bridge NSDictionary *)CFArrayGetValueAtIndex(list, i);
        if ([info[(id)kCGWindowLayer] intValue] != 0) continue;
        CGWindowID wid = (CGWindowID)[info[(id)kCGWindowNumber] intValue];

        for (int k = 0; k < count; k++) {
            if (!items[k].wid || items[k].wid != wid) continue;
            if (k >= prev) ok = NO;         /* rose above a window it sits under */
            prev = k;
            break;
        }
    }
    CFRelease(list);
    return ok;
}

/*
 * gf_restore_z_order — re-stack the placed windows back-to-front so the cascade
 * ends with the original frontmost window on top.
 *
 * Un-minimizing, leaving full screen, and (on some apps) the position write
 * itself raise a window in the global z-stack, so the original order does not
 * survive the placement pass.
 *
 * Activation is the subtle part, and it must be kept strictly away from the
 * sweep. Activating an app raises *every* window that app owns above every
 * other app's, as a block. An activation that lands in the middle of the sweep
 * therefore hoists windows we already stacked near the bottom up to join their
 * siblings — measured: with the activation 120ms before the sweep, Firefox's
 * four windows came out contiguous at the top and the one that belonged
 * second-from-bottom sat four slots too high, while every other app was
 * correctly interleaved. Activation is asynchronous and Firefox took longer
 * than the head start it was given.
 *
 * So the owning app is activated once, before placement even starts (see
 * gf_cascade_all), which buys the whole placement pass as slack; this function
 * additionally waits for it to actually be frontmost before touching anything.
 * The stack is then built with kAXRaiseAction alone, which orders a window
 * globally without activating its app.
 *
 * Per step, the target window is nominated as the app's main window BEFORE the
 * raise: kAXRaiseAction is unreliable on Electron/Chromium (it raises whatever
 * the app already considers main, not the element passed), and
 * kAXMainAttribute pins it explicitly.
 *
 * Inputs:
 *   items — placement list in back-to-front order; ownership is taken and the
 *           list is freed once the sweep finishes
 *   count — number of entries
 *
 * Must be called on the main thread.
 */
static void
gf_restore_z_order(gf_place_item_t *items, int count)
{
    if (count <= 0) { gf_free_place_items(items, count); return; }

    dispatch_async(gf_place_queue(), ^{
        gf_wait_for_frontmost(items[count - 1].pid, raise_activate_us);

        /* Sweep, verify, re-sweep. An app that re-orders its own windows on
         * its run loop can still land a group raise just after we passed it,
         * and the only way to know is to read the stack back. */
        for (int pass = 0; pass < raise_passes; pass++) {
            for (int i = 0; i < count; i++) {
                @autoreleasepool {
                    gf_mute_mru();
                    AXUIElementSetAttributeValue(items[i].ax, kAXMainAttribute,
                                                 kCFBooleanTrue);
                    AXUIElementPerformAction(items[i].ax, kAXRaiseAction);
                }
                /* Pace the raises: WindowServer applies them in call order,
                 * but back-to-back raises leave apps that re-order on their
                 * own run loop racing our next one. */
                usleep(raise_step_us);
            }
            if (gf_z_order_correct(items, count)) break;
            fprintf(stderr, "go_fish place: z-order wrong after pass %d, "
                            "re-stacking\n", pass + 1);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            gf_free_place_items(items, count);
        });
    });
}

/*
 * gf_hidden_pids — pids of every regular app currently hidden (Cmd-H).
 *
 * A hidden app's windows read back as not-minimized and are absent from the
 * WindowServer's on-screen list, so the enumeration snapshot cannot tell them
 * apart from a window parked on another Space. Asking NSWorkspace separates
 * the two.
 *
 * Output:
 *   Autoreleased set of boxed pid_t. Must be called on the main thread.
 */
static NSSet<NSNumber *> *
gf_hidden_pids(void)
{
    NSMutableSet<NSNumber *> *out = [NSMutableSet set];
    for (NSRunningApplication *a in [NSWorkspace sharedWorkspace].runningApplications)
        if (a.hidden) [out addObject:@((int)a.processIdentifier)];
    return out;
}

/*
 * gf_hoist_app — move every entry belonging to pid to the end of the list,
 * keeping relative order within both the moved and the unmoved entries.
 *
 * items is back-to-front, so the end of the list is the top of the staircase.
 * See gf_cascade_all for why the destination app has to sit there as one block.
 *
 * Inputs:
 *   items — placement list, must not be NULL
 *   count — number of entries
 *   pid   — the app to hoist
 */
static void
gf_hoist_app(gf_place_item_t *items, int count, pid_t pid)
{
    gf_place_item_t *tmp =
        (gf_place_item_t *)malloc((size_t)count * sizeof(gf_place_item_t));
    if (!tmp) return;
    int k = 0;
    for (int i = 0; i < count; i++) if (items[i].pid != pid) tmp[k++] = items[i];
    for (int i = 0; i < count; i++) if (items[i].pid == pid) tmp[k++] = items[i];
    memcpy(items, tmp, (size_t)count * sizeof(gf_place_item_t));
    free(tmp);
}

void
gf_cascade_all(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *w = gf_enumerate_windows(&n, 0);
            if (!w) return;
            gf_mute_mru();
            /* Front-to-back, so the staircase can be walked in reverse below. */
            qsort(w, n, sizeof(gf_window_t), gf_cmp_z_order);

            gf_cascade_geom_t g = gf_cascade_geometry(gf_target_area());
            NSSet<NSNumber *> *hidden = gf_hidden_pids();

            /* Build the list back-to-front: the backmost window gets step 0
             * (NW corner) and each more-front window steps down-right, so the
             * frontmost is processed last and ends up on top. */
            gf_place_item_t *items =
                (gf_place_item_t *)calloc((size_t)n, sizeof(gf_place_item_t));
            int count = 0;
            for (int i = n - 1; i >= 0; i--) {
                if (!w[i].ax_ref) continue;
                int isHidden = [hidden containsObject:@(w[i].pid)] ? 1 : 0;
                /* Neither on the current screen, nor minimized, nor hidden:
                 * background tabs (same-frame NSWindow behind the frontmost
                 * tab) and windows on other Spaces both land here. A hidden
                 * app's windows look identical from the snapshot, which is why
                 * NSWorkspace is consulted rather than the snapshot alone —
                 * they are cascaded, and the placement worker unhides the app. */
                if (!w[i].minimized && !w[i].on_screen && !isHidden) continue;
                gf_append_place_item(items, &count, &w[i], isHidden);
            }

            for (int i = 0; i < n; i++) {
                free(w[i].title);
                free(w[i].app_name);
                if (w[i].ax_ref) gf_release(w[i].ax_ref);
            }
            free(w);

            if (count == 0) { free(items); return; }

            /* Give the destination app the top of the staircase, as one
             * contiguous block, rather than letting its windows interleave
             * with everyone else's in MRU order.
             *
             * This is forced by how macOS orders windows, not by taste.
             * kAXRaiseAction cannot lift a background app's window above the
             * *active* app's front window: measured with Notes active and one
             * of its windows raised to position 0, raising a MacVim window
             * reached position 1 and no further, while the same pair with a
             * third app active interleaved normally. So every window of the
             * destination app that sits mid-staircase becomes a ceiling that
             * the windows meant to cover it can never get past, and the
             * re-stack in gf_restore_z_order burns all its passes failing to fix
             * an arrangement macOS will not produce. With the destination app
             * as the top block the ceiling is exactly where the cascade wants
             * it, and every other app orders freely underneath. */
            gf_hoist_app(items, count, items[count - 1].pid);

            /* Activate the app that will end up on top now, before any
             * placement. Activation raises all of that app's windows as a
             * block and is asynchronous, so it has to be given room to land
             * well clear of the restack — see gf_restore_z_order. */
            NSRunningApplication *front = [NSRunningApplication
                runningApplicationWithProcessIdentifier:items[count - 1].pid];
            [front activateWithOptions:NSApplicationActivateIgnoringOtherApps];

            gf_run_placement(items, count, ^int(gf_place_item_t *list, int total) {
                return gf_place_cascade(list, total, &g);
            }, ^(gf_place_item_t *it, int c) {
                gf_restore_z_order(it, c);
            });
        }
    });
}

/*
 * Minimize all windows except pid's, then cascade or tile pid's windows and
 * activate the app. Called from gf_on_focus when the user clicks ⧉ or ⊞ in the
 * grid. Windows of pid's on other Spaces are left where they are.
 */
void
gf_focus_app(int pid, gf_arrange_t arrange)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *all = gf_enumerate_windows(&n, 0);
            CGRect area = gf_target_area();

            gf_place_item_t *items = NULL;
            int count = 0;
            if (all) {
                /* Frontmost or most recent first; the list below reverses it. */
                qsort(all, n, sizeof(gf_window_t),
                      arrange == GF_ARRANGE_TILE ? gf_cmp_recency : gf_cmp_z_order);

                /* Minimize every window NOT belonging to pid. */
                for (int i = 0; i < n; i++) {
                    if (all[i].pid == pid || all[i].minimized || !all[i].ax_ref)
                        continue;
                    gf_mute_mru();
                    AXUIElementSetAttributeValue((AXUIElementRef)all[i].ax_ref,
                        kAXMinimizedAttribute, kCFBooleanTrue);
                }

                /* List pid's windows back-to-front so the frontmost window is
                 * placed last and remains visually on top. */
                items = (gf_place_item_t *)calloc((size_t)n,
                                                  sizeof(gf_place_item_t));
                int isHidden = [gf_hidden_pids() containsObject:@(pid)] ? 1 : 0;
                for (int i = n - 1; i >= 0; i--) {
                    if (all[i].pid != pid || !all[i].ax_ref) continue;
                    if (!all[i].minimized && !all[i].on_screen && !isHidden)
                        continue;
                    gf_append_place_item(items, &count, &all[i], isHidden);
                }

                for (int i = 0; i < n; i++) {
                    free(all[i].title);
                    free(all[i].app_name);
                    if (all[i].ax_ref) gf_release(all[i].ax_ref);
                }
                free(all);
            }

            /* Activate the app whether or not there was anything to arrange. */
            void (^activate)(void) = ^{
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:(pid_t)pid];
                [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            };

            if (count == 0) { free(items); activate(); return; }
            gf_cascade_geom_t g = gf_cascade_geometry(area);
            gf_run_placement(items, count, ^int(gf_place_item_t *list, int total) {
                return arrange == GF_ARRANGE_TILE
                    ? gf_place_tiles(list, total, area)
                    : gf_place_cascade(list, total, &g);
            }, ^(gf_place_item_t *it, int c) {
                gf_free_place_items(it, c);
                activate();
            });
        }
    });
}
