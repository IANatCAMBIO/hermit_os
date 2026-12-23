// panel.m — the grid's window: its entries, showing it, updating it, hiding it.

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

atomic_int        gActive = 0;          // 1 when panel is up.

// Monotonic token identifying the newest panel-show request. gf_showPanel
// defers the actual show by the quick-switch delay, so a teardown — or a
// second hotkey press — can land in between. Without this, that deferred
// block orders the panel back on screen after the switcher has already closed
// it, leaving gActive=1 while the switcher's gSwOpen is false: a grid that
// ignores Escape, clicks and commits, because every switcher entry point
// early-returns when it believes nothing is open. gQuickSwitch does not cover
// this — it is a single global flag, consumed by whichever deferred block
// runs first, so a second show in flight finds it clear and proceeds.
// Bumped by gf_showPanel and gf_hidePanel; a deferred show bails unless its
// token is still the current one.
static atomic_ullong     gShowToken = 0;

static NSPanel *gPanel     = nil;
GFPanelView    *gPanelView = nil;

static void ensurePanel(void) {
    if (gPanel) return;
    // Placeholder size; gf_showPanel resizes the panel to fit the entry count
    // on every activation.
    NSRect r = NSMakeRect(0, 0, 600, 400);
    gPanel = [[NSPanel alloc] initWithContentRect:r
                                        styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    gPanel.level = NSPopUpMenuWindowLevel;
    gPanel.opaque = NO;
    gPanel.backgroundColor = [NSColor clearColor];
    gPanel.hasShadow = YES;
    gPanel.hidesOnDeactivate = NO;
    gPanel.releasedWhenClosed = NO;
    // Discard the window-server backing store when off-screen. The panel is
    // shown briefly and idle most of the time; reclaiming a ~10 MB retina
    // backing store between activations is worth the few-ms recreate cost.
    gPanel.oneShot = YES;
    gPanel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces
                              | NSWindowCollectionBehaviorFullScreenAuxiliary
                              | NSWindowCollectionBehaviorStationary
                              | NSWindowCollectionBehaviorIgnoresCycle;
    [gPanel.contentView setWantsLayer:YES];
    gPanelView = [[GFPanelView alloc] initWithFrame:[gPanel.contentView bounds]];
    gPanelView.hoverButton = GF_BUTTON_NONE;
    gPanelView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [gPanel.contentView addSubview:gPanelView];
}

// Builder state.
typedef struct {
    char         *title;
    char         *appName;
    void         *axRef;       // not retained here (Go owns); NULL if unresponsive
    unsigned int  windowID;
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

void *gf_newPanelData(int count) {
    gf_pd_t *d = calloc(1, sizeof(gf_pd_t));
    d->entries = calloc(count > 0 ? count : 1, sizeof(gf_pe_t));
    d->count = count;
    return d;
}

void gf_setPanelEntry(void *data, int idx,
                      const char *title, const char *appName,
                      void *axRef, unsigned int windowID,
                      int minimized, int pid, int unresponsive, int windowless,
                      int parent) {
    gf_pd_t *d = (gf_pd_t *)data;
    d->entries[idx].title        = strdup(title ?: "");
    d->entries[idx].appName      = strdup(appName ?: "");
    d->entries[idx].axRef        = axRef;
    d->entries[idx].windowID     = windowID;
    d->entries[idx].minimized    = minimized;
    d->entries[idx].pid          = pid;
    d->entries[idx].unresponsive = unresponsive;
    d->entries[idx].windowless   = windowless;
    d->entries[idx].parent       = parent;
}

static void freePanelData(gf_pd_t *d) {
    if (!d) return;
    for (int i = 0; i < d->count; i++) {
        free(d->entries[i].title);
        free(d->entries[i].appName);
    }
    free(d->entries);
    free(d);
}

// Main-thread only. Build GFEntry objects from panel data, populating thumbs
// from the cache when present and falling back to the app icon otherwise.
static NSArray<GFEntry *> *gf_buildEntries(gf_pd_t *d) {
    NSMutableArray<GFEntry *> *items = [NSMutableArray arrayWithCapacity:d->count];
    // One icon lookup per app, not per window: this runs while the user waits
    // for the grid.
    NSMutableDictionary<NSNumber *, NSImage *> *icons = [NSMutableDictionary dictionary];
    for (int i = 0; i < d->count; i++) {
        gf_pe_t *e = &d->entries[i];
        GFEntry *ge = [GFEntry new];
        ge.title        = [NSString stringWithUTF8String:e->title];
        ge.appName      = [NSString stringWithUTF8String:e->appName];
        ge.windowID     = e->windowID;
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
        ge.appIcon = icon;

        NSImage *cached = nil;
        if (!ge.minimized && e->windowID != 0) {
            cached = gThumbCache[@(e->windowID)];
        }
        if (cached) {
            ge.image      = cached;
            ge.thumbLoaded = YES;
            NSNumber *key = @(e->windowID);
            [gThumbLRU removeObject:key];
            [gThumbLRU addObject:key];
        } else {
            ge.image = icon;
        }
        gf_applyOverride(ge);
        [items addObject:ge];
    }
    return items;
}

// Minimum wait before ordering the panel front, even when the quick-switch
// window has already fully elapsed. The panel must never be shown in the same
// run-loop turn as a modifier-up the release poll hasn't sampled yet (it samples
// every 10 ms): the grid would flash on a tap-and-release.
// A drain floor, not a user preference — hence separate from gQuickSwitchDelayMs.
static const int kShowDrainFloorMs = 16;

/*
 * gf_showDelayMs — remaining quick-switch wait owed before drawing the grid.
 *
 * The quick-switch window is defined from the hotkey *press*:
 * gf_on_switch_hotkey stamps gHotkeyPressNs, and gf_on_modifier_released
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
static int gf_showDelayMs(void) {
    int budget = atomic_load(&gQuickSwitchDelayMs);
    int floorMs = budget < kShowDrainFloorMs ? budget : kShowDrainFloorMs;
    uint64_t pressed = atomic_load(&gHotkeyPressNs);
    // No pending press: a menu-driven show. Nothing to charge, nothing to race.
    if (pressed == 0) return floorMs;
    int elapsed = (int)((gf_nowNs() - pressed) / NSEC_PER_MSEC);
    int remaining = budget - elapsed;
    return remaining > floorMs ? remaining : floorMs;
}

void gf_showPanel(void *data, int selected) {
    gf_pd_t *d = (gf_pd_t *)data;
    uint64_t token = atomic_fetch_add(&gShowToken, 1) + 1;
    // Delay before showing the panel so the release poll has time to see a
    // modifier-up before we commit to drawing the grid. This is the
    // "quick-switch window": if the user releases the hotkey modifier within
    // this period, gQuickSwitch is set to 1 and the block below bails out
    // instead of showing the panel, so a quick tap never flashes the grid.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                (int64_t)gf_showDelayMs() * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
        // Superseded while we waited: the switcher tore this activation down,
        // or a newer hotkey press scheduled its own show. Either way, showing
        // now would strand a panel the switcher no longer tracks.
        if (atomic_load(&gShowToken) != token) {
            freePanelData(d);
            return;
        }
        // Quick-switch: hotkey released before panel opened. Skip the grid;
        // gfOnCommit is already queued and will activate the window.
        if (atomic_load(&gQuickSwitch)) {
            atomic_store(&gQuickSwitch, 0);
            freePanelData(d);
            return;
        }
        @autoreleasepool {
            ensurePanel();
            // Keep the cache alive while the panel is in use.
            gf_cancelThumbPurge();

            NSArray<GFEntry *> *items = gf_buildEntries(d);
            gPanelView.entries  = items;
            gPanelView.selected = selected;

            // Size + center on the screen under the cursor.
            NSPoint cursor = [NSEvent mouseLocation];
            NSScreen *screen = [NSScreen mainScreen];
            for (NSScreen *s in [NSScreen screens]) {
                if (NSPointInRect(cursor, s.frame)) { screen = s; break; }
            }
            NSRect vf = screen.visibleFrame;

            // Freeze the layout for this activation. Subsequent closes keep
            // these column/tile dimensions, so survivors stay pinned
            // up-and-left.
            gf_layout_t L = gf_gridLayout(d->count, screen);
            gPanelView.gridLayout = L;
            NSRect r = NSMakeRect(vf.origin.x + (vf.size.width  - L.panel.width)/2,
                                  vf.origin.y + (vf.size.height - L.panel.height)/2,
                                  L.panel.width, L.panel.height);
            [gPanel setFrame:r display:NO];

            [gPanelView setNeedsDisplay:YES];
            [gPanel orderFrontRegardless];
            atomic_store(&gActive, 1);
            gf_set_escape_hotkeys(true);

            gf_fitThumbsToScreens();
            gf_fireCaptureRefresh(items);
            freePanelData(d);
        }
    });
}

// In-place entry refresh used by gfOnClose. Skips the resize/recenter so the
// panel doesn't visually jump after each X-click, and skips capture refresh
// because the captures fired by the initial show are still in flight.
void gf_updatePanelEntries(void *data, int selected) {
    gf_pd_t *d = (gf_pd_t *)data;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if (!gPanelView) { freePanelData(d); return; }
            gPanelView.entries  = gf_buildEntries(d);
            gPanelView.selected = selected;
            [gPanelView setNeedsDisplay:YES];
            freePanelData(d);
        }
    });
}

void gf_updateSelection(int selected) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gPanelView) return;
        [gPanelView updateSelection:selected];
    });
}

void gf_hidePanel(void) {
    // Invalidate any show still waiting out the quick-switch delay before it
    // can put the panel back up behind the switcher's back.
    atomic_fetch_add(&gShowToken, 1);
    atomic_store(&gActive, 0);
    void (^hide)(void) = ^{
        if (gPanelView) {
            // Drop NSImage refs immediately so their CGImage bitmaps can be
            // freed; on retina screens these add up fast (~800 KB each).
            for (GFEntry *e in gPanelView.entries) { e.image = nil; }
            gPanelView.entries = nil;
            gPanelView.hoverButton = GF_BUTTON_NONE;
            [gPanelView setNeedsDisplay:YES];
        }
        if (gPanel) [gPanel orderOut:nil];
        gf_set_escape_hotkeys(false);
        // Reclaim the thumbnail cache once the panel has stayed closed a while.
        gf_scheduleThumbPurge();
    };
    // When called from the main thread (e.g. a mouse-down handler) run the
    // hide immediately so the panel is gone before the cascade or focus work
    // dispatched right after us executes.  From any other thread, dispatch
    // async as before.
    if (NSThread.isMainThread) {
        hide();
    } else {
        dispatch_async(dispatch_get_main_queue(), hide);
    }
}
