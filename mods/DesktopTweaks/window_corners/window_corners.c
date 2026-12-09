/*
 * window_corners — Ammonia tweak that gives every rounded macOS window a
 * fixed corner radius.
 *
 * AppKit decides the default radius for a window in one place,
 * -[NSThemeFrame _getCachedWindowCornerRadius]: 16 for ordinary windows, 26
 * for sheets and alerts, 15 for utility panels, 20 or 26 for some toolbar
 * windows, a CoreUI measurement when Liquid Glass is off, and 0 for windows
 * that are not rounded at all (borderless windows, menus, popovers, tooltips).
 * The window's corner mask, its corner path, its shadow shape and its safe-area
 * corner insets are all derived from that one answer. This tweak replaces the
 * method so that every window AppKit would round gets WINDOW_CORNER_RADIUS
 * instead, and every window AppKit would not round stays as it is.
 *
 * The method caches its result in the ivar _cachedCornerRadius, and AppKit's
 * change detection (-[NSThemeFrame windowCornerMaskChanged]) compares the
 * cached value with a fresh call. The replacement writes the fixed radius into
 * that cache so the two always agree and no extra mask rebuilds are triggered.
 * Full-screen windows are unaffected: -[NSThemeFrame _cornerRadius] returns 0
 * for them before it ever consults the cache.
 *
 * There are no observers, timers, window sweeps or per-window state. The hook
 * runs only when AppKit itself asks for the radius, does one call to the
 * original implementation, one comparison and one store, and returns.
 */
#include <CoreGraphics/CoreGraphics.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stddef.h>
#include <string.h>
#include <syslog.h>

#ifndef WINDOW_CORNER_RADIUS
#error "WINDOW_CORNER_RADIUS is not defined; build with the Makefile, which passes RADIUS"
#endif

typedef CGFloat (*radius_method_fn)(id self, SEL cmd);

static radius_method_fn stock_radius;
static ptrdiff_t cached_radius_offset;

/*
 * radius_hook — replacement for -[NSThemeFrame _getCachedWindowCornerRadius].
 *
 * Inputs:
 *   self — the NSThemeFrame whose window radius is being asked for
 *   cmd  — the selector being invoked
 *
 * Output:
 *   WINDOW_CORNER_RADIUS when AppKit's own answer is positive (a window it
 *   rounds), otherwise AppKit's answer unchanged (a window it does not round).
 *   Also stores the returned value in the frame's radius cache.
 */
static CGFloat
radius_hook(id self, SEL cmd)
{
    CGFloat stock = stock_radius(self, cmd);
    CGFloat *cache = (CGFloat *)((char *)self + cached_radius_offset);

    if (stock <= 0.0) {
        return stock;
    }
    *cache = WINDOW_CORNER_RADIUS;
    return WINDOW_CORNER_RADIUS;
}

/*
 * window_corners_init — library constructor; installs the hook.
 *
 * Inputs:  none
 * Output:  none; logs one line to syslog and leaves the process untouched if
 *          AppKit's private radius method or its cache ivar is not present.
 */
__attribute__((constructor)) static void
window_corners_init(void)
{
    Class theme_frame = objc_getClass("NSThemeFrame");
    Method target = NULL;
    Ivar cache = NULL;

    if (theme_frame != NULL) {
        target = class_getInstanceMethod(theme_frame, sel_registerName("_getCachedWindowCornerRadius"));
        cache = class_getInstanceVariable(theme_frame, "_cachedCornerRadius");
    }
    if (target == NULL || cache == NULL || strcmp(ivar_getTypeEncoding(cache), "d") != 0) {
        syslog(LOG_ERR, "window_corners: NSThemeFrame corner-radius internals not found; not hooking");
        return;
    }

    cached_radius_offset = ivar_getOffset(cache);
    stock_radius = (radius_method_fn)method_setImplementation(target, (IMP)radius_hook);
}
