/* panel.m — the grid's window: its entries, showing it, updating it, hiding it. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "hotkeys.h"
#import "overrides.h"
#import "panel.h"
#import "panel_view.h"
#import "prefs.h"
#import "thumbs.h"

#include <stdlib.h>
#include <string.h>

atomic_int        g_active = 0;          /* 1 when panel is up. */

/*
 * Monotonic token identifying the newest panel-show request. gf_show_panel
 * defers the actual show by the quick-switch delay, so a teardown — or a
 * second hotkey press — can land in between. Without this, that deferred
 * block orders the panel back on screen after the switcher has already closed
 * it, leaving g_active=1 while the switcher's g_sw_open is false: a grid that
 * ignores Escape, clicks and commits, because every switcher entry point
 * early-returns when it believes nothing is open. g_quick_switch does not cover
 * this — it is a single global flag, consumed by whichever deferred block
 * runs first, so a second show in flight finds it clear and proceeds.
 * Bumped by gf_show_panel and gf_hide_panel; a deferred show bails unless its
 * token is still the current one.
 */
static atomic_ullong     g_show_token = 0;

static NSPanel *g_panel        = nil;
gf_panel_view    *g_panel_view = nil;

static void
ensure_panel(void)
{
    if (g_panel) return;
    /* Placeholder size; gf_show_panel resizes the panel to fit the entry count
     * on every activation. */
    NSRect r = NSMakeRect(0, 0, 600, 400);
    g_panel = [[NSPanel alloc] initWithContentRect:r
                                         styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                           backing:NSBackingStoreBuffered
                                             defer:NO];
    g_panel.level = NSPopUpMenuWindowLevel;
    g_panel.opaque = NO;
    g_panel.backgroundColor = [NSColor clearColor];
    g_panel.hasShadow = YES;
    g_panel.hidesOnDeactivate = NO;
    g_panel.releasedWhenClosed = NO;
    /* Discard the window-server backing store when off-screen. The panel is
     * shown briefly and idle most of the time; reclaiming a ~10 MB retina
     * backing store between activations is worth the few-ms recreate cost. */
    g_panel.oneShot = YES;
    g_panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces
                               | NSWindowCollectionBehaviorFullScreenAuxiliary
                               | NSWindowCollectionBehaviorStationary
                               | NSWindowCollectionBehaviorIgnoresCycle;
    [g_panel.contentView setWantsLayer:YES];
    g_panel_view = [[gf_panel_view alloc] initWithFrame:[g_panel.contentView bounds]];
    g_panel_view.hover_button = GF_BUTTON_NONE;
    g_panel_view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [g_panel.contentView addSubview:g_panel_view];
}

/* Builder state. */
typedef struct {
    char         *title;
    char         *app_name;
    void         *ax_ref;       /* not retained here (the switcher owns it); NULL if unresponsive */
    unsigned int  window_id;
    int           minimized;
    int           pid;
    int           unresponsive;
    int           windowless;
    int           parent;
} gf_pe_t;
typedef struct {
    gf_pe_t *entries;
    int      count;
} gf_pd_t;

void *
gf_new_panel_data(int count)
{
    gf_pd_t *d = calloc(1, sizeof(gf_pd_t));
    d->entries = calloc(count > 0 ? count : 1, sizeof(gf_pe_t));
    d->count = count;
    return d;
}

void
gf_set_panel_entry(void *data, int idx,
                   const char *title, const char *app_name,
                   void *ax_ref, unsigned int window_id,
                   int minimized, int pid, int unresponsive, int windowless,
                   int parent)
{
    gf_pd_t *d = (gf_pd_t *)data;
    d->entries[idx].title        = strdup(title ?: "");
    d->entries[idx].app_name     = strdup(app_name ?: "");
    d->entries[idx].ax_ref       = ax_ref;
    d->entries[idx].window_id    = window_id;
    d->entries[idx].minimized    = minimized;
    d->entries[idx].pid          = pid;
    d->entries[idx].unresponsive = unresponsive;
    d->entries[idx].windowless   = windowless;
    d->entries[idx].parent       = parent;
}

static void
free_panel_data(gf_pd_t *d)
{
    if (!d) return;
    for (int i = 0; i < d->count; i++) {
        free(d->entries[i].title);
        free(d->entries[i].app_name);
    }
    free(d->entries);
    free(d);
}

/*
 * Main-thread only. Build gf_entry objects from panel data, populating thumbs
 * from the cache when present and falling back to the app icon otherwise.
 */
static NSArray<gf_entry *> *
gf_build_entries(gf_pd_t *d)
{
    NSMutableArray<gf_entry *> *items = [NSMutableArray arrayWithCapacity:d->count];
    /* One icon lookup per app, not per window: this runs while the user waits
     * for the grid. */
    NSMutableDictionary<NSNumber *, NSImage *> *icons = [NSMutableDictionary dictionary];
    for (int i = 0; i < d->count; i++) {
        gf_pe_t *e = &d->entries[i];
        gf_entry *ge = [gf_entry new];
        ge.title        = [NSString stringWithUTF8String:e->title];
        ge.app_name     = [NSString stringWithUTF8String:e->app_name];
        ge.window_id    = e->window_id;
        ge.pid          = e->pid;
        ge.minimized    = e->minimized != 0;
        ge.unresponsive = e->unresponsive != 0;
        ge.windowless   = e->windowless != 0;
        ge.parent       = e->parent != 0;

        NSImage *icon = icons[@(e->pid)];
        if (!icon) {
            icon = [NSRunningApplication
                runningApplicationWithProcessIdentifier:(pid_t)e->pid].icon;
            if (icon) icons[@(e->pid)] = icon;
        }
        ge.app_icon = icon;

        NSImage *cached = nil;
        if (!ge.minimized && e->window_id != 0) {
            cached = g_thumb_cache[@(e->window_id)];
        }
        if (cached) {
            ge.image      = cached;
            ge.thumb_loaded = YES;
            NSNumber *key = @(e->window_id);
            [g_thumb_lru removeObject:key];
            [g_thumb_lru addObject:key];
        } else {
            ge.image = icon;
        }
        gf_apply_override(ge);
        [items addObject:ge];
    }
    return items;
}

/*
 * Minimum wait before ordering the panel front, even when the quick-switch
 * window has already fully elapsed. The panel must never be shown in the same
 * run-loop turn as a modifier-up the release poll hasn't sampled yet (it samples
 * every 10 ms): the grid would flash on a tap-and-release.
 * A drain floor, not a user preference — hence separate from g_quick_switch_delay_ms.
 */
static const int show_drain_floor_ms = 16;

/*
 * gf_show_delay_ms — remaining quick-switch wait owed before drawing the grid.
 *
 * The quick-switch window is defined from the hotkey *press*:
 * gf_on_switch_hotkey stamps g_hotkey_press_ns, and gf_on_modifier_released
 * measures the release against that same instant. Window enumeration runs between the press
 * and this call, so waiting the full delay here would stack it on top of time
 * the window has already absorbed. Charge the elapsed time against the budget
 * instead, so the grid appears one delay after the press rather than one delay
 * after enumeration finishes.
 *
 * Output:
 *   milliseconds to wait. Never below the drain floor, except when the user's
 *   configured delay is itself shorter — their preference wins over the floor.
 */
static int
gf_show_delay_ms(void)
{
    int budget = atomic_load(&g_quick_switch_delay_ms);
    int floor_ms = budget < show_drain_floor_ms ? budget : show_drain_floor_ms;
    uint64_t pressed = atomic_load(&g_hotkey_press_ns);
    /* No pending press: a menu-driven show. Nothing to charge, nothing to race. */
    if (pressed == 0) return floor_ms;
    int elapsed = (int)((gf_now_ns() - pressed) / NSEC_PER_MSEC);
    int remaining = budget - elapsed;
    return remaining > floor_ms ? remaining : floor_ms;
}

void
gf_show_panel(void *data, int selected)
{
    gf_pd_t *d = (gf_pd_t *)data;
    uint64_t token = atomic_fetch_add(&g_show_token, 1) + 1;
    /* Delay before showing the panel so the release poll has time to see a
     * modifier-up before we commit to drawing the grid. This is the
     * "quick-switch window": if the user releases the hotkey modifier within
     * this period, g_quick_switch is set to 1 and the block below bails out
     * instead of showing the panel, so a quick tap never flashes the grid. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                (int64_t)gf_show_delay_ms() * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        /* Superseded while we waited: the switcher tore this activation down,
         * or a newer hotkey press scheduled its own show. Either way, showing
         * now would strand a panel the switcher no longer tracks. */
        if (atomic_load(&g_show_token) != token) {
            free_panel_data(d);
            return;
        }
        /* Quick-switch: hotkey released before panel opened. Skip the grid;
         * gf_on_commit is already queued and will activate the window. */
        if (atomic_load(&g_quick_switch)) {
            atomic_store(&g_quick_switch, 0);
            free_panel_data(d);
            return;
        }
        @autoreleasepool {
            ensure_panel();
            /* Keep the cache alive while the panel is in use. */
            gf_cancel_thumb_purge();

            NSArray<gf_entry *> *items = gf_build_entries(d);
            g_panel_view.entries  = items;
            g_panel_view.selected = selected;

            /* Size + center on the screen under the cursor. */
            NSPoint cursor = [NSEvent mouseLocation];
            NSScreen *screen = [NSScreen mainScreen];
            for (NSScreen *s in [NSScreen screens]) {
                if (NSPointInRect(cursor, s.frame)) { screen = s; break; }
            }
            NSRect vf = screen.visibleFrame;

            /* Freeze the layout for this activation. Subsequent closes keep
             * these column/tile dimensions, so survivors stay pinned
             * up-and-left. */
            gf_layout_t L = gf_grid_layout(d->count, screen);
            g_panel_view.grid_layout = L;
            NSRect r = NSMakeRect(vf.origin.x + (vf.size.width  - L.panel.width)/2,
                                  vf.origin.y + (vf.size.height - L.panel.height)/2,
                                  L.panel.width, L.panel.height);
            [g_panel setFrame:r display:NO];

            [g_panel_view setNeedsDisplay:YES];
            [g_panel orderFrontRegardless];
            atomic_store(&g_active, 1);
            gf_set_escape_hotkeys(true);

            gf_fit_thumbs_to_screens();
            gf_fire_capture_refresh(items);
            free_panel_data(d);
        }
    });
}

/*
 * In-place entry refresh used by gf_on_close. Skips the resize/recenter so the
 * panel doesn't visually jump after each X-click, and skips capture refresh
 * because the captures fired by the initial show are still in flight.
 */
void
gf_update_panel_entries(void *data, int selected)
{
    gf_pd_t *d = (gf_pd_t *)data;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if (!g_panel_view) { free_panel_data(d); return; }
            g_panel_view.entries  = gf_build_entries(d);
            g_panel_view.selected = selected;
            [g_panel_view setNeedsDisplay:YES];
            free_panel_data(d);
        }
    });
}

void
gf_update_selection(int selected)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!g_panel_view) return;
        [g_panel_view update_selection:selected];
    });
}

void
gf_hide_panel(void)
{
    /* Invalidate any show still waiting out the quick-switch delay before it
     * can put the panel back up behind the switcher's back. */
    atomic_fetch_add(&g_show_token, 1);
    atomic_store(&g_active, 0);
    void (^hide)(void) = ^{
        if (g_panel_view) {
            /* Drop NSImage refs immediately so their CGImage bitmaps can be
             * freed; on retina screens these add up fast (~800 KB each). */
            for (gf_entry *e in g_panel_view.entries) { e.image = nil; }
            g_panel_view.entries = nil;
            g_panel_view.hover_button = GF_BUTTON_NONE;
            [g_panel_view setNeedsDisplay:YES];
        }
        if (g_panel) [g_panel orderOut:nil];
        gf_set_escape_hotkeys(false);
        /* Reclaim the thumbnail cache once the panel has stayed closed a while. */
        gf_schedule_thumb_purge();
    };
    /* When called from the main thread (e.g. a mouse-down handler) run the
     * hide immediately so the panel is gone before the cascade or focus work
     * dispatched right after us executes.  From any other thread, dispatch
     * async as before. */
    if (NSThread.isMainThread) {
        hide();
    } else {
        dispatch_async(dispatch_get_main_queue(), hide);
    }
}
