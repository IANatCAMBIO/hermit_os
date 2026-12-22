// cocoa.m — Cocoa side of go_fish.
//
// Responsibilities:
//   - NSApplication lifecycle (gf_run).
//   - Carbon hotkeys for Cmd+Tab / Cmd+` / Escape, which keep working under
//     Secure Event Input, plus a poll for the modifier release. The system
//     Cmd+Tab and Cmd+` are switched off while go_fish runs so these win.
//   - Window enumeration via the Accessibility API (covers minimized windows),
//     parallelized across apps via dispatch_apply so total latency scales with
//     max(per-app), not the sum across every running app.
//   - Thumbnail capture via CGWindowListCreateImage, resolved at runtime via
//     dlsym (the symbol was obsoleted in the macOS 15 SDK headers but still
//     ships in CoreGraphics). Future: migrate to ScreenCaptureKit.
//   - The borderless floating NSPanel that draws the grid.
//   - Window activation via AX (handles un-minimize + raise; the system
//     switches Spaces when the owning app is activated).
//   - Bulk window arrangement: gf_minimizeAll / gf_cascadeAll.
//   - Menu-bar status item + dropdown menu: Show Window Grid, Minimize All,
//     Cascade All, About…, Settings…, Quit.
//   - MRU tracker fed by NSWorkspaceDidActivateApplicationNotification plus
//     per-app AXObserver focused-window-changed callbacks.
//   - Login-item management for the "Start at boot" toggle: adds / removes
//     the running binary from the per-user Login Items list (System Settings
//     > General > Login Items) via the LSSharedFileList session list.
//     Effective on next login; we don't relaunch the current instance.

#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>              // RegisterEventHotKey
#import <CoreGraphics/CoreGraphics.h>
#import "shared_settings.h"
#import "shared_ui.h"
#import <CoreServices/CoreServices.h>  // LSSharedFileList (Login Items)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "cocoa.h"
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <os/lock.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// CGWindowListCreateImage was obsoleted in the macOS 15 SDK headers, but the
// symbol is still present in CoreGraphics at runtime. Load it dynamically so
// the binary builds against any SDK. (Future: migrate to ScreenCaptureKit.)
typedef CGImageRef (*gf_clci_t)(CGRect, uint32_t /*CGWindowListOption*/,
                                CGWindowID, uint32_t /*CGWindowImageOption*/);
static gf_clci_t gCGWindowListCreateImage = NULL;

// Private SkyLight call (re-exported by CoreGraphics) that switches one of the
// system's symbolic hotkeys on or off, the same switch System Settings >
// Keyboard Shortcuts flips. Used to take Cmd+Tab away from the Dock; see the
// Carbon hotkeys section. Loaded dynamically like CGWindowListCreateImage.
typedef CGError (*gf_cssshke_t)(int hotkey, bool enabled);
static gf_cssshke_t gCGSSetSymbolicHotKeyEnabled = NULL;

static void gf_loadSymbols(void) {
    if (!gCGWindowListCreateImage) {
        gCGWindowListCreateImage = (gf_clci_t)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    }
    if (!gCGSSetSymbolicHotKeyEnabled) {
        gCGSSetSymbolicHotKeyEnabled =
            (gf_cssshke_t)dlsym(RTLD_DEFAULT, "CGSSetSymbolicHotKeyEnabled");
    }
}

// Private API. Maps an AX window element to its CGWindowID. Stable for ~15 years.
extern AXError _AXUIElementGetWindow(AXUIElementRef element, CGWindowID *out);

// Switcher event entry points (defined in switcher.m). The hotkey handler and
// the panel mouse handlers call these to drive selection / commit / cancel / close.
#include "switcher.h"

// =========================================================================
// State (main thread only, unless noted).
// =========================================================================

static atomic_int        gActive = 0;          // 1 when panel is up.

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

// 0 = Cmd+Tab (default), 1 = Ctrl+Tab. See gf_hotkey_modifiers.
static atomic_int gHotkeyModifier = 0;

// Quick-switch delay in milliseconds: 75, 100 (default), or 150.
static atomic_int gQuickSwitchDelayMs = 100;

// 1 = show the focus (eyeball) button on each grid tile (default on).
static atomic_int gShowFocusButton = 1;

// 1 = show the ⊞ tile button on each grid tile (default on).
static atomic_int gShowTileButton = 1;

// Set to 1 when the hotkey modifier is released before the panel has opened
// (i.e. gActive is still 0 when the release poll sees it). gf_showPanel skips
// the grid and lets gfOnCommit activate the window silently.
static atomic_int gQuickSwitch = 0;

// Uptime, in nanoseconds, of the most recent hotkey press. A modifier release
// only counts as a quick switch if it lands inside the quick-switch delay
// window opened by that press, and gf_showDelayMs charges the time since the
// press against that delay.
static atomic_ullong gHotkeyPressNs = 0;

// Monotonic nanoseconds; unaffected by wall-clock changes, and does not
// advance while the machine is asleep.
static uint64_t gf_nowNs(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

// Uptime after which MRU tracking resumes. Bulk window operations (Minimize
// All, Cascade All, focus-app) make every affected app hand focus to a sibling
// window, and gf_axObserverCallback would otherwise record each of those
// AXFocusedWindowChanged notifications as a use. Measured on a Minimize All
// over 11 windows: 6 focus changes fired and 8 of the 11 MRU positions moved,
// dropping the frontmost window to position 6 — which the next Cascade All
// then faithfully rendered as a scrambled stack. Rearranging windows is not
// using them.
static atomic_ullong gMRUMuteUntilNs = 0;

// Quiet period after the last re-arm. The notifications trail the AX writes
// that caused them, so the mute has to outlive the operation itself.
static const double kBulkMRUMute = 2.0;   // seconds

// Suppress MRU tracking for the next kBulkMRUMute seconds. Callers re-arm as
// they go rather than bracketing begin/end: a cascade runs across the main
// queue and the placement queue and can take seconds, and a mute that expires
// on its own can never be leaked by an early return.
static void gf_muteMRU(void) {
    atomic_store(&gMRUMuteUntilNs,
                 gf_nowNs() + (uint64_t)(kBulkMRUMute * NSEC_PER_SEC));
}

static BOOL gf_mruMuted(void) {
    uint64_t until = atomic_load(&gMRUMuteUntilNs);
    return until != 0 && gf_nowNs() < until;
}

// Eager-push guard: when gf_activateWindow pushes a winID to the MRU front
// before the OS activation completes, appActivated: may fire shortly after
// and overwrite it with a stale AX focused-window result. We record the
// pushed winID and timestamp here; appActivated: skips its push if the AX
// query returns a *different* window within the suppression window.
static CGWindowID     gLastEagerPushWinID  = 0;
static CFAbsoluteTime gLastEagerPushTime   = 0;
static const CFAbsoluteTime kEagerPushSuppressWindow = 0.5;

@class GFPanelView;
static NSPanel     *gPanel = nil;
static GFPanelView *gPanelView = nil;

@class GFStatusHandler;
static NSStatusItem    *gStatusItem    = nil;
static GFStatusHandler *gStatusHandler = nil;
static atomic_int       gShowWindowlessApps = 0; // user preference: surface
                                                 // running regular apps that
                                                 // have no windows as tiles.

// 1 = minimized windows sort behind every live window in the grid, however
// recently they were used (default on). A minimized window is not something
// the user is looking at, so letting it hold a front rank pushes the windows
// they can actually see off the first row. Off restores the raw recency rank.
static atomic_int       gMinimizedLast = 1;

// Sort mode for the grid thumbnail display. 0 = MRU (most-recently-used),
// 1 = alphabetical by application name.
static atomic_int gSortByApp = 0;

static atomic_int                                  gOverridesEnabled  = 0;
static NSArray<NSDictionary *>                    *gOverrideRules     = nil;
static NSMutableDictionary<NSString *, NSImage *> *gOverrideIconCache = nil;

@interface GFSettingsWindowController : shared_settings_window
    <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSButton      *bootCheck;
@property (nonatomic, strong) NSButton      *windowlessCheck;
@property (nonatomic, strong) NSButton      *minimizedLastCheck;
@property (nonatomic, strong) NSButton      *focusCheck;
@property (nonatomic, strong) NSButton      *tileCheck;
@property (nonatomic, strong) NSPopUpButton *hotkeyPopup;
@property (nonatomic, strong) NSPopUpButton *delayPopup;
// Override-rules UI
@property (nonatomic, strong) NSButton      *overrideEnableCheck;
@property (nonatomic, strong) NSScrollView  *overrideScrollView;
@property (nonatomic, strong) NSTableView   *overrideTable;
@property (nonatomic, strong) NSButton      *overrideRemoveBtn;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *overrideData;
@property (nonatomic, assign) BOOL           allowNextEdit;
- (void)showSettings:(id)sender;
@end
static GFSettingsWindowController *gSettingsController = nil;

@class GFMRUTracker;
static NSMutableArray<NSNumber *>            *gMRU         = nil;  // CGWindowIDs, front-to-back MRU
static NSMutableDictionary<NSNumber *, id>   *gAXObservers = nil;  // pid -> AXObserverRef (bridged into ARC)
static GFMRUTracker                          *gMRUTracker  = nil;
static const NSUInteger                       kMRUCap      = 100;

// Thumbnail cache. Populated lazily as windows are focused or activated, and
// at startup via a staggered bootstrap pass. Touched only on the main thread.
static NSMutableDictionary<NSNumber *, NSImage *> *gThumbCache = nil; // winID -> NSImage
static NSMutableArray<NSNumber *>                 *gThumbLRU   = nil; // winIDs, oldest first
static NSMutableDictionary<NSNumber *, NSDate *>  *gThumbAge   = nil; // winID -> last-captured time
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

// Forward declarations — these are used by the panel UI, which is defined
// before the thumbnail-cache and MRU sections.
static void gf_pushMRU(CGWindowID winID);
static void gf_seedMRUTail(NSArray<NSNumber *> *ordered);
static void gf_captureAsync(CGWindowID winID);
static void gf_scheduleThumbPurge(void);
static void gf_cancelThumbPurge(void);

// =========================================================================
// Permissions
// =========================================================================

int gf_hasAccessibility(void) {
    return AXIsProcessTrusted() ? 1 : 0;
}

void gf_promptAccessibility(void) {
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
}

int gf_hasScreenRecording(void) {
    if (@available(macOS 10.15, *)) {
        return CGPreflightScreenCaptureAccess() ? 1 : 0;
    }
    return 1;
}

void gf_promptScreenRecording(void) {
    if (@available(macOS 10.15, *)) {
        CGRequestScreenCaptureAccess();
    }
}

// =========================================================================
// Hotkeys — Cmd+Tab / Cmd+` via RegisterEventHotKey
// =========================================================================
//
// The switch shortcuts are Carbon hotkeys. The WindowServer matches them
// itself, so unlike a CGEventTap they keep firing while another app holds
// Secure Event Input (Terminal at a sudo prompt, password fields).
//
// A hotkey only reports its key press, so the rest of the gesture is covered
// separately:
//   - the modifier release is polled from the HID modifier state while a
//     hotkey-started activation is open (gf_on_switch_hotkey);
//   - Escape and modifier+Escape are registered while the grid is on screen
//     (gf_set_escape_hotkeys, from gf_showPanel / gf_hidePanel).
//
// The system's own shortcuts on these keys win over registered hotkeys:
// Cmd+Tab and Cmd+Shift+Tab (the Dock's switcher) and Cmd+` (move focus to
// the next window). With the Cmd modifier go_fish switches them off while it
// runs and puts back the user's saved setting when it exits.

#define GF_COUNT(array) (sizeof(array) / sizeof((array)[0]))

// The hotkey modifier in both forms go_fish needs it: an event-flag mask for
// the release poll and a Carbon modifier for RegisterEventHotKey. Indexed by
// gHotkeyModifier. Option is not offered: macOS 15 and later refuse hotkeys
// whose only modifier is Option.
typedef struct {
    CGEventFlags flag;
    UInt32       carbon;
} gf_modifier_t;

static const gf_modifier_t gf_hotkey_modifiers[] = {
    { kCGEventFlagMaskCommand, cmdKey     },  // 0 = Cmd+Tab (default)
    { kCGEventFlagMaskControl, controlKey },  // 1 = Ctrl+Tab
};

// Signature shared by every go_fish hotkey ('gfsh').
static const OSType gf_hotkey_signature = 'gfsh';

enum gf_hotkey_id {
    gf_hotkey_next = 1,       // modifier+Tab
    gf_hotkey_prev,           // modifier+Shift+Tab
    gf_hotkey_app_next,       // modifier+`
    gf_hotkey_app_prev,       // modifier+Shift+`
    gf_hotkey_escape,         // Escape, while the grid is up
    gf_hotkey_modifier_escape // modifier+Escape, while the grid is up
};

// The always-registered hotkeys and the gfOnHotkey arguments each stands for.
typedef struct {
    UInt32 id;
    UInt32 key_code;
    int    shift;
    int    scope;
} gf_switch_hotkey_t;

static const gf_switch_hotkey_t gf_switch_hotkeys[] = {
    { gf_hotkey_next,     kVK_Tab,        0, 0 },
    { gf_hotkey_prev,     kVK_Tab,        1, 0 },
    { gf_hotkey_app_next, kVK_ANSI_Grave, 0, 1 },
    { gf_hotkey_app_prev, kVK_ANSI_Grave, 1, 1 },
};

// System symbolic hotkeys on the Cmd versions of the switch shortcuts:
// Cmd+Tab, Cmd+Shift+Tab, and Cmd+` (move focus to next window).
static const int gf_symbolic_hotkeys[] = { 1, 2, 27 };

static EventHotKeyRef    gf_switch_refs[GF_COUNT(gf_switch_hotkeys)];
static EventHotKeyRef    gf_escape_refs[2];      // non-NULL while the grid is up
static dispatch_source_t gf_release_poll = nil;  // non-nil during an activation

// Release poll interval. Far inside the 75 ms shortest quick-switch delay.
static const uint64_t gf_release_poll_ns = 10 * NSEC_PER_MSEC;

/*
 * gf_hotkey_modifier_index — the configured hotkey modifier as an index.
 *
 * Inputs:
 *   none (reads gHotkeyModifier)
 *
 * Output:
 *   an index into gf_hotkey_modifiers. An out-of-range stored value (such as
 *   the retired Option+Tab setting) means Cmd, the default.
 */
static int
gf_hotkey_modifier_index(void)
{
    int choice = atomic_load(&gHotkeyModifier);
    if (choice < 0 || choice >= (int)GF_COUNT(gf_hotkey_modifiers)) {
        return 0;
    }
    return choice;
}

/*
 * gf_hotkey_modifier — the configured hotkey modifier.
 *
 * Inputs:  none (reads gHotkeyModifier)
 * Output:  the gf_hotkey_modifiers entry at gf_hotkey_modifier_index().
 */
static const gf_modifier_t *
gf_hotkey_modifier(void)
{
    return &gf_hotkey_modifiers[gf_hotkey_modifier_index()];
}

/*
 * gf_register_hotkey — register one go_fish hotkey on the application target.
 *
 * Inputs:
 *   id        — gf_hotkey_id to report when it fires
 *   key_code  — virtual key code (kVK_*)
 *   modifiers — Carbon modifier mask (cmdKey, shiftKey, ...)
 *
 * Output:
 *   the hotkey ref, or NULL if macOS refused it (logged).
 */
static EventHotKeyRef
gf_register_hotkey(UInt32 id, UInt32 key_code, UInt32 modifiers)
{
    EventHotKeyID hotkey_id = { gf_hotkey_signature, id };
    EventHotKeyRef ref = NULL;
    OSStatus status = RegisterEventHotKey(key_code, modifiers, hotkey_id,
                                          GetApplicationEventTarget(), 0, &ref);
    if (status != noErr) {
        fprintf(stderr, "go_fish: could not register hotkey %u (error %d); "
                "that shortcut will not work.\n", (unsigned)id, (int)status);
        return NULL;
    }
    return ref;
}

/*
 * gf_unregister_hotkey — unregister a hotkey and clear its ref.
 *
 * Inputs:
 *   ref — address of the ref to release; *ref may be NULL
 *
 * Output:
 *   none; *ref is NULL afterwards
 */
static void
gf_unregister_hotkey(EventHotKeyRef *ref)
{
    if (*ref) {
        UnregisterEventHotKey(*ref);
        *ref = NULL;
    }
}

/*
 * gf_set_escape_hotkeys — register or drop the Escape hotkeys that cancel the
 * grid: plain Escape (grid opened from the menu) and modifier+Escape (grid
 * opened by the hotkey, modifier still held). Main thread only.
 *
 * Inputs:
 *   on — true while the grid is on screen
 *
 * Output:
 *   none. Repeated calls with the same value are no-ops.
 */
static void
gf_set_escape_hotkeys(bool on)
{
    if (!on) {
        gf_unregister_hotkey(&gf_escape_refs[0]);
        gf_unregister_hotkey(&gf_escape_refs[1]);
        return;
    }
    if (gf_escape_refs[0]) {
        return;
    }
    gf_escape_refs[0] = gf_register_hotkey(gf_hotkey_escape, kVK_Escape, 0);
    gf_escape_refs[1] = gf_register_hotkey(gf_hotkey_modifier_escape, kVK_Escape,
                                           gf_hotkey_modifier()->carbon);
}

/*
 * gf_saved_symbolic_enabled — the user's saved setting for a system symbolic
 * hotkey, from System Settings > Keyboard Shortcuts.
 *
 * Read from com.apple.symbolichotkeys rather than from the live WindowServer
 * state, so a go_fish that crashed with the shortcuts switched off doesn't
 * mistake that for the user's choice on the next run.
 *
 * Inputs:
 *   hotkey — symbolic hotkey id
 *
 * Output:
 *   the saved "enabled" flag; true when none is saved (the macOS default).
 */
static bool
gf_saved_symbolic_enabled(int hotkey)
{
    NSDictionary *all = [[NSUserDefaults standardUserDefaults]
        persistentDomainForName:@"com.apple.symbolichotkeys"][@"AppleSymbolicHotKeys"];
    if (![all isKindOfClass:[NSDictionary class]]) {
        return true;
    }
    NSDictionary *entry = all[[@(hotkey) stringValue]];
    if (![entry isKindOfClass:[NSDictionary class]] || !entry[@"enabled"]) {
        return true;
    }
    return [entry[@"enabled"] boolValue];
}

/*
 * gf_take_system_shortcuts — switch the system's Cmd+Tab, Cmd+Shift+Tab and
 * Cmd+` off so go_fish's hotkeys get them, or put back the user's saved
 * setting for each.
 *
 * Inputs:
 *   take — true to switch them off, false to restore the saved settings
 *
 * Output:
 *   none. A no-op if the private symbol is missing.
 */
static void
gf_take_system_shortcuts(bool take)
{
    if (!gCGSSetSymbolicHotKeyEnabled) {
        return;
    }
    for (size_t i = 0; i < GF_COUNT(gf_symbolic_hotkeys); i++) {
        int hotkey = gf_symbolic_hotkeys[i];
        gCGSSetSymbolicHotKeyEnabled(hotkey, take ? false : gf_saved_symbolic_enabled(hotkey));
    }
}

/*
 * gf_restore_system_shortcuts — atexit handler: put back the user's saved
 * system shortcuts.
 *
 * Inputs:  none
 * Output:  none
 */
static void
gf_restore_system_shortcuts(void)
{
    gf_take_system_shortcuts(false);
}

/*
 * gf_stop_release_poll — stop watching for the modifier release.
 *
 * Inputs:  none
 * Output:  none. Safe to call when no poll is running.
 */
static void
gf_stop_release_poll(void)
{
    if (gf_release_poll) {
        dispatch_source_cancel(gf_release_poll);
        gf_release_poll = nil;
    }
}

/*
 * gf_on_modifier_released — commit the activation when the hotkey modifier
 * is released.
 *
 * A release that lands before the panel has opened (gActive still 0) and
 * inside the press's quick-switch delay is a quick switch: gf_showPanel skips
 * the grid and gfOnCommit activates the window without showing it.
 *
 * Inputs:  none
 * Output:  none
 */
static void
gf_on_modifier_released(void)
{
    uint64_t pressed = atomic_load(&gHotkeyPressNs);
    uint64_t window  = (uint64_t)atomic_load(&gQuickSwitchDelayMs) * NSEC_PER_MSEC;
    if (!atomic_load(&gActive) && pressed && gf_nowNs() - pressed <= window) {
        atomic_store(&gQuickSwitch, 1);
    }
    gfOnCommit();
}

/*
 * gf_on_switch_hotkey — start or advance an activation from a switch hotkey,
 * and watch for the modifier release that commits it. Main thread.
 *
 * Opens a fresh quick-switch window before handing the press to the
 * switcher. Repeat presses during an activation keep the running poll.
 *
 * Inputs:
 *   shift — nonzero reverses the cycle direction
 *   scope — 0 = all apps (Tab), 1 = frontmost app only (`)
 *
 * Output:
 *   none
 */
static void
gf_on_switch_hotkey(int shift, int scope)
{
    atomic_store(&gQuickSwitch, 0);
    atomic_store(&gHotkeyPressNs, gf_nowNs());
    gfOnHotkey(shift, scope);
    if (gf_release_poll) {
        return;
    }

    CGEventFlags flag = gf_hotkey_modifier()->flag;
    gf_release_poll = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                             dispatch_get_main_queue());
    dispatch_source_set_timer(gf_release_poll, DISPATCH_TIME_NOW,
                              gf_release_poll_ns, gf_release_poll_ns / 10);
    dispatch_source_set_event_handler(gf_release_poll, ^{
        if (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & flag) {
            return;
        }
        gf_stop_release_poll();
        gf_on_modifier_released();
    });
    dispatch_resume(gf_release_poll);
}

/*
 * gf_on_hotkey — Carbon handler for every go_fish hotkey. Main thread.
 *
 * Inputs:
 *   event — the kEventHotKeyPressed event; call and info are unused
 *
 * Output:
 *   noErr when the hotkey is ours, eventNotHandledErr otherwise.
 */
static OSStatus
gf_on_hotkey(EventHandlerCallRef call, EventRef event, void *info)
{
    EventHotKeyID hotkey_id;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
                          sizeof(hotkey_id), NULL, &hotkey_id) != noErr ||
        hotkey_id.signature != gf_hotkey_signature) {
        return eventNotHandledErr;
    }
    if (hotkey_id.id == gf_hotkey_escape || hotkey_id.id == gf_hotkey_modifier_escape) {
        gfOnCancel();
        return noErr;
    }
    for (size_t i = 0; i < GF_COUNT(gf_switch_hotkeys); i++) {
        if (gf_switch_hotkeys[i].id == hotkey_id.id) {
            gf_on_switch_hotkey(gf_switch_hotkeys[i].shift, gf_switch_hotkeys[i].scope);
            return noErr;
        }
    }
    return eventNotHandledErr;
}

/*
 * gf_register_switch_hotkeys — (re)register the switch hotkeys for the
 * current hotkey modifier. With Cmd, take the system shortcuts only if every
 * switch hotkey registered, so a refused hotkey leaves the system's in place.
 * Called at launch and whenever the hotkey modifier setting changes.
 *
 * Inputs:  none (reads gHotkeyModifier)
 * Output:  none
 */
static void
gf_register_switch_hotkeys(void)
{
    gf_stop_release_poll();
    const gf_modifier_t *modifier = gf_hotkey_modifier();
    bool all_registered = true;
    for (size_t i = 0; i < GF_COUNT(gf_switch_hotkeys); i++) {
        const gf_switch_hotkey_t *h = &gf_switch_hotkeys[i];
        gf_unregister_hotkey(&gf_switch_refs[i]);
        gf_switch_refs[i] = gf_register_hotkey(
            h->id, h->key_code, modifier->carbon | (h->shift ? shiftKey : 0));
        all_registered = all_registered && gf_switch_refs[i];
    }
    gf_take_system_shortcuts(modifier == &gf_hotkey_modifiers[0] && all_registered);
}

/*
 * gf_install_hotkeys — install the Carbon hotkey handler, register the
 * switch hotkeys, and put the system shortcuts back when go_fish exits: on a
 * normal quit (atexit) and on SIGTERM, SIGINT or SIGHUP, which are turned
 * into a normal exit. After a crash or SIGKILL they stay off until go_fish
 * runs and exits again.
 *
 * Inputs:  none
 * Output:  none
 */
static void
gf_install_hotkeys(void)
{
    static const int exit_signals[] = { SIGTERM, SIGINT, SIGHUP };
    static dispatch_source_t exit_sources[GF_COUNT(exit_signals)];

    EventTypeSpec pressed = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallApplicationEventHandler(gf_on_hotkey, 1, &pressed, NULL, NULL);
    gf_register_switch_hotkeys();

    atexit(gf_restore_system_shortcuts);
    for (size_t i = 0; i < GF_COUNT(exit_signals); i++) {
        signal(exit_signals[i], SIG_IGN);
        exit_sources[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,
                                                 (uintptr_t)exit_signals[i], 0,
                                                 dispatch_get_main_queue());
        dispatch_source_set_event_handler(exit_sources[i], ^{ exit(0); });
        dispatch_resume(exit_sources[i]);
    }
}

// =========================================================================
// Window enumeration (AX-based; includes minimized)
// =========================================================================

int gf_frontmostPID(void) {
    NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
    return app ? (int)app.processIdentifier : 0;
}

// Per-app AX messaging timeout. Keeps a single unresponsive app from stalling
// the entire window snapshot. The app still appears in the grid as a
// placeholder entry (unresponsive=1, axRef=NULL).
static const float kAXAppTimeout = 0.1f; // seconds

// The limit for every call that sets none of its own (gf_setupMRUTracking).
static const float kAXDefaultTimeout = 0.5f; // seconds

// zOrder bands. Smaller sorts closer to the front of the grid. Live windows
// occupy 0..kMRUCap-1, one slot per MRU position — gf_seedMRUTail guarantees
// every on-screen window has one. The rest get a band each, spaced far enough
// apart that the within-band offset can never spill into the next one. Bands,
// not ad-hoc constants, so that "is this ranked ahead of that" is answerable
// by reading the list.
static const int kZMinimized         = 200000; // minimized, MRU rank known
static const int kZMinimizedUnranked = 300000; // minimized, never focused
static const int kZOffscreen         = 400000; // live, not on this Space
static const int kZWindowless        = 800000; // running app with no windows
static const int kZUnresponsive      = 900000; // app that stopped answering AX

static void gf_ensureCap(gf_window_t **buf, int *cap, int needed) {
    if (needed <= *cap) return;
    int newCap = *cap > 0 ? *cap : 32;
    while (newCap < needed) newCap *= 2;
    *buf = (gf_window_t *)realloc(*buf, newCap * sizeof(gf_window_t));
    memset(*buf + *cap, 0, (newCap - *cap) * sizeof(gf_window_t));
    *cap = newCap;
}

// Pending entry: everything we collect per-window in the worker, minus the
// final zOrder. zOrder is assigned in the single-threaded merge phase so
// the global fallbackZ counter stays deterministic (same ordering as the
// pre-parallel implementation).
typedef struct {
    int            pid;
    AXUIElementRef axRef;       // retained +1; NULL for unresponsive placeholder
    CGWindowID     windowID;
    char          *title;       // malloc'd, ownership transfers to caller
    char          *appName;     // malloc'd, ownership transfers to caller
    int            minimized;
    int            onScreen;
    int            unresponsive;
    int            windowless;  // running regular app with no windows
    int            names_main;  // title or identifier names the app's Cmd+0 window
    int            parent;      // set by gf_markParentWindow
    NSInteger      mruPos;      // NSNotFound if not in MRU
} gf_pending_t;

typedef struct {
    gf_pending_t *items;
    int           count;
    int           cap;
} gf_slot_t;

// Per-app name of the Window menu's Cmd+0 item (Mail's "Message Viewer",
// Calendar's "Calendar", Notes' "Library"): the command an app offers to bring
// back its main window. Keyed by pid. A value of @"" means the app has no such
// item; gMainNamePending marks a lookup in flight. Read by the enumeration
// workers concurrently, so every access holds gMainNamesLock.
static NSMutableDictionary<NSNumber *, NSString *> *gMainNames;
static NSString *const gMainNamePending = @"\x01pending";
static os_unfair_lock gMainNamesLock = OS_UNFAIR_LOCK_INIT;

// Reading a menu bar costs 15-40 ms per app, and seconds from a busy one, so
// lookups run here, one at a time, and never on the grid-open path.
static const float kAXMenuTimeout = 0.5f; // seconds

/*
 * gf_copyAXChildren — an AX element's children, with a messaging timeout.
 *
 * Inputs:
 *   el — element to read; its messaging timeout is set to kAXMenuTimeout
 *
 * Output:
 *   the AXChildren array (autoreleased), or nil when the read fails.
 */
static NSArray *
gf_copyAXChildren(AXUIElementRef el)
{
    CFTypeRef kids = NULL;

    AXUIElementSetMessagingTimeout(el, kAXMenuTimeout);
    if (AXUIElementCopyAttributeValue(el, kAXChildrenAttribute, &kids) != kAXErrorSuccess) {
        return nil;
    }
    return CFBridgingRelease(kids);
}

/*
 * gf_readMainWindowName — find the title of an app's Window-menu Cmd+0 item.
 *
 * Cmd+0 is Actual Size or Default Font Size in many apps, so only the one in
 * the Window menu counts. That menu is found by what it holds rather than by
 * its localized name: it is the one with Minimize on Cmd+M. It sits near the
 * right of the menu bar, so the last three menus are checked, right to left.
 *
 * Inputs:
 *   pid — the app to read
 *
 * Output:
 *   the item's title; @"" when the menu bar was read and the Window menu has
 *   no Cmd+0 item (or there is no Window menu); nil when the menu bar could
 *   not be read, so the caller can try again later.
 */
static NSString *
gf_readMainWindowName(pid_t pid)
{
    NSArray *attrs = @[(__bridge id)kAXMenuItemCmdCharAttribute,
                       (__bridge id)kAXMenuItemCmdModifiersAttribute,
                       (__bridge id)kAXTitleAttribute];
    AXUIElementRef ax = AXUIElementCreateApplication(pid);
    CFTypeRef bar = NULL;
    NSArray *tops = nil;

    if (!ax) {
        return nil;
    }
    AXUIElementSetMessagingTimeout(ax, kAXMenuTimeout);
    if (AXUIElementCopyAttributeValue(ax, kAXMenuBarAttribute, &bar) == kAXErrorSuccess && bar) {
        tops = gf_copyAXChildren((AXUIElementRef)bar);
        CFRelease(bar);
    }
    CFRelease(ax);
    if (tops.count < 2) {
        return nil;
    }

    NSInteger last = (NSInteger)tops.count - 1;
    for (NSInteger i = last; i >= 1 && i > last - 3; i--) {
        NSArray *menus = gf_copyAXChildren((__bridge AXUIElementRef)tops[i]);
        if (menus.count == 0) {
            continue;
        }
        BOOL has_minimize = NO;
        NSString *name = @"";
        for (id item in gf_copyAXChildren((__bridge AXUIElementRef)menus[0])) {
            CFArrayRef raw = NULL;
            AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)item, kAXMenuTimeout);
            AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)item,
                (__bridge CFArrayRef)attrs, 0, &raw);
            NSArray *vals = CFBridgingRelease(raw);
            if (vals.count != attrs.count) {
                continue;
            }
            id key = vals[0], mods = vals[1], title = vals[2];
            if (![key isKindOfClass:[NSString class]] ||
                ![mods isKindOfClass:[NSNumber class]] || [mods intValue] != 0) {
                continue;   // no shortcut, or one with more than Cmd
            }
            if ([key isEqualToString:@"M"]) {
                has_minimize = YES;
            } else if ([key isEqualToString:@"0"] && [title isKindOfClass:[NSString class]]) {
                name = title;
            }
        }
        if (has_minimize) {
            return name;
        }
    }
    return @"";
}

/*
 * gf_mainWindowName — cached Window-menu Cmd+0 title for an app.
 *
 * Safe to call from the enumeration workers. Never blocks on the app: on a
 * cache miss it starts a background lookup and returns nil, so the first
 * grid after an app is seen falls back to the age rule and later ones use
 * the name.
 *
 * Inputs:
 *   pid — the app
 *
 * Output:
 *   the item's title, @"" if the app has none, or nil if not yet known.
 */
static NSString *
gf_mainWindowName(pid_t pid)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    NSNumber *key = @(pid);
    NSString *name;

    dispatch_once(&once, ^{
        queue = dispatch_queue_create("io.camb.hermit.go_fish.main_names",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_UTILITY, 0));
    });

    os_unfair_lock_lock(&gMainNamesLock);
    if (!gMainNames) {
        gMainNames = [NSMutableDictionary dictionary];
    }
    name = gMainNames[key];
    if (!name) {
        gMainNames[key] = gMainNamePending;
    }
    os_unfair_lock_unlock(&gMainNamesLock);

    if (name == gMainNamePending) {
        return nil;
    }
    if (name) {
        return name;
    }
    dispatch_async(queue, ^{
        NSString *found = gf_readMainWindowName(pid);
        os_unfair_lock_lock(&gMainNamesLock);
        if (gMainNames[key] == gMainNamePending) {   // not forgotten meanwhile
            if (found) {
                gMainNames[key] = found;
            } else {
                [gMainNames removeObjectForKey:key];  // retry on a later grid
            }
        }
        os_unfair_lock_unlock(&gMainNamesLock);
    });
    return nil;
}

/*
 * gf_forgetMainWindowName — drop an app's cached Cmd+0 title when it quits,
 * so a later process reusing the pid is looked up afresh.
 *
 * Inputs:
 *   pid — the app that terminated
 *
 * Output:
 *   none.
 */
static void
gf_forgetMainWindowName(pid_t pid)
{
    os_unfair_lock_lock(&gMainNamesLock);
    [gMainNames removeObjectForKey:@(pid)];
    os_unfair_lock_unlock(&gMainNamesLock);
}

/*
 * gf_squash — lowercase letters and digits of a string, nothing else, so that
 * "Message Viewer" and "Mail.messageViewer.window.7" can be compared.
 *
 * Inputs:
 *   str — any string, or nil
 *
 * Output:
 *   the squashed string; @"" for nil.
 */
static NSString *
gf_squash(NSString *str)
{
    NSMutableString *out = [NSMutableString stringWithCapacity:str.length];
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];

    for (NSUInteger i = 0; i < str.length; i++) {
        unichar c = [str characterAtIndex:i];
        if ([keep characterIsMember:c]) {
            [out appendString:[[NSString stringWithCharacters:&c length:1] lowercaseString]];
        }
    }
    return out;
}

/*
 * gf_windowNamesMain — is this the window the app's Cmd+0 item brings back?
 *
 * Two ways a window can name it:
 *   - its title is the item's name, or has it as one part of a title split
 *     by " - ", " – " or " — " ("Notes - Library" for "Library"); a plain
 *     substring is not enough, since a note called "Library books" is not
 *     the library;
 *   - its accessibility identifier contains the name once case, spaces and
 *     punctuation are dropped. Mail titles its viewer after the mailbox
 *     ("Inbox — …") but identifies it as "Mail.messageViewer.window.7",
 *     which names "Message Viewer"; its compose windows do not.
 *
 * Inputs:
 *   title      — window title, or nil
 *   identifier — window AXIdentifier, or nil
 *   name       — the app's Window-menu Cmd+0 title; nil or @"" for none
 *
 * Output:
 *   YES if the window names the main window, NO otherwise (always NO when
 *   name is empty).
 */
static BOOL
gf_windowNamesMain(NSString *title, NSString *identifier, NSString *name)
{
    if (name.length == 0) {
        return NO;
    }
    NSString *split = title ?: @"";
    for (NSString *sep in @[@" \u2013 ", @" \u2014 "]) {
        split = [split stringByReplacingOccurrencesOfString:sep withString:@" - "];
    }
    if ([[split componentsSeparatedByString:@" - "] containsObject:name]) {
        return YES;
    }
    NSString *squashed = gf_squash(name);
    return squashed.length > 0 && [gf_squash(identifier) containsString:squashed];
}

/*
 * gf_markParentWindow — flag the parent window of a multi-window app.
 *
 * macOS keeps no parent link between an app's top-level windows. An app
 * that has one offers a command to bring it back: a Cmd+0 item in its Window
 * menu. Only such apps get a parent, and only a window that names that item
 * (gf_windowNamesMain, recorded per window as names_main) can be it. Apps
 * like Terminal, whose windows are all peers, get none. When several windows
 * name it (two Mail viewers), the oldest wins: the window server numbers
 * windows in creation order, so that is the lowest nonzero CGWindowID.
 * Nothing is marked when the app shows fewer than two windows, since a lone
 * window needs no marker, unless lone_ok says otherwise.
 *
 * Inputs:
 *   s       — one app's slot, fully populated by the enumeration worker
 *   lone_ok — nonzero to mark a window even when it is the app's only one
 *             (Mail, whose Inbox is always starred)
 *
 * Output:
 *   none; sets parent = 1 on at most one entry of s->items.
 */
static void
gf_markParentWindow(gf_slot_t *s, int lone_ok)
{
    int named = -1;

    if (s->count < 2 && !lone_ok) {
        return;
    }
    for (int i = 0; i < s->count; i++) {
        gf_pending_t *p = &s->items[i];
        if (p->windowID == 0 || !p->names_main) {
            continue;
        }
        if (named < 0 || p->windowID < s->items[named].windowID) {
            named = i;
        }
    }
    if (named >= 0) {
        s->items[named].parent = 1;
    }
}

/*
 * copy_utf8 — a string as malloc'd UTF-8. An app can give a title cut in the
 * middle of an emoji, for which UTF8String is NULL; the broken character is
 * replaced instead.
 *
 * Inputs:
 *   text — the string, or nil
 *
 * Output:
 *   the bytes, "" for nil; the caller frees them.
 */
static char *
copy_utf8(NSString *text)
{
    const char *whole = text.UTF8String;
    if (whole != NULL) {
        return strdup(whole);
    }
    NSData *lossy = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return strndup(lossy != nil ? lossy.bytes : "", lossy.length);
}

// Fill an app's (empty) slot with a single windowless placeholder. Used when
// "Show apps without windows" is on and a responsive regular app turned up no
// standard windows. Mirrors the unresponsive placeholder, but with no
// "not responding" treatment — activating it just brings the app forward.
// Caller guarantees s->count is 0.
static void gf_addWindowlessSlot(gf_slot_t *s, NSRunningApplication *app, pid_t pid) {
    if (app.localizedName.length == 0) return;
    if (s->cap < 1) {
        free(s->items);  // free(NULL) is a no-op; also reclaims a calloc(0) stub
        s->items = (gf_pending_t *)calloc(1, sizeof(gf_pending_t));
        s->cap = 1;
    }
    gf_pending_t *p = &s->items[0];
    p->pid          = (int)pid;
    p->axRef        = NULL;
    p->windowID     = 0;
    p->title        = copy_utf8(app.localizedName);
    p->appName      = copy_utf8(app.localizedName);
    p->minimized    = 0;
    p->onScreen     = 0;
    p->unresponsive = 0;
    p->windowless   = 1;
    p->mruPos       = NSNotFound;
    s->count = 1;
}

// Some apps never populate kAXWindowsAttribute. Finder is the notable one: the
// attribute exists and reads back as an empty array (err=0, count=0) even with
// live, focused, non-minimized windows — the real windows are only reachable as
// AXWindow-role children of the application element. Filtering AXChildren down
// to windows recovers them. Returns a +1 array, or NULL if the app genuinely
// has no windows.
static CFArrayRef gf_copyWindowsFromChildren(AXUIElementRef axApp) {
    CFTypeRef kids = NULL;
    if (AXUIElementCopyAttributeValue(axApp, kAXChildrenAttribute, &kids)
            != kAXErrorSuccess || !kids) return NULL;
    CFMutableArrayRef out =
        CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFIndex n = CFArrayGetCount((CFArrayRef)kids);
    for (CFIndex i = 0; i < n; i++) {
        AXUIElementRef c =
            (AXUIElementRef)CFArrayGetValueAtIndex((CFArrayRef)kids, i);
        CFTypeRef roleRef = NULL;
        AXUIElementCopyAttributeValue(c, kAXRoleAttribute, &roleRef);
        NSString *role = (__bridge_transfer NSString *)roleRef;
        // AXMenuBar and AXFunctionRowTopLevelElement also live under AXChildren.
        if ([role isEqualToString:(NSString *)kAXWindowRole])
            CFArrayAppendValue(out, c);
    }
    CFRelease(kids);
    if (CFArrayGetCount(out) == 0) { CFRelease(out); return NULL; }
    return out;
}

/*
 * gf_onScreenWindows — snapshot the on-screen window stack, front to back.
 *
 * Layer-0 windows only, so menu bars, the Dock and other chrome stay out.
 *
 * Inputs:
 *   out_index - when non-NULL, receives a winID -> front-to-back position
 *               map (immutable, so workers can read it concurrently)
 *
 * Output:
 *   front-to-back ordered CGWindowIDs, boxed. Never NULL; empty if the
 *   window list could not be read.
 */
static NSArray<NSNumber *> *gf_onScreenWindows(
        NSDictionary<NSNumber *, NSNumber *> **out_index) {
    NSMutableArray<NSNumber *> *ordered = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSNumber *> *index = [NSMutableDictionary dictionary];
    CFArrayRef cgList = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (cgList) {
        CFIndex n = CFArrayGetCount(cgList);
        for (CFIndex i = 0; i < n; i++) {
            NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(cgList, i);
            NSNumber *layer = info[(id)kCGWindowLayer];
            if (layer.intValue != 0) continue;
            NSNumber *wid = info[(id)kCGWindowNumber];
            if (!wid || index[wid]) continue;
            index[wid] = @((int)i);
            [ordered addObject:wid];
        }
        CFRelease(cgList);
    }
    if (out_index) *out_index = [index copy];
    return ordered;
}

// Positions in the per-window attribute request handed to
// AXUIElementCopyMultipleAttributeValues. The result array is positional, so
// these index both the request and the response.
enum {
    kWinAttrMinimized = 0,
    kWinAttrSubrole   = 1,
    kWinAttrTitle     = 2,
    kWinAttrIdentifier = 3,
};

/*
 * gf_batchValue — read one slot out of a multiple-attribute-value result.
 *
 * AXUIElementCopyMultipleAttributeValues reports a per-attribute failure in
 * place rather than failing the whole request: the slot then holds kCFNull or
 * an AXValueRef wrapping an AXError. Both mean "no value", which is exactly
 * what a failed single-attribute copy would have left behind.
 *
 * Inputs:
 *   values — result array, or NULL if the batch call itself failed
 *   idx    — position of the wanted attribute in the request array
 *
 * Output:
 *   Borrowed (non-owning) reference to the value, or NULL if it is absent.
 *   The returned reference is owned by `values` and dies with it.
 */
static CFTypeRef gf_batchValue(CFArrayRef values, CFIndex idx) {
    if (!values || idx >= CFArrayGetCount(values)) return NULL;
    CFTypeRef v = CFArrayGetValueAtIndex(values, idx);
    if (!v || CFGetTypeID(v) == CFNullGetTypeID()) return NULL;
    if (CFGetTypeID(v) == AXValueGetTypeID() &&
        AXValueGetType((AXValueRef)v) == kAXValueAXErrorType) return NULL;
    return v;
}

/*
 * gf_batchString — gf_batchValue for a text attribute. Apps answer with
 * whatever they like, so anything but a string is no value.
 *
 * Inputs:
 *   values — result array, or NULL if the batch call itself failed
 *   idx    — position of the wanted attribute in the request array
 *
 * Output:
 *   the string, or nil.
 */
static NSString *
gf_batchString(CFArrayRef values, CFIndex idx)
{
    id value = (__bridge id)gf_batchValue(values, idx);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

/*
 * gf_enumeratePrologue — main-thread-only preamble to a window snapshot.
 *
 * Split out from the AX fan-out because it touches gMRU, which is main-thread
 * state: gf_seedMRUTail mutates it and gf_pushMRU rewrites it from app-activation
 * notifications. The fan-out itself is thread-agnostic and reads only the two
 * immutable dictionaries produced here.
 *
 * Must be called on the main thread.
 *
 * Outputs (both +0, autoreleased, immutable and safe for concurrent reads):
 *   out_cgIndex  — CGWindowID -> front-to-back index, for sort and on-screen test
 *   out_mruIndex — CGWindowID -> MRU rank
 */
static void gf_enumeratePrologue(NSDictionary<NSNumber *, NSNumber *> **out_cgIndex,
                                 NSDictionary<NSNumber *, NSNumber *> **out_mruIndex) {
    NSDictionary<NSNumber *, NSNumber *> *cgIndex = nil;
    NSArray<NSNumber *> *onScreen = gf_onScreenWindows(&cgIndex);

    // Record anything on screen the MRU has never seen before taking the
    // snapshot below, so this pass already ranks it. Without this a window
    // created after startup and never activated from another app is absent
    // from the MRU entirely, and lands behind every stale entry in it.
    gf_seedMRUTail(onScreen);

    // Snapshot MRU into a winID -> index dict so workers can do O(1)
    // lookups without touching the mutable gMRU array (which the main
    // thread may rewrite via gf_pushMRU).
    NSMutableDictionary<NSNumber *, NSNumber *> *m =
        [NSMutableDictionary dictionaryWithCapacity:gMRU.count];
    [gMRU enumerateObjectsUsingBlock:^(NSNumber *wid, NSUInteger idx, BOOL *_) {
        m[wid] = @(idx);
    }];

    *out_cgIndex  = cgIndex;
    *out_mruIndex = [m copy];
}

/*
 * gf_enumerateAX — the per-app / per-window AX fan-out.
 *
 * Callable from any thread: every input is immutable and each worker owns its
 * own AXUIElementRefs and result slot.
 *
 * Inputs:
 *   filterPID — 0 for all regular apps, otherwise only that pid's windows
 *   cgIndex   — from gf_enumeratePrologue
 *   mruIndex  — from gf_enumeratePrologue
 *
 * Output:
 *   malloc'd array of *out_count entries (caller frees per cocoa.h), or NULL
 *   when nothing matched. *out_count is set to 0 in that case.
 */
static gf_window_t *gf_enumerateAX(int *out_count, int filterPID,
                                   NSDictionary<NSNumber *, NSNumber *> *cgIndex,
                                   NSDictionary<NSNumber *, NSNumber *> *mruIndex) {
    *out_count = 0;
    @autoreleasepool {
        // Filter the running-apps list down to what we'll actually query.
        NSArray<NSRunningApplication *> *apps =
            [[NSWorkspace sharedWorkspace] runningApplications];
        NSMutableArray<NSRunningApplication *> *targetsM =
            [NSMutableArray arrayWithCapacity:apps.count];
        for (NSRunningApplication *app in apps) {
            pid_t pid = app.processIdentifier;
            if (filterPID != 0) {
                if (pid != filterPID) continue;
            } else if (app.activationPolicy != NSApplicationActivationPolicyRegular) {
                continue;
            }
            [targetsM addObject:app];
        }
        NSArray<NSRunningApplication *> *targets = [targetsM copy];
        NSUInteger napps = targets.count;
        if (napps == 0) return NULL;

        // Per-app result slots. Each worker owns one slot — no sharing.
        gf_slot_t *slots = (gf_slot_t *)calloc(napps, sizeof(gf_slot_t));

        // Built once and read concurrently by every worker; immutable, so the
        // shared read is safe. Order matches the kWinAttr* indices.
        NSArray *winAttrs = @[(__bridge id)kAXMinimizedAttribute,
                              (__bridge id)kAXSubroleAttribute,
                              (__bridge id)kAXTitleAttribute,
                              (__bridge id)kAXIdentifierAttribute];

        // Parallelize the per-app AX queries. AX calls on distinct
        // AXUIElementRefs are safe to call concurrently, and each worker
        // creates its own per-app ref. dispatch_apply blocks the caller
        // until all iterations finish, so slots[] is fully populated
        // before the merge.
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        dispatch_apply(napps, q, ^(size_t i) {
            @autoreleasepool {
                NSRunningApplication *app = targets[i];
                pid_t pid = app.processIdentifier;
                gf_slot_t *s = &slots[i];

                // Only in the all-apps grid (filterPID == 0) do we surface a
                // running regular app with no windows as a placeholder tile.
                BOOL wantWindowless =
                    (filterPID == 0) && atomic_load(&gShowWindowlessApps);

                AXUIElementRef axApp = AXUIElementCreateApplication(pid);
                if (!axApp) return;
                AXUIElementSetMessagingTimeout(axApp, kAXAppTimeout);

                CFArrayRef axWins = NULL;
                AXError err = AXUIElementCopyAttributeValue(
                    axApp, kAXWindowsAttribute, (CFTypeRef *)&axWins);

                if (err == kAXErrorCannotComplete) {
                    // Unresponsive: contribute a placeholder so the user
                    // can still see (and best-effort activate) the app.
                    if (app.localizedName.length == 0) {
                        CFRelease(axApp);
                        return;
                    }
                    s->items = (gf_pending_t *)calloc(1, sizeof(gf_pending_t));
                    s->cap = 1; s->count = 1;
                    gf_pending_t *p = &s->items[0];
                    p->pid          = (int)pid;
                    p->axRef        = NULL;
                    p->windowID     = 0;
                    p->title        = copy_utf8(app.localizedName);
                    p->appName      = copy_utf8(app.localizedName);
                    p->minimized    = 0;
                    p->onScreen     = 1;
                    p->unresponsive = 1;
                    p->mruPos       = NSNotFound;
                    CFRelease(axApp);
                    return;
                }
                // An empty or missing AXWindows list does not mean the app
                // is windowless — see gf_copyWindowsFromChildren. Retry via
                // AXChildren before concluding there is nothing to show.
                if (err != kAXErrorSuccess || !axWins ||
                    CFArrayGetCount(axWins) == 0) {
                    if (axWins) CFRelease(axWins);
                    axWins = gf_copyWindowsFromChildren(axApp);
                }
                if (!axWins) {
                    // Responsive, and genuinely reports no windows.
                    if (wantWindowless) gf_addWindowlessSlot(s, app, pid);
                    CFRelease(axApp);
                    return;
                }

                CFIndex wc = CFArrayGetCount(axWins);
                s->items = (gf_pending_t *)calloc((size_t)wc, sizeof(gf_pending_t));
                s->cap   = (int)wc;

                // Mail's parent is its Inbox viewer. Its Cmd+0 item ("Message
                // Viewer") names every viewer window, Inbox or not, so Mail is
                // matched by title instead and needs no menu read.
                BOOL isMail = [app.bundleIdentifier isEqualToString:@"com.apple.mail"];

                // Otherwise only a multi-window app can have a parent to mark.
                // A cache miss returns nil and starts the menu read in the
                // background.
                NSString *mainName = (!isMail && wc >= 2) ? gf_mainWindowName(pid) : nil;

                for (CFIndex j = 0; j < wc; j++) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(axWins, j);

                    // The timeout set on axApp does not reach its windows:
                    // AXUIElementSetMessagingTimeout binds to the object it is
                    // called on, "not for other accessibility objects that are
                    // equal to it" (AXUIElement.h). Without this line an app
                    // that answers AXWindows and then stalls on a per-window
                    // read holds the snapshot for the global default rather
                    // than kAXAppTimeout, which is the stall this budget exists
                    // to prevent. Local bookkeeping — no round trip.
                    AXUIElementSetMessagingTimeout(w, kAXAppTimeout);

                    // One round trip for all three attributes. Asking
                    // separately costs three synchronous IPCs per window, and
                    // per-window IPC is what dominates enumeration once an app
                    // holds more than a handful of windows.
                    CFArrayRef vals = NULL;
                    AXUIElementCopyMultipleAttributeValues(
                        w, (__bridge CFArrayRef)winAttrs, 0, &vals);

                    // Minimized state first: minimized windows always pass
                    // the subrole filter below, since some apps return them
                    // with a non-standard (or absent) subrole once minimized.
                    CFTypeRef minRef = gf_batchValue(vals, kWinAttrMinimized);
                    BOOL minimized = minRef && CFGetTypeID(minRef) == CFBooleanGetTypeID()
                                     && CFBooleanGetValue((CFBooleanRef)minRef);
                    // ARC retains both strong locals, so they outlive the array
                    // that owns the raw values and there is one release point
                    // regardless of which filter below skips the window.
                    NSString *subrole = gf_batchString(vals, kWinAttrSubrole);
                    NSString *title   = gf_batchString(vals, kWinAttrTitle);
                    NSString *ident   = gf_batchString(vals, kWinAttrIdentifier);
                    if (vals) CFRelease(vals);

                    if (!minimized && subrole &&
                        ![subrole isEqualToString:(NSString *)kAXStandardWindowSubrole]) continue;
                    if (!title) title = @"";

                    CGWindowID winID = 0;
                    _AXUIElementGetWindow(w, &winID);

                    NSNumber *order  = winID ? cgIndex[@(winID)]  : nil;
                    NSNumber *mruIdx = winID ? mruIndex[@(winID)] : nil;
                    BOOL onScreen = (order != nil) && !minimized;

                    if (title.length == 0 && app.localizedName.length == 0) continue;

                    NSString *displayTitle = title.length > 0 ? title : app.localizedName;
                    NSString *displayApp   = app.localizedName ?: @"";

                    gf_pending_t *p = &s->items[s->count];
                    p->pid          = (int)pid;
                    p->axRef        = (AXUIElementRef)CFRetain(w);
                    p->windowID     = winID;
                    p->title        = copy_utf8(displayTitle);
                    p->appName      = copy_utf8(displayApp);
                    p->minimized    = minimized ? 1 : 0;
                    p->onScreen     = onScreen  ? 1 : 0;
                    p->unresponsive = 0;
                    p->windowless   = 0;
                    p->names_main   = (isMail ? [title hasPrefix:@"Inbox"]
                                         : gf_windowNamesMain(title, ident, mainName)) ? 1 : 0;
                    p->mruPos       = mruIdx ? (NSInteger)mruIdx.unsignedIntegerValue : NSNotFound;
                    s->count++;
                }
                CFRelease(axWins);
                gf_markParentWindow(s, isMail);
                // Had a windows attribute, but every window was filtered out
                // (non-standard subrole, no title). Treat as windowless.
                if (s->count == 0 && wantWindowless)
                    gf_addWindowlessSlot(s, app, pid);
                CFRelease(axApp);
            }
        });

        // Merge phase: walk slots in app order, assign zOrder using the
        // global fallbackZ counter. Same ordering as the pre-parallel impl.
        int cap = 0, count = 0, fallbackZ = 0;
        gf_window_t *out = NULL;
        gf_ensureCap(&out, &cap, 32);
        for (NSUInteger i = 0; i < napps; i++) {
            gf_slot_t *s = &slots[i];
            for (int j = 0; j < s->count; j++) {
                gf_pending_t *p = &s->items[j];
                gf_ensureCap(&out, &cap, count + 1);
                gf_window_t *e = &out[count];
                e->pid          = p->pid;
                e->axRef        = (void *)p->axRef;
                e->windowID     = p->windowID;
                e->title        = p->title;     // ownership moves to out
                e->appName      = p->appName;   // ownership moves to out
                e->minimized    = p->minimized;
                e->onScreen     = p->onScreen;
                e->unresponsive = p->unresponsive;
                e->windowless   = p->windowless;
                e->parent       = p->parent;

                // Minimized windows are sunk as a group when the preference
                // is on, but keep their recency order within that group.
                BOOL sinkMinimized = p->minimized && atomic_load(&gMinimizedLast);

                int zOrder;
                if (p->unresponsive) {
                    zOrder = kZUnresponsive + fallbackZ;
                } else if (p->windowless) {
                    // After all real windows, before unresponsive apps.
                    zOrder = kZWindowless + fallbackZ;
                } else if (sinkMinimized) {
                    zOrder = (p->mruPos != NSNotFound)
                           ? kZMinimized + (int)p->mruPos
                           : kZMinimizedUnranked + fallbackZ;
                } else if (p->mruPos != NSNotFound) {
                    zOrder = (int)p->mruPos;
                } else if (p->minimized) {
                    zOrder = kZMinimizedUnranked + fallbackZ;
                } else {
                    zOrder = kZOffscreen + fallbackZ;
                }
                e->zOrder = zOrder;
                e->mruRank = p->mruPos != NSNotFound ? (int)p->mruPos : INT_MAX;
                fallbackZ++;
                count++;
            }
            free(s->items);
        }
        free(slots);

        if (count == 0) {
            free(out);
            return NULL;
        }
        *out_count = count;
        return out;
    }
}

gf_window_t *gf_enumerateWindows(int *out_count, int filterPID) {
    NSDictionary<NSNumber *, NSNumber *> *cgIndex, *mruIndex;
    gf_enumeratePrologue(&cgIndex, &mruIndex);
    return gf_enumerateAX(out_count, filterPID, cgIndex, mruIndex);
}

void gf_enumerateWindowsAsync(int filterPID, gf_enum_done_t done) {
    NSDictionary<NSNumber *, NSNumber *> *cgIndex, *mruIndex;
    gf_enumeratePrologue(&cgIndex, &mruIndex);
    gf_enum_done_t cb = [done copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *list = gf_enumerateAX(&n, filterPID, cgIndex, mruIndex);
            dispatch_async(dispatch_get_main_queue(), ^{ cb(list, n); });
        }
    });
}

void gf_release(void *axRef) {
    if (axRef) CFRelease((CFTypeRef)axRef);
}

// =========================================================================
// Panel UI
// =========================================================================

@interface GFEntry : NSObject
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *appName;
@property (nonatomic, strong) NSImage  *image;
@property (nonatomic, strong) NSImage  *appIcon;   // drawn beside appName
@property (nonatomic, assign) unsigned int windowID;
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, assign) BOOL thumbLoaded;
@property (nonatomic, assign) BOOL unresponsive;
@property (nonatomic, assign) BOOL windowless;
@property (nonatomic, assign) BOOL parent;
@end
@implementation GFEntry @end

// Heights of a cell's bands, top to bottom: the close/focus buttons, the window
// title, the thumbnail (sized by the layout), then the application name.
static const CGFloat kButtonBandH = 20;
static const CGFloat kTitleBandH  = 18;
static const CGFloat kAppBandH    = 20;
// App icon in the application-name band, and the gap between it and the name.
static const CGFloat kAppIconSide = 16;
static const CGFloat kAppIconGap  = 4;
// Gap between the buttons and the window title below them.
static const CGFloat kButtonPad   = 4;
// Gap between the thumbnail and the band directly above or below it.
static const CGFloat kThumbPad    = 2;
// Gap between a cell's buttons, wide enough to prevent misclicks.
static const CGFloat kButtonGap   = 14;
// The buttons a cell can show, left to right. A hidden one leaves no hole: the
// buttons after it move up.
typedef enum {
    GF_BUTTON_NONE = -1,
    GF_BUTTON_CLOSE,
    GF_BUTTON_TILE,
    GF_BUTTON_CASCADE,
    GF_BUTTON_COUNT,
} gf_button_t;
// Everything in a cell's height except the thumbnail itself.
static const CGFloat kCellBandsH  = kButtonBandH + kButtonPad + kTitleBandH
                                  + kAppBandH + 2 * kThumbPad;

// Layout values. Kept as a single struct so drawing and hit-testing agree.
typedef struct {
    CGFloat margin, gap;
    NSInteger cols;
    CGFloat tileW, tileH, cellH;
    CGFloat topY;
    NSSize panel;       // panel size that exactly fits the grid
} gf_layout_t;

@interface GFPanelView : NSView
@property (nonatomic, assign) NSInteger selected;
@property (nonatomic, strong) NSArray<GFEntry *> *entries;
@property (nonatomic, strong) NSTrackingArea *trackingArea;
// Button under the pointer, drawn in its hover color, and the cell it is in.
// GF_BUTTON_NONE when the pointer is not on a button.
@property (nonatomic, assign) gf_button_t hoverButton;
@property (nonatomic, assign) NSInteger hoverIndex;
// Layout frozen at show time. Column count and tile size stay fixed for the
// panel's lifetime so closing a thumbnail reflows the rest up-and-left without
// recentering or resizing. Replaced on each show.
@property (nonatomic, assign) gf_layout_t gridLayout;
- (void)updateSelection:(NSInteger)idx;
@end

// Sort-toggle geometry. The toggle is a two-segment pill pinned to the panel's
// bottom-right corner; kSortToggleInset is its gap from the bottom edge.
static const CGFloat kSortToggleSegW  = 58;
static const CGFloat kSortToggleH     = 16;
static const CGFloat kSortToggleSegGap = 1;
static const CGFloat kSortToggleInset = 8;
static const CGFloat kSortToggleRightInset = 14;

// How far the selected cell's highlight is outset beyond the cell itself. The
// halo is the lowest thing a bottom-row tile draws, so it — not the cell edge —
// is what has to clear the sort toggle.
static const CGFloat kSelectionHalo = 6;

/*
 * gf_gridBottomInset — space between the panel's bottom edge and the bottom of
 * the last row of cells.
 *
 * Larger than the plain margin used on the other three sides because the sort
 * toggle lives in this band. Reserves the toggle's own height and inset, the
 * halo the bottom row can draw below its cells, and the same amount again as
 * visual separation between the two.
 *
 * Output:
 *   points to reserve below the grid.
 */
static CGFloat gf_gridBottomInset(void) {
    return kSortToggleInset + kSortToggleH + 2 * kSelectionHalo;
}

// Full tile width as a share of the screen, and its floor. The shares work out
// to 240pt on a 1440x900 laptop display. Taking the smaller of the two keeps
// tiles sensible on ultrawide and portrait displays.
static const CGFloat kMinFullTileW    = 240;
static const CGFloat kTilesPerScreenW = 6;
static const CGFloat kTilesPerScreenH = 3.75;

/*
 * gf_fullTileWidth — width of a thumbnail when the grid has room to spare.
 *
 * Inputs:
 *   screen — display the grid opens on; nil gives the minimum
 *
 * Output:
 *   width in points, at least kMinFullTileW.
 */
static CGFloat gf_fullTileWidth(NSScreen *screen) {
    if (!screen) return kMinFullTileW;
    NSSize size = screen.frame.size;
    CGFloat w = floor(MIN(size.width / kTilesPerScreenW,
                          size.height / kTilesPerScreenH));
    return MAX(w, kMinFullTileW);
}

/*
 * gf_gridLayout — lay out an n-entry grid for a screen.
 *
 * Tries every column count and keeps the one with the largest tiles, so a
 * crowded grid spreads across the screen instead of growing tall. Between
 * counts that give the same tile size, the one closest to a slightly landscape
 * grid (about 1.5 columns per row) wins.
 *
 * Inputs:
 *   n      — number of entries
 *   screen — display the grid opens on
 *
 * Output:
 *   the layout, including the panel size that fits it. Tiles are never wider
 *   than gf_fullTileWidth, nor narrower than 60pt.
 */
static gf_layout_t gf_gridLayout(NSInteger n, NSScreen *screen) {
    n = MAX(n, (NSInteger)1);
    gf_layout_t L = { .margin = 24, .gap = 14 };
    NSSize visible = screen.visibleFrame.size;
    CGFloat insetH = L.margin + gf_gridBottomInset();
    CGFloat availW = visible.width  * 0.9  - 2*L.margin;
    CGFloat availH = visible.height * 0.85 - insetH;
    CGFloat full   = gf_fullTileWidth(screen);
    NSInteger landscape = MIN(n, (NSInteger)ceil(sqrt((double)n * 1.5)));

    for (NSInteger cols = 1; cols <= n; cols++) {
        NSInteger rows = (n + cols - 1) / cols;
        // The tighter of the two constraints, so that every row and column
        // fits. tileH = tileW * 0.65.
        CGFloat byWidth  = (availW - L.gap*(cols-1)) / cols;
        CGFloat byHeight = ((availH - L.gap*(rows-1)) / rows - kCellBandsH) / 0.65;
        CGFloat tileW = MAX(floor(MIN(full, MIN(byWidth, byHeight))), (CGFloat)60);
        if (tileW > L.tileW ||
            (tileW == L.tileW && labs(cols - landscape) < labs(L.cols - landscape))) {
            L.tileW = tileW;
            L.cols  = cols;
        }
    }

    NSInteger rows = (n + L.cols - 1) / L.cols;
    L.tileH = L.tileW * 0.65;
    L.cellH = L.tileH + kCellBandsH;
    L.panel = NSMakeSize(2*L.margin + L.cols*L.tileW + (L.cols-1)*L.gap,
                         insetH + rows*L.cellH + (rows-1)*L.gap);
    // Top-anchored: the first row's top sits at the top margin and rows grow
    // downward. Keeps the grid pinned up-and-left so closing tiles never
    // recenters the survivors.
    L.topY = L.panel.height - L.margin;
    return L;
}

@implementation GFPanelView

- (BOOL)isFlipped { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

// Image rect for tile i. The app-name band sits below it, the title and button
// bands above; cellRectForIndex: covers all of them.
- (NSRect)imageRectForIndex:(NSInteger)i layout:(gf_layout_t)L {
    NSInteger row = i / L.cols;
    NSInteger col = i % L.cols;
    CGFloat x = L.margin + col*(L.tileW + L.gap);
    CGFloat y = L.topY - (row+1)*L.cellH - row*L.gap;
    return NSMakeRect(x, y + kAppBandH + kThumbPad, L.tileW, L.tileH);
}

- (NSRect)cellRectForIndex:(NSInteger)i layout:(gf_layout_t)L {
    NSRect r = [self imageRectForIndex:i layout:L];
    return NSMakeRect(r.origin.x, r.origin.y - kAppBandH - kThumbPad,
                      r.size.width, r.size.height + kCellBandsH);
}

/*
 * gf_buttonShown — whether cells show a button, per the user's settings.
 *
 * Inputs:
 *   button — the button to ask about
 *
 * Output:
 *   YES if it is drawn and clickable. Close always is.
 */
static BOOL gf_buttonShown(gf_button_t button) {
    switch (button) {
    case GF_BUTTON_CLOSE:   return YES;
    case GF_BUTTON_TILE:    return atomic_load(&gShowTileButton) != 0;
    case GF_BUTTON_CASCADE: return atomic_load(&gShowFocusButton) != 0;
    default:                return NO;
    }
}

/*
 * rectForButton:index:layout: — one button's rect in a cell's button band.
 *
 * Inputs:
 *   button — a button that is shown
 *   i      — cell index
 *   L      — layout the cell is drawn with
 *
 * Output:
 *   The button's square. The gap between buttons narrows on very small cells
 *   so that all of them still fit across the thumbnail.
 */
- (NSRect)rectForButton:(gf_button_t)button index:(NSInteger)i layout:(gf_layout_t)L {
    int slot = 0;
    for (int k = 0; k < (int)button; k++) {
        if (gf_buttonShown((gf_button_t)k)) slot++;
    }
    NSRect r = [self imageRectForIndex:i layout:L];
    CGFloat d   = kButtonBandH - 4;
    CGFloat gap = MIN(kButtonGap, (L.tileW - GF_BUTTON_COUNT * d) / (GF_BUTTON_COUNT - 1));
    CGFloat bandY = NSMaxY(r) + kThumbPad + kTitleBandH + kButtonPad;
    return NSMakeRect(NSMinX(r) + slot * (d + gap),
                      bandY + (kButtonBandH - d) / 2, d, d);
}

/*
 * buttonAtPoint:index:layout: — the button of one cell under a point.
 *
 * Inputs:
 *   p — point in view coordinates
 *   i — cell index, or -1 for no cell
 *   L — layout the cell is drawn with
 *
 * Output:
 *   The button, or GF_BUTTON_NONE. Unresponsive placeholders have no buttons.
 */
- (gf_button_t)buttonAtPoint:(NSPoint)p index:(NSInteger)i layout:(gf_layout_t)L {
    if (i < 0 || self.entries[i].unresponsive) return GF_BUTTON_NONE;
    for (int k = 0; k < GF_BUTTON_COUNT; k++) {
        gf_button_t button = (gf_button_t)k;
        if (gf_buttonShown(button) &&
            NSPointInRect(p, [self rectForButton:button index:i layout:L])) {
            return button;
        }
    }
    return GF_BUTTON_NONE;
}

// Bottom-right sort toggle: two segments "Recent" | "By App".
// 58pt each with 1pt gap; 14pt from right edge (inside corner radius), 8pt from bottom.
static NSRect gf_sortToggleRect(NSRect bounds) {
    CGFloat totalW = kSortToggleSegW * 2 + kSortToggleSegGap;
    return NSMakeRect(NSMaxX(bounds) - totalW - kSortToggleRightInset,
                      kSortToggleInset, totalW, kSortToggleH);
}

- (NSInteger)indexAtPoint:(NSPoint)p layout:(gf_layout_t)L {
    NSInteger n = self.entries.count;
    for (NSInteger i = 0; i < n; i++) {
        if (NSPointInRect(p, [self cellRectForIndex:i layout:L])) return i;
    }
    return -1;
}

- (NSInteger)indexAtPoint:(NSPoint)p {
    return [self indexAtPoint:p layout:self.gridLayout];
}

// Dirty just the previous-selected and new-selected cells (plus highlight
// outset) instead of the whole panel. Cuts hover-driven CPU significantly.
- (void)updateSelection:(NSInteger)idx {
    NSInteger prev = self.selected;
    if (prev == idx) return;
    self.selected = idx;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    if (prev >= 0 && prev < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cellRectForIndex:prev layout:L], -kSelectionHalo, -kSelectionHalo)];
    }
    if (idx >= 0 && idx < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cellRectForIndex:idx layout:L], -kSelectionHalo, -kSelectionHalo)];
    }
}

// Cached drawing attributes — these dictionaries are immutable and used on
// every draw, so allocating them per frame (with mouseMoved hammering
// drawRect:) wastes a lot of autoreleased objects.
static NSDictionary *gTitleAttrs    = nil;
static NSDictionary *gAppAttrs      = nil;
static NSDictionary *gBadgeAttrs    = nil;
static NSDictionary *gWarnAttrs     = nil;
static void gf_initDrawAttrs(void) {
    if (gTitleAttrs) return;
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    para.alignment = NSTextAlignmentCenter;
    // Window titles lose their middle instead: what tells two windows of one
    // app apart is often at the end.
    NSMutableParagraphStyle *titlePara = [para mutableCopy];
    titlePara.lineBreakMode = NSLineBreakByTruncatingMiddle;
    gTitleAttrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName: [NSColor labelColor],
        NSParagraphStyleAttributeName:  titlePara,
    };
    gAppAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:11],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
        NSParagraphStyleAttributeName:  para,
    };
    gBadgeAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
    };
    gWarnAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor systemRedColor],
    };
}

/*
 * gf_drawGlyphButton — draw a round dark button with a glyph in it.
 *
 * Inputs:
 *   glyph — the symbol to center in the button
 *   r     — the button's square
 *   color — glyph color
 */
static void gf_drawGlyphButton(NSString *glyph, NSRect r, NSColor *color) {
    [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:r.size.width * 0.62],
        (id)kCTForegroundColorAttributeName: (id)color.CGColor,
    };
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
        [[NSAttributedString alloc] initWithString:glyph attributes:attrs]);
    // Center the shape itself. Its line box has uneven space around it, by an
    // amount that differs from glyph to glyph.
    CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSaveGState(ctx);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx, NSMidX(r) - CGRectGetMidX(ink),
                                  NSMidY(r) - CGRectGetMidY(ink));
    CTLineDraw(line, ctx);
    CGContextRestoreGState(ctx);
    CFRelease(line);
}

/*
 * colorForButton:index: — symbol color for one button: white, or the button's
 * own color while the pointer is over it.
 *
 * Inputs:
 *   button — the button being drawn
 *   i      — cell index
 *
 * Output:
 *   The color to draw its symbol in.
 */
- (NSColor *)colorForButton:(gf_button_t)button index:(NSInteger)i {
    if (button == self.hoverButton && i == self.hoverIndex) {
        switch (button) {
        case GF_BUTTON_CLOSE:   return [NSColor systemRedColor];
        case GF_BUTTON_TILE:    return [NSColor systemBlueColor];
        case GF_BUTTON_CASCADE: return [NSColor systemGreenColor];
        default:                break;
        }
    }
    return [NSColor colorWithWhite:1.0 alpha:0.95];
}

/*
 * gf_drawAppBand — draw the app's icon and name, centered together in the band
 * below a thumbnail. A name too long for the band is truncated; the icon keeps
 * its size.
 *
 * Inputs:
 *   name — application name, may be empty
 *   icon — application icon, or nil to draw the name alone
 *   band — the band's rect
 */
static void gf_drawAppBand(NSString *name, NSImage *icon, NSRect band) {
    CGFloat iconW = icon ? kAppIconSide + kAppIconGap : 0;
    NSSize text = [name sizeWithAttributes:gAppAttrs];
    CGFloat textW = MIN(ceil(text.width), band.size.width - iconW);
    CGFloat x = round(NSMidX(band) - (iconW + textW) / 2);
    if (icon) {
        [icon drawInRect:NSMakeRect(x, NSMidY(band) - kAppIconSide / 2,
                                    kAppIconSide, kAppIconSide)
                fromRect:NSZeroRect
               operation:NSCompositingOperationSourceOver
                fraction:1.0];
    }
    CGFloat textH = ceil(text.height);
    [name drawInRect:NSMakeRect(x + iconW, round(NSMidY(band) - textH / 2), textW, textH)
      withAttributes:gAppAttrs];
}

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:14 yRadius:14];
    [[[NSColor windowBackgroundColor] colorWithAlphaComponent:0.92] setFill];
    [bg fill];

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    gf_initDrawAttrs();

    for (NSInteger i = 0; i < n; i++) {
        // Skip cells outside the dirty rect. Combined with cell-scoped dirty
        // marking in updateSelection:, this keeps mouseMoved redraws cheap.
        NSRect outsetCell = NSInsetRect([self cellRectForIndex:i layout:L], -kSelectionHalo, -kSelectionHalo);
        if (!NSIntersectsRect(outsetCell, dirty)) continue;

        NSRect imgR   = [self imageRectForIndex:i layout:L];
        NSRect appR   = NSMakeRect(imgR.origin.x, imgR.origin.y - kAppBandH - kThumbPad,
                                   imgR.size.width, kAppBandH);
        NSRect titleR = NSMakeRect(imgR.origin.x, NSMaxY(imgR) + kThumbPad,
                                   imgR.size.width, kTitleBandH);

        GFEntry *e = self.entries[i];

        if (i == self.selected) {
            NSRect hi = NSInsetRect([self cellRectForIndex:i layout:L], -kSelectionHalo, -kSelectionHalo);
            NSBezierPath *h = [NSBezierPath bezierPathWithRoundedRect:hi xRadius:10 yRadius:10];
            [[[NSColor controlAccentColor] colorWithAlphaComponent:0.55] setFill];
            [h fill];
        }

        if (e.image) {
            NSSize is = e.image.size;
            NSSize ds;
            if (e.thumbLoaded) {
                CGFloat scale = MIN(imgR.size.width/is.width, imgR.size.height/is.height);
                ds = NSMakeSize(is.width*scale, is.height*scale);
            } else {
                CGFloat side = MIN(64.0, MIN(imgR.size.width, imgR.size.height) - 8);
                if (side < 16) side = 16;
                ds = NSMakeSize(side, side);
            }
            NSRect dr = NSMakeRect(imgR.origin.x + (imgR.size.width - ds.width)/2,
                                   imgR.origin.y + (imgR.size.height - ds.height)/2,
                                   ds.width, ds.height);
            [e.image drawInRect:dr fromRect:NSZeroRect
                      operation:NSCompositingOperationSourceOver fraction:e.unresponsive ? 0.7 : 1.0];
            if (e.unresponsive) {
                [@"not responding"
                    drawAtPoint:NSMakePoint(imgR.origin.x+4, imgR.origin.y+4)
                 withAttributes:gWarnAttrs];
            } else if (e.minimized) {
                [@"minimized"
                    drawAtPoint:NSMakePoint(imgR.origin.x+4, imgR.origin.y+4)
                 withAttributes:gBadgeAttrs];
            }
        }

        NSString *label = e.title.length > 0 ? e.title : e.appName;
        if (e.parent) label = [@"★ " stringByAppendingString:label];
        [label drawInRect:titleR withAttributes:gTitleAttrs];
        gf_drawAppBand(e.appName, e.appIcon, appR);

        // Buttons: drawn for everything except unresponsive placeholders.
        if (!e.unresponsive) {
            NSRect closeR = [self rectForButton:GF_BUTTON_CLOSE index:i layout:L];
            NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:closeR];
            [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
            [circle fill];
            [[self colorForButton:GF_BUTTON_CLOSE index:i] setStroke];
            NSBezierPath *cross = [NSBezierPath bezierPath];
            cross.lineWidth = 1.5;
            cross.lineCapStyle = NSLineCapStyleRound;
            CGFloat pad = closeR.size.width * 0.30;
            [cross moveToPoint:NSMakePoint(NSMinX(closeR) + pad, NSMinY(closeR) + pad)];
            [cross lineToPoint:NSMakePoint(NSMaxX(closeR) - pad, NSMaxY(closeR) - pad)];
            [cross moveToPoint:NSMakePoint(NSMaxX(closeR) - pad, NSMinY(closeR) + pad)];
            [cross lineToPoint:NSMakePoint(NSMinX(closeR) + pad, NSMaxY(closeR) - pad)];
            [cross stroke];

            if (gf_buttonShown(GF_BUTTON_TILE)) {
                gf_drawGlyphButton(@"⊞",
                    [self rectForButton:GF_BUTTON_TILE index:i layout:L],
                    [self colorForButton:GF_BUTTON_TILE index:i]);
            }
            if (gf_buttonShown(GF_BUTTON_CASCADE)) {
                gf_drawGlyphButton(@"⧉",
                    [self rectForButton:GF_BUTTON_CASCADE index:i layout:L],
                    [self colorForButton:GF_BUTTON_CASCADE index:i]);
            }
        }
    }

    // Sort toggle — bottom-right corner, two segments: "Recent" | "By App".
    {
        NSRect tr = gf_sortToggleRect(b);
        CGFloat segW = (tr.size.width - 1) / 2;
        int sortMode = gf_getSortMode();

        // Outer pill background
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:tr
                                                             xRadius:tr.size.height / 2
                                                             yRadius:tr.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.12] setFill];
        [pill fill];

        // Active segment highlight
        NSRect activeR = NSMakeRect(tr.origin.x + sortMode * (segW + 1),
                                    tr.origin.y, segW, tr.size.height);
        NSBezierPath *activePill = [NSBezierPath bezierPathWithRoundedRect:activeR
                                                                   xRadius:activeR.size.height / 2
                                                                   yRadius:activeR.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.30] setFill];
        [activePill fill];

        NSString *segLabels[2] = {@"Recent", @"By App"};
        for (int s = 0; s < 2; s++) {
            NSRect segR = NSMakeRect(tr.origin.x + s * (segW + 1),
                                     tr.origin.y, segW, tr.size.height);
            BOOL isActive = (s == sortMode);
            NSDictionary *ta = @{
                NSFontAttributeName: [NSFont systemFontOfSize:10],
                NSForegroundColorAttributeName: isActive
                    ? [NSColor secondaryLabelColor]
                    : [NSColor tertiaryLabelColor],
            };
            NSSize ts = [segLabels[s] sizeWithAttributes:ta];
            [segLabels[s] drawAtPoint:NSMakePoint(NSMidX(segR) - ts.width  / 2,
                                                   NSMidY(segR) - ts.height / 2 + 0.5)
                       withAttributes:ta];
        }
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.trackingArea) [self removeTrackingArea:self.trackingArea];
    NSTrackingAreaOptions opts = NSTrackingMouseMoved
                               | NSTrackingMouseEnteredAndExited
                               | NSTrackingActiveAlways
                               | NSTrackingInVisibleRect;
    self.trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                     options:opts
                                                       owner:self
                                                    userInfo:nil];
    [self addTrackingArea:self.trackingArea];
}

/*
 * moveHoverTo:index: — change which button is drawn as hovered, and redraw
 * only the buttons whose look changed.
 *
 * Inputs:
 *   button — button under the pointer, or GF_BUTTON_NONE
 *   i      — the cell it is in; ignored for GF_BUTTON_NONE
 */
- (void)moveHoverTo:(gf_button_t)button index:(NSInteger)i {
    gf_button_t prev = self.hoverButton;
    NSInteger prevIndex = self.hoverIndex;
    if (prev == button && (button == GF_BUTTON_NONE || prevIndex == i)) return;
    self.hoverButton = button;
    self.hoverIndex  = i;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    if (prev != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rectForButton:prev index:prevIndex layout:L]];
    }
    if (button != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rectForButton:button index:i layout:L]];
    }
}

/*
 * mouseExited: — clear the button hover when the pointer leaves the panel.
 *
 * Inputs:
 *   e — the exit event (unused)
 */
- (void)mouseExited:(NSEvent *)e {
    [self moveHoverTo:GF_BUTTON_NONE index:-1];
}

- (void)mouseMoved:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    [self moveHoverTo:[self buttonAtPoint:p index:idx layout:self.gridLayout]
                index:idx];
    if (idx >= 0 && idx != self.selected) {
        // Drive selection through the switcher so state stays consistent;
        // it calls back into gf_updateSelection to redraw.
        gfSetSelection((int)idx);
    }
}

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];

    // Sort toggle hit-test: check before tiles so clicks on the toggle
    // don't fall through to whatever tile happens to be at that position.
    {
        NSRect tr = gf_sortToggleRect(self.bounds);
        if (NSPointInRect(p, tr)) {
            CGFloat segW = (tr.size.width - 1) / 2;
            NSRect seg1R = NSMakeRect(tr.origin.x + segW + 1, tr.origin.y, segW, tr.size.height);
            int clicked = NSPointInRect(p, seg1R) ? 1 : 0;
            if (clicked != gf_getSortMode()) {
                gfToggleSort();
            }
            return;
        }
    }

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    NSInteger idx = [self indexAtPoint:p layout:L];
    if (idx < 0) return;
    // A click on a button acts on the window; anywhere else commits to it.
    switch ([self buttonAtPoint:p index:idx layout:L]) {
    case GF_BUTTON_CLOSE:   gfOnClose((int)idx);                     return;
    case GF_BUTTON_TILE:    gfOnFocus((int)idx, GF_ARRANGE_TILE);    return;
    case GF_BUTTON_CASCADE: gfOnFocus((int)idx, GF_ARRANGE_CASCADE); return;
    default:                break;
    }
    gfSetSelection((int)idx);
    gfOnCommit();
}

@end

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

// Rebuild the override rule list and icon cache from NSUserDefaults.
// Must be called on the main thread. Sets gOverrideRules / gOverrideIconCache
// to nil when overrides are disabled, making gf_applyOverride a no-op.
static void gf_reloadOverrideRules(void) {
    if (!atomic_load(&gOverridesEnabled)) {
        gOverrideRules     = nil;
        gOverrideIconCache = nil;
        return;
    }
    NSArray *saved = [[NSUserDefaults standardUserDefaults]
        arrayForKey:@"OverrideRules"] ?: @[];
    NSMutableDictionary *cache = [NSMutableDictionary dictionary];
    for (NSDictionary *rule in saved) {
        NSString *path = rule[@"iconPath"];
        if (path.length > 0 && !cache[path]) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            if (img) cache[path] = img;
        }
    }
    gOverrideRules     = [saved copy];
    gOverrideIconCache = cache;
}

// Apply the first matching override rule to ge. No-op (single nil check)
// when overrides are disabled. Matches against ge.title (the window title).
// Sets ge.appName and/or ge.image and ge.appIcon; sets ge.thumbLoaded=NO for icon overrides
// so the image renders centered at icon size rather than stretched.
static void gf_applyOverride(GFEntry *ge) {
    if (!gOverrideRules) return;
    for (NSDictionary *rule in gOverrideRules) {
        NSString *match = rule[@"matchString"];
        if (match.length == 0) continue;
        BOOL hit;
        if ([rule[@"matchType"] isEqualToString:@"exact"]) {
            hit = [ge.title isEqualToString:match];
        } else {
            hit = [ge.title rangeOfString:match
                                  options:NSCaseInsensitiveSearch].location != NSNotFound;
        }
        if (!hit) continue;
        NSString *name = rule[@"displayName"];
        if (name.length > 0) ge.appName = name;
        NSString *path = rule[@"iconPath"];
        if (path.length > 0) {
            NSImage *img = gOverrideIconCache[path];
            if (img) { ge.image = ge.appIcon = img; ge.thumbLoaded = NO; }
        }
        break;
    }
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

/*
 * gf_fitThumbsToScreens — size thumbnail captures for the attached displays.
 *
 * Sets gThumbMaxPx to the pixel width of the largest tile any of them can
 * show. When that grows, the cached thumbnails are marked stale so the next
 * refresh captures them again at the new size. Main thread only.
 */
static void gf_fitThumbsToScreens(void) {
    CGFloat maxPx = kMinFullTileW;
    for (NSScreen *s in [NSScreen screens]) {
        maxPx = MAX(maxPx, gf_fullTileWidth(s) * s.backingScaleFactor);
    }
    int px = (int)ceil(maxPx);
    if (px > atomic_exchange(&gThumbMaxPx, px)) [gThumbAge removeAllObjects];
}

// Main-thread only. Kick off background thumbnail refresh for any cache
// misses or stale entries. Each completion path updates the live panel.
static void gf_fireCaptureRefresh(NSArray<GFEntry *> *items) {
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
static void gf_cancelThumbPurge(void) {
    if (gThumbPurgeTimer) {
        [gThumbPurgeTimer invalidate];
        gThumbPurgeTimer = nil;
    }
}

static void gf_scheduleThumbPurge(void) {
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

// =========================================================================
// Activation
// =========================================================================

// Sends the app at `pid` a reopen Apple event (kAEReopenApplication) — exactly
// what a Dock-icon click delivers. An app with no open windows responds by
// creating its default window; one that already has windows just comes forward.
static void gf_sendReopen(pid_t pid) {
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor
        descriptorWithDescriptorType:typeKernelProcessID
                                bytes:&pid
                               length:sizeof(pid)];
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor
        appleEventWithEventClass:kCoreEventClass
                         eventID:kAEReopenApplication
                targetDescriptor:target
                        returnID:kAutoGenerateReturnID
                   transactionID:kAnyTransactionID];
    [event sendEventWithOptions:NSAppleEventSendNoReply timeout:0 error:NULL];
}

void gf_activateWindow(void *axRefPtr, int pid, int minimized, int windowless) {
    // No AX ref: an unresponsive-app or windowless placeholder. Bring the app
    // forward, and for windowless apps also reopen so they surface a window.
    if (!axRefPtr) {
        if (pid <= 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:(pid_t)pid];
                [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                if (windowless) gf_sendReopen((pid_t)pid);
            }
        });
        return;
    }
    AXUIElementRef w = (AXUIElementRef)axRefPtr;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            // Push to the MRU front immediately, before activation. We can't
            // rely on the notification path here: switching between windows
            // of the already-frontmost app fires no NSWorkspace notification,
            // and the AX kAXFocusedWindowChangedNotification arrives async
            // (sometimes after the user's next hotkey press). Doing it
            // eagerly makes quick toggle behave correctly.
            // Record the push so appActivated: can detect stale AX queries.
            CGWindowID winID = 0;
            _AXUIElementGetWindow(w, &winID);
            if (winID != 0) {
                gLastEagerPushWinID = winID;
                gLastEagerPushTime  = CFAbsoluteTimeGetCurrent();
                gf_pushMRU(winID);
                gf_captureAsync(winID);
            }

            if (minimized) {
                AXUIElementSetAttributeValue(w, kAXMinimizedAttribute, kCFBooleanFalse);
            }
            AXUIElementSetAttributeValue(w, kAXMainAttribute,    kCFBooleanTrue);
            AXUIElementSetAttributeValue(w, kAXFocusedAttribute, kCFBooleanTrue);
            AXUIElementPerformAction(w, kAXRaiseAction);
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:(pid_t)pid];
            [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            CFRelease(w);
        }
    });
}

void gf_closeWindow(void *axRefPtr) {
    if (!axRefPtr) return;
    // Retain because the caller may release its own reference before this
    // block runs. Off the main thread: an app that asks "save?" answers the
    // press only once the user has, and the hotkey must work meanwhile.
    AXUIElementRef w = (AXUIElementRef)CFRetain((CFTypeRef)axRefPtr);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            AXUIElementRef closeBtn = NULL;
            AXError err = AXUIElementCopyAttributeValue(
                w, kAXCloseButtonAttribute, (CFTypeRef *)&closeBtn);
            if (err == kAXErrorSuccess && closeBtn) {
                AXUIElementPerformAction(closeBtn, kAXPressAction);
                CFRelease(closeBtn);
            }
            CFRelease(w);
        }
    });
}

void gf_quitApp(int pid) {
    if (pid <= 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSRunningApplication *app = [NSRunningApplication
                runningApplicationWithProcessIdentifier:(pid_t)pid];
            [app terminate];
        }
    });
}

int gf_getSortMode(void) {
    return atomic_load(&gSortByApp);
}

int gf_getMinimizedLast(void) {
    return atomic_load(&gMinimizedLast);
}

int gf_toggleSortMode(void) {
    int next = atomic_load(&gSortByApp) ? 0 : 1;
    atomic_store(&gSortByApp, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO) forKey:@"SortByApp"];
    return next;
}

// qsort comparator: ascending by zOrder (frontmost first).
static int gf_cmpZOrder(const void *a, const void *b) {
    int za = ((const gf_window_t *)a)->zOrder;
    int zb = ((const gf_window_t *)b)->zOrder;
    return (za > zb) - (za < zb);
}

/*
 * gf_cmpRecency — qsort comparator: most recently used first, whether or not
 * the window is minimized. Windows never used fall back to zOrder.
 *
 * Inputs:
 *   a, b — gf_window_t entries
 *
 * Output:
 *   Negative, zero or positive, as qsort expects.
 */
static int gf_cmpRecency(const void *a, const void *b) {
    int ra = ((const gf_window_t *)a)->mruRank;
    int rb = ((const gf_window_t *)b)->mruRank;
    return ra != rb ? (ra > rb) - (ra < rb) : gf_cmpZOrder(a, b);
}

void gf_minimizeAll(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *w = gf_enumerateWindows(&n, 0);
            if (!w) return;
            gf_muteMRU();
            for (int i = 0; i < n; i++) {
                if (!w[i].minimized && w[i].axRef) {
                    AXUIElementSetAttributeValue(
                        (AXUIElementRef)w[i].axRef,
                        kAXMinimizedAttribute, kCFBooleanTrue);
                    gf_muteMRU();   // re-arm; the storm outlives the loop
                }
                free(w[i].title);
                free(w[i].appName);
                if (w[i].axRef) gf_release(w[i].axRef);
            }
            free(w);
        }
    });
}

// =========================================================================
// Bulk window placement (cascade / tile)
// =========================================================================

// Placement writes go to the window element, not the application element:
// AXUIElementSetMessagingTimeout applies only to the object it is called on
// ("not for other accessibility objects that are equal to it"), so the old
// code — which created a throwaway AXUIElementCreateApplication ref, set 2.0s
// on it, and released it — never actually raised the timeout on anything we
// wrote to. Placement is user-initiated and can afford to wait: a busy app
// (Firefox mid-render, Electron on a heavy page) needs far longer than the
// 0.1s enumeration budget to service a resize.
static const float kAXPlaceTimeout = 2.0f;      // seconds

// A frame has landed when both axes are within this many points of target.
// Apps routinely round to their own content grid (Terminal snaps to character
// cells), so an exact match is not a reachable goal.
static const CGFloat kPlaceTolerance = 2.0;

// The most a window may exceed its target size and still be taken for one that
// rounded up to its content grid, which asking for a little less cures. Beyond
// this the app is refusing the size (a minimum or fixed size).
static const CGFloat kPlaceMaxRounding = 40.0;

// Write / read-back / rewrite budget per window. Converged windows return on
// the first or second attempt; the backoff only gets paid by windows that are
// still settling.
static const int        kPlaceAttempts  = 8;
static const useconds_t kPlaceSettleUS  = 50 * 1000;

// How long to wait for an animated state change (un-minimize, full-screen
// exit) to finish. A full-screen exit is a Space transition and is the slow
// one, at roughly a second.
static const useconds_t kPlaceTransitionUS = 1500 * 1000;

// Z-order sweep: how long to wait for a pending app activation to land, the
// gap between individual raises, and how many times to re-sweep if the stack
// still reads back wrong. See gf_restoreZOrder.
static const useconds_t kRaiseActivateUS = 800 * 1000;
static const useconds_t kRaiseStepUS     =  25 * 1000;
static const int        kRaisePasses     = 3;

// Serial queue for the placement loop. It must not run on the main queue: it
// sleeps between retries and issues synchronous AX round-trips that can each
// take hundreds of milliseconds. Serial so two cascades fired in quick
// succession queue up instead of interleaving AX writes to the same windows.
static dispatch_queue_t gf_placeQueue(void) {
    static dispatch_queue_t q;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.gofish.place", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

// Cascade staircase parameters. Computed once on the main thread (NSScreen and
// NSEvent are main-thread affine) and consumed by the placement worker.
typedef struct {
    CGFloat startX, startY;   // AX-space top-left of the target visible area
    CGFloat offset;           // per-step diagonal shift
    int     maxStep;          // steps before the staircase wraps
    CGSize  size;             // uniform window size
} gf_cascade_geom_t;

// One window queued for placement. Built on the main thread from the
// enumeration snapshot (which is freed immediately afterwards), handed to the
// placement queue, then to the completion block, which owns and frees it.
typedef struct {
    AXUIElementRef ax;          // retained +1
    pid_t          pid;
    CGWindowID     wid;         // 0 if unknown; used to verify the final stack
    int            minimized;   // was minimized at enumeration time
    int            hidden;      // owning app was hidden (Cmd-H) at enumeration time
    char          *label;       // malloc'd "App — Title", for diagnostics
} gf_place_item_t;

/*
 * gf_targetArea — visible area of the screen under the mouse, where bulk
 * placement arranges windows.
 *
 * Output:
 *   The area in AX coordinates: y-down with the origin at the primary
 *   screen's top-left, converted from AppKit's y-up bottom-left space.
 *
 * Must be called on the main thread.
 */
static CGRect gf_targetArea(void) {
    NSPoint cursor = [NSEvent mouseLocation];
    NSScreen *screen = [NSScreen mainScreen];
    for (NSScreen *s in [NSScreen screens]) {
        if (NSPointInRect(cursor, s.frame)) { screen = s; break; }
    }
    NSRect vf = screen.visibleFrame;

    // The AX-primary screen is the one whose AppKit origin is (0,0) — not
    // necessarily firstObject, especially after a monitor change.
    CGFloat primaryH = [NSScreen mainScreen].frame.size.height;
    for (NSScreen *ps in [NSScreen screens])
        if (ps.frame.origin.x == 0.0 && ps.frame.origin.y == 0.0)
            { primaryH = ps.frame.size.height; break; }

    return CGRectMake(vf.origin.x, primaryH - NSMaxY(vf),
                      vf.size.width, vf.size.height);
}

/*
 * gf_cascadeGeometry — staircase parameters for a target area.
 *
 * Inputs:
 *   area — area to cascade in, from gf_targetArea
 *
 * Output:
 *   Parameters in AX coordinates.
 */
static gf_cascade_geom_t gf_cascadeGeometry(CGRect area) {
    gf_cascade_geom_t g;
    g.startX = area.origin.x;
    g.startY = area.origin.y;
    g.offset = 32.0;
    // Wrap the staircase before it pushes windows off the visible area,
    // leaving ~300pt of vertical room for the trailing window's content.
    CGFloat budget = MAX(area.size.height - 300.0, g.offset * 2);
    g.maxStep = MAX(1, (int)(budget / g.offset));
    // Uniform target size: 75% of the visible area, clamped so windows aren't
    // huge on big displays or unusable on small ones.
    g.size.width  = MIN(MAX(area.size.width  * 0.75, 480.0), 1600.0);
    g.size.height = MIN(MAX(area.size.height * 0.75, 320.0), 1000.0);
    return g;
}

/*
 * gf_cascadeRect — target frame for one rung of the staircase.
 *
 * Inputs:
 *   g    — staircase parameters, must not be NULL
 *   step — rung index; wraps at g->maxStep
 *
 * Output:
 *   The target frame in AX coordinates.
 */
static CGRect gf_cascadeRect(const gf_cascade_geom_t *g, int step) {
    int s = step % g->maxStep;
    return CGRectMake(g->startX + g->offset * s, g->startY + g->offset * s,
                      g->size.width, g->size.height);
}

/*
 * gf_tileColumns — number of columns in a tiled grid.
 *
 * The grid is as close to square as the count allows, with the extra column
 * (or, on a portrait screen, the extra row) along the longer side.
 *
 * Inputs:
 *   area  — area to tile, from gf_targetArea
 *   count — number of windows sharing the area, must be > 0
 *
 * Output:
 *   The column count, at least 1.
 */
static int gf_tileColumns(CGRect area, int count) {
    int longer  = (int)ceil(sqrt((double)count));
    int shorter = (count + longer - 1) / longer;
    return area.size.width >= area.size.height ? longer : shorter;
}

/*
 * gf_boolAttr — read a boolean AX attribute.
 *
 * Inputs:
 *   ax   — window element, must not be NULL
 *   attr — attribute to read
 *
 * Output:
 *   The value, or NO if the app does not expose the attribute.
 */
static BOOL gf_boolAttr(AXUIElementRef ax, CFStringRef attr) {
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
 * gf_setBoolAttrAndWait — write a boolean AX attribute and wait for the app to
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
 *   timeoutUS — give up after this long
 *
 * Output:
 *   YES if the attribute read back as desired. NO on timeout, or if the app
 *   does not expose the attribute — in both cases the caller should carry on.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL gf_setBoolAttrAndWait(AXUIElementRef ax, CFStringRef attr,
                                  BOOL desired, useconds_t timeoutUS) {
    AXUIElementSetAttributeValue(ax, attr,
        desired ? kCFBooleanTrue : kCFBooleanFalse);

    const useconds_t stepUS = 40 * 1000;
    for (useconds_t waited = 0; waited <= timeoutUS; waited += stepUS) {
        CFTypeRef v = NULL;
        if (AXUIElementCopyAttributeValue(ax, attr, &v) != kAXErrorSuccess || !v)
            return NO;                  // unsupported — nothing to wait for
        BOOL now = (CFGetTypeID(v) == CFBooleanGetTypeID())
                   ? CFBooleanGetValue((CFBooleanRef)v) : NO;
        CFRelease(v);
        if (now == desired) return YES;
        usleep(stepUS);
    }
    return NO;
}

/*
 * gf_unhideAppAndWait — bring a hidden (Cmd-H) app back on screen.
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
 *   timeoutUS — give up after this long
 *
 * Output:
 *   YES if the app is visible (including when it never was hidden), NO on
 *   timeout or if the process has gone away.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL gf_unhideAppAndWait(pid_t pid, useconds_t timeoutUS) {
    NSRunningApplication *app =
        [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) return NO;
    if (!app.hidden) return YES;
    [app unhide];

    const useconds_t stepUS = 40 * 1000;
    for (useconds_t waited = 0; waited <= timeoutUS; waited += stepUS) {
        if (!app.hidden) return YES;
        usleep(stepUS);
    }
    fprintf(stderr, "go_fish place: app pid %d never unhid\n", (int)pid);
    return NO;
}

/*
 * gf_readFrame — read a window's current AX position and size.
 *
 * Inputs:
 *   ax  — window element, must not be NULL
 *   out — receives the frame in AX coordinates on success, must not be NULL
 *
 * Output:
 *   YES if both attributes were read, NO otherwise (*out left untouched).
 */
static BOOL gf_readFrame(AXUIElementRef ax, CGRect *out) {
    CFTypeRef posRef = NULL, szRef = NULL;
    AXUIElementCopyAttributeValue(ax, kAXPositionAttribute, &posRef);
    AXUIElementCopyAttributeValue(ax, kAXSizeAttribute, &szRef);

    BOOL ok = NO;
    CGPoint pt; CGSize sz;
    if (posRef && szRef &&
        CFGetTypeID(posRef) == AXValueGetTypeID() &&
        CFGetTypeID(szRef)  == AXValueGetTypeID() &&
        AXValueGetValue((AXValueRef)posRef, kAXValueCGPointType, &pt) &&
        AXValueGetValue((AXValueRef)szRef,  kAXValueCGSizeType,  &sz)) {
        *out = CGRectMake(pt.x, pt.y, sz.width, sz.height);
        ok = YES;
    }
    if (posRef) CFRelease(posRef);
    if (szRef)  CFRelease(szRef);
    return ok;
}

/*
 * gf_growShrink — how much less than the target to ask for on one axis, after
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
static CGFloat gf_growShrink(CGFloat shrink, CGFloat actual, CGFloat target) {
    CGFloat over = actual - target;
    if (over <= 0.5 || over > kPlaceMaxRounding || shrink > kPlaceMaxRounding) {
        return shrink;
    }
    return shrink * 2 + over;
}

/*
 * gf_placeWindow — force one window to a target frame, tolerating apps that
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
 * gf_growShrink).
 *
 * Inputs:
 *   ax     — window element with the placement messaging timeout already
 *            applied (see gf_restoreForPlacement); must not be NULL
 *   target — desired frame in AX coordinates
 *   fit_height — YES if the window must not end up taller than the target; NO
 *            to accept the app's own rounding. The width always has to fit
 *   label  — "App — Title" for diagnostics, may be NULL
 *
 * Output:
 *   YES once the origin sits within kPlaceTolerance of target. NO if position
 *   is not settable or the frame never converged. Size is best-effort: a
 *   window with a fixed or clamped size still counts as placed once its origin
 *   lands and its size stops changing.
 *
 * Must not be called on the main thread: it sleeps between attempts.
 */
static BOOL gf_placeWindow(AXUIElementRef ax, CGRect target, BOOL fit_height,
                           const char *label) {
    Boolean posSettable = false;
    AXError serr = AXUIElementIsAttributeSettable(ax, kAXPositionAttribute,
                                                  &posSettable);
    if (serr != kAXErrorSuccess || !posSettable) {
        fprintf(stderr,
            "go_fish place: skipping \"%s\" — position not settable (err=%d settable=%d)\n",
            label ?: "", (int)serr, (int)posSettable);
        return NO;
    }
    Boolean szSettable = false;
    AXError szerr = AXUIElementIsAttributeSettable(ax, kAXSizeAttribute,
                                                   &szSettable);
    if (szerr != kAXErrorSuccess || !szSettable) {
        fprintf(stderr,
            "go_fish place: size not settable for \"%s\" (err=%d settable=%d)\n",
            label ?: "", (int)szerr, (int)szSettable);
    }

    CGSize lastSize = CGSizeMake(-1.0, -1.0);
    CGSize shrink = CGSizeZero;
    for (int attempt = 0; attempt < kPlaceAttempts; attempt++) {
        // Size first: shrinking before the move keeps an oversized window from
        // having its new position clamped back onto the screen.
        if (szSettable) {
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
        if (gf_readFrame(ax, &now)) {
            BOOL originOK =
                fabs(now.origin.x - target.origin.x) <= kPlaceTolerance &&
                fabs(now.origin.y - target.origin.y) <= kPlaceTolerance;
            BOOL onTarget =
                fabs(now.size.width  - target.size.width)  <= kPlaceTolerance &&
                fabs(now.size.height - target.size.height) <= kPlaceTolerance;
            BOOL settled =
                fabs(now.size.width  - lastSize.width)  <= kPlaceTolerance &&
                fabs(now.size.height - lastSize.height) <= kPlaceTolerance;
            // Only a settled size says how the app rounds; before that the
            // window may still be at its old frame.
            CGSize next = shrink;
            if (szSettable && (onTarget || settled)) {
                next.width  = gf_growShrink(shrink.width,  now.size.width,
                                            target.size.width);
                if (fit_height) {
                    next.height = gf_growShrink(shrink.height, now.size.height,
                                                target.size.height);
                }
            }
            // The app has the final say on size: a fixed-size window, or one
            // whose minimum exceeds our target, reports the same wrong size
            // every attempt. Once asking for less is no use either, take it
            // as final.
            if (originOK && (onTarget || settled) &&
                CGSizeEqualToSize(next, shrink)) return YES;
            shrink = next;
            lastSize = now.size;
        }
        usleep(kPlaceSettleUS * (attempt + 1));
    }

    fprintf(stderr,
        "go_fish place: \"%s\" never settled at %.0f,%.0f %.0fx%.0f\n",
        label ?: "", target.origin.x, target.origin.y,
        target.size.width, target.size.height);
    return NO;
}

/*
 * gf_releasePlaceItem — release what one placement entry owns.
 *
 * Inputs:
 *   it — the entry, must not be NULL; its contents are invalid afterwards
 */
static void gf_releasePlaceItem(gf_place_item_t *it) {
    if (it->ax) CFRelease(it->ax);
    free(it->label);
}

/*
 * gf_freePlaceItems — release a placement list and everything it owns.
 *
 * Inputs:
 *   items — list to free, may be NULL
 *   count — number of entries
 */
static void gf_freePlaceItems(gf_place_item_t *items, int count) {
    if (!items) return;
    for (int i = 0; i < count; i++) {
        gf_releasePlaceItem(&items[i]);
    }
    free(items);
}

/*
 * gf_appendPlaceItem — add one enumerated window to a placement list.
 *
 * Inputs:
 *   items  — list with room for at least *count + 1 entries
 *   count  — current length, incremented on success
 *   w      — the enumeration entry to copy from (its axRef is retained and its
 *            strings are duplicated, so w can be freed straight afterwards)
 *   hidden — 1 if w's app was hidden; the placement worker unhides it first
 */
static void gf_appendPlaceItem(gf_place_item_t *items, int *count,
                               const gf_window_t *w, int hidden) {
    gf_place_item_t *it = &items[*count];
    it->ax        = (AXUIElementRef)CFRetain((CFTypeRef)w->axRef);
    it->pid       = (pid_t)w->pid;
    it->wid       = (CGWindowID)w->windowID;
    it->minimized = w->minimized;
    it->hidden    = hidden;
    it->label     = NULL;
    asprintf(&it->label, "%s — %s", w->appName ?: "", w->title ?: "");
    (*count)++;
}

/*
 * gf_restoreForPlacement — bring every listed window back on screen, so that
 * geometry written to it afterwards sticks.
 *
 * Inputs:
 *   items — placement list, must not be NULL
 *   count — number of entries
 *
 * Must not be called on the main thread: it sleeps.
 */
static void gf_restoreForPlacement(gf_place_item_t *items, int count) {
    for (int i = 0; i < count; i++) {
        AXUIElementRef ax = items[i].ax;
        AXUIElementSetMessagingTimeout(ax, kAXPlaceTimeout);
        gf_muteMRU();

        // Unhide first: a hidden app's windows are off screen, and
        // un-minimizing one of them unhides the app as a side effect. Cheap to
        // repeat per window: it returns at once once visible.
        if (items[i].hidden) {
            gf_unhideAppAndWait(items[i].pid, kPlaceTransitionUS);
        }
        // Ask again whether it is minimized: restoring one tab restores its
        // whole group, and writing to another tab of that group afterwards
        // would switch the window over to it.
        if (items[i].minimized && gf_boolAttr(ax, kAXMinimizedAttribute)) {
            gf_setBoolAttrAndWait(ax, kAXMinimizedAttribute, NO,
                                  kPlaceTransitionUS);
        }
        // Best effort: not every app exposes AXFullScreen.
        if (gf_boolAttr(ax, CFSTR("AXFullScreen"))) {
            gf_setBoolAttrAndWait(ax, CFSTR("AXFullScreen"), NO,
                                  kPlaceTransitionUS);
        }
    }
}

/*
 * gf_appListsWindow — whether an app still reports a window as one of its own.
 *
 * Apps leave background tabs out of this list, except while minimized.
 *
 * Inputs:
 *   it — the window to look for, must not be NULL
 *
 * Output:
 *   NO only if the app answered with a list that lacks the window.
 */
static BOOL gf_appListsWindow(const gf_place_item_t *it) {
    AXUIElementRef app = AXUIElementCreateApplication(it->pid);
    if (!app) return YES;
    AXUIElementSetMessagingTimeout(app, kAXPlaceTimeout);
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
 * gf_dropBackgroundTabs — remove entries that are tabs behind another tab.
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
static int gf_dropBackgroundTabs(gf_place_item_t *items, int count) {
    const useconds_t stepUS = 50 * 1000;
    NSDictionary<NSNumber *, NSNumber *> *onScreen = nil;
    for (useconds_t waited = 0; ; waited += stepUS) {
        gf_onScreenWindows(&onScreen);
        BOOL settled = YES;
        for (int i = 0; i < count && settled; i++) {
            settled = onScreen[@(items[i].wid)] || !gf_appListsWindow(&items[i]);
        }
        if (settled || waited >= kPlaceTransitionUS) break;
        usleep(stepUS);
    }

    int kept = 0;
    for (int i = 0; i < count; i++) {
        if (onScreen[@(items[i].wid)] || gf_appListsWindow(&items[i])) {
            items[kept++] = items[i];
        } else {
            gf_releasePlaceItem(&items[i]);
        }
    }
    return kept;
}

/*
 * gf_placeCascade — lay windows out as a staircase.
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
static int gf_placeCascade(gf_place_item_t *items, int count,
                           const gf_cascade_geom_t *g) {
    int placed = 0;
    for (int i = 0; i < count; i++) {
        gf_muteMRU();
        if (gf_placeWindow(items[i].ax, gf_cascadeRect(g, placed), YES,
                           items[i].label)) {
            placed++;
        }
    }
    return placed;
}

/*
 * gf_placeTiles — lay windows out as a grid filling an area.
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
 *   area  — area to tile, from gf_targetArea
 *
 * Output:
 *   The number of windows that landed. One that fails to settle leaves its
 *   tile empty rather than shifting the others.
 *
 * Must not be called on the main thread: it sleeps.
 */
static int gf_placeTiles(gf_place_item_t *items, int count, CGRect area) {
    int cols = gf_tileColumns(area, count);
    int rows = (count + cols - 1) / cols;
    CGFloat bottom = CGRectGetMaxY(area);
    int placed = 0;

    for (int row = rows - 1; row >= 0; row--) {
        int first  = row * cols;
        int in_row = MIN(cols, count - first);
        CGFloat share = floor((bottom - area.origin.y) / (row + 1));
        CGFloat row_h = share;

        // Two passes: the first finds the height the row's windows round to,
        // the second moves them to where a row of that height belongs. The top
        // row has a fixed height to fit, so it needs only the second.
        for (int pass = row > 0 ? 0 : 1; pass < 2; pass++) {
            CGFloat tallest = 0;
            for (int col = 0; col < in_row; col++) {
                gf_place_item_t *it = &items[count - 1 - (first + col)];
                // Round the shared edges rather than the widths, so neighbours
                // touch and the last column reaches the edge of the area.
                CGFloat x0 = round(area.size.width * col       / in_row);
                CGFloat x1 = round(area.size.width * (col + 1) / in_row);
                CGRect target = CGRectMake(area.origin.x + x0, bottom - row_h,
                                           x1 - x0, row_h);
                gf_muteMRU();
                BOOL landed = gf_placeWindow(it->ax, target, pass == 1,
                                             it->label);
                if (pass == 1) {
                    placed += landed ? 1 : 0;
                    continue;
                }
                // A height far from the share is a size limit, not rounding,
                // and must not set the height of the whole row.
                CGRect now;
                if (landed && gf_readFrame(it->ax, &now) &&
                    fabs(now.size.height - share) <= kPlaceMaxRounding) {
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
 * gf_runPlacement — arrange a prepared list of windows off the main thread.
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
 *                gf_freePlaceItems, or gf_restoreZOrder which ends by calling
 *                it)
 *
 * Output:
 *   None. Returns immediately; the work runs on gf_placeQueue.
 */
static void gf_runPlacement(gf_place_item_t *items, int count,
                            int (^place)(gf_place_item_t *list, int total),
                            void (^completion)(gf_place_item_t *, int)) {
    dispatch_async(gf_placeQueue(), ^{
        @autoreleasepool {
            // Everything is restored before anything is placed: the size of a
            // tile depends on how many real windows there turn out to be.
            gf_restoreForPlacement(items, count);
            int total = gf_dropBackgroundTabs(items, count);

            int placed = place(items, total);
            fprintf(stderr, "go_fish place: placed %d of %d\n", placed, total);

            dispatch_async(dispatch_get_main_queue(), ^{
                completion(items, total);
            });
        }
    });
}

/*
 * gf_waitForFrontmost — block until pid owns the active app.
 *
 * Inputs:
 *   pid       — process expected to be frontmost
 *   timeoutUS — give up after this long and let the caller proceed anyway
 *
 * Output:
 *   YES if pid became frontmost, NO on timeout.
 *
 * Must not be called on the main thread: it sleeps.
 */
static BOOL gf_waitForFrontmost(pid_t pid, useconds_t timeoutUS) {
    const useconds_t stepUS = 25 * 1000;
    for (useconds_t waited = 0; waited <= timeoutUS; waited += stepUS) {
        @autoreleasepool {
            NSRunningApplication *front =
                [NSWorkspace sharedWorkspace].frontmostApplication;
            if (front && front.processIdentifier == pid) return YES;
        }
        usleep(stepUS);
    }
    return NO;
}

/*
 * gf_zOrderCorrect — check the live window stack against the intended order.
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
static BOOL gf_zOrderCorrect(gf_place_item_t *items, int count) {
    CFArrayRef list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (!list) return YES;

    int prev = count;                       // last index seen, front to back
    BOOL ok = YES;
    CFIndex n = CFArrayGetCount(list);
    for (CFIndex i = 0; i < n && ok; i++) {
        NSDictionary *info =
            (__bridge NSDictionary *)CFArrayGetValueAtIndex(list, i);
        if ([info[(id)kCGWindowLayer] intValue] != 0) continue;
        CGWindowID wid = (CGWindowID)[info[(id)kCGWindowNumber] intValue];

        for (int k = 0; k < count; k++) {
            if (!items[k].wid || items[k].wid != wid) continue;
            if (k >= prev) ok = NO;         // rose above a window it sits under
            prev = k;
            break;
        }
    }
    CFRelease(list);
    return ok;
}

/*
 * gf_restoreZOrder — re-stack the placed windows back-to-front so the cascade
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
 * gf_cascadeAll), which buys the whole placement pass as slack; this function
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
static void gf_restoreZOrder(gf_place_item_t *items, int count) {
    if (count <= 0) { gf_freePlaceItems(items, count); return; }

    dispatch_async(gf_placeQueue(), ^{
        gf_waitForFrontmost(items[count - 1].pid, kRaiseActivateUS);

        // Sweep, verify, re-sweep. An app that re-orders its own windows on
        // its run loop can still land a group raise just after we passed it,
        // and the only way to know is to read the stack back.
        for (int pass = 0; pass < kRaisePasses; pass++) {
            for (int i = 0; i < count; i++) {
                @autoreleasepool {
                    gf_muteMRU();
                    AXUIElementSetAttributeValue(items[i].ax, kAXMainAttribute,
                                                 kCFBooleanTrue);
                    AXUIElementPerformAction(items[i].ax, kAXRaiseAction);
                }
                // Pace the raises: WindowServer applies them in call order,
                // but back-to-back raises leave apps that re-order on their
                // own run loop racing our next one.
                usleep(kRaiseStepUS);
            }
            if (gf_zOrderCorrect(items, count)) break;
            fprintf(stderr, "go_fish place: z-order wrong after pass %d, "
                            "re-stacking\n", pass + 1);
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            gf_freePlaceItems(items, count);
        });
    });
}

/*
 * gf_hiddenPids — pids of every regular app currently hidden (Cmd-H).
 *
 * A hidden app's windows read back as not-minimized and are absent from the
 * WindowServer's on-screen list, so the enumeration snapshot cannot tell them
 * apart from a window parked on another Space. Asking NSWorkspace separates
 * the two.
 *
 * Output:
 *   Autoreleased set of boxed pid_t. Must be called on the main thread.
 */
static NSSet<NSNumber *> *gf_hiddenPids(void) {
    NSMutableSet<NSNumber *> *out = [NSMutableSet set];
    for (NSRunningApplication *a in [NSWorkspace sharedWorkspace].runningApplications)
        if (a.hidden) [out addObject:@((int)a.processIdentifier)];
    return out;
}

/*
 * gf_hoistApp — move every entry belonging to pid to the end of the list,
 * keeping relative order within both the moved and the unmoved entries.
 *
 * items is back-to-front, so the end of the list is the top of the staircase.
 * See gf_cascadeAll for why the destination app has to sit there as one block.
 *
 * Inputs:
 *   items — placement list, must not be NULL
 *   count — number of entries
 *   pid   — the app to hoist
 */
static void gf_hoistApp(gf_place_item_t *items, int count, pid_t pid) {
    gf_place_item_t *tmp =
        (gf_place_item_t *)malloc((size_t)count * sizeof(gf_place_item_t));
    if (!tmp) return;
    int k = 0;
    for (int i = 0; i < count; i++) if (items[i].pid != pid) tmp[k++] = items[i];
    for (int i = 0; i < count; i++) if (items[i].pid == pid) tmp[k++] = items[i];
    memcpy(items, tmp, (size_t)count * sizeof(gf_place_item_t));
    free(tmp);
}

void gf_cascadeAll(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *w = gf_enumerateWindows(&n, 0);
            if (!w) return;
            gf_muteMRU();
            // Front-to-back, so the staircase can be walked in reverse below.
            qsort(w, n, sizeof(gf_window_t), gf_cmpZOrder);

            gf_cascade_geom_t g = gf_cascadeGeometry(gf_targetArea());
            NSSet<NSNumber *> *hidden = gf_hiddenPids();

            // Build the list back-to-front: the backmost window gets step 0
            // (NW corner) and each more-front window steps down-right, so the
            // frontmost is processed last and ends up on top.
            gf_place_item_t *items =
                (gf_place_item_t *)calloc((size_t)n, sizeof(gf_place_item_t));
            int count = 0;
            for (int i = n - 1; i >= 0; i--) {
                if (!w[i].axRef) continue;
                int isHidden = [hidden containsObject:@(w[i].pid)] ? 1 : 0;
                // Neither on the current screen, nor minimized, nor hidden:
                // background tabs (same-frame NSWindow behind the frontmost
                // tab) and windows on other Spaces both land here. A hidden
                // app's windows look identical from the snapshot, which is why
                // NSWorkspace is consulted rather than the snapshot alone —
                // they are cascaded, and the placement worker unhides the app.
                if (!w[i].minimized && !w[i].onScreen && !isHidden) continue;
                gf_appendPlaceItem(items, &count, &w[i], isHidden);
            }

            for (int i = 0; i < n; i++) {
                free(w[i].title);
                free(w[i].appName);
                if (w[i].axRef) gf_release(w[i].axRef);
            }
            free(w);

            if (count == 0) { free(items); return; }

            // Give the destination app the top of the staircase, as one
            // contiguous block, rather than letting its windows interleave
            // with everyone else's in MRU order.
            //
            // This is forced by how macOS orders windows, not by taste.
            // kAXRaiseAction cannot lift a background app's window above the
            // *active* app's front window: measured with Notes active and one
            // of its windows raised to position 0, raising a MacVim window
            // reached position 1 and no further, while the same pair with a
            // third app active interleaved normally. So every window of the
            // destination app that sits mid-staircase becomes a ceiling that
            // the windows meant to cover it can never get past, and the
            // re-stack in gf_restoreZOrder burns all its passes failing to fix
            // an arrangement macOS will not produce. With the destination app
            // as the top block the ceiling is exactly where the cascade wants
            // it, and every other app orders freely underneath.
            gf_hoistApp(items, count, items[count - 1].pid);

            // Activate the app that will end up on top now, before any
            // placement. Activation raises all of that app's windows as a
            // block and is asynchronous, so it has to be given room to land
            // well clear of the restack — see gf_restoreZOrder.
            NSRunningApplication *front = [NSRunningApplication
                runningApplicationWithProcessIdentifier:items[count - 1].pid];
            [front activateWithOptions:NSApplicationActivateIgnoringOtherApps];

            gf_runPlacement(items, count, ^int(gf_place_item_t *list, int total) {
                return gf_placeCascade(list, total, &g);
            }, ^(gf_place_item_t *it, int c) {
                gf_restoreZOrder(it, c);
            });
        }
    });
}

// Minimize all windows except pid's, then cascade or tile pid's windows and
// activate the app. Called from gfOnFocus when the user clicks ⧉ or ⊞ in the
// grid. Windows of pid's on other Spaces are left where they are.
void gf_focusApp(int pid, gf_arrange_t arrange) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *all = gf_enumerateWindows(&n, 0);
            CGRect area = gf_targetArea();

            gf_place_item_t *items = NULL;
            int count = 0;
            if (all) {
                // Frontmost or most recent first; the list below reverses it.
                qsort(all, n, sizeof(gf_window_t),
                      arrange == GF_ARRANGE_TILE ? gf_cmpRecency : gf_cmpZOrder);

                // Minimize every window NOT belonging to pid.
                for (int i = 0; i < n; i++) {
                    if (all[i].pid == pid || all[i].minimized || !all[i].axRef)
                        continue;
                    gf_muteMRU();
                    AXUIElementSetAttributeValue((AXUIElementRef)all[i].axRef,
                        kAXMinimizedAttribute, kCFBooleanTrue);
                }

                // List pid's windows back-to-front so the frontmost window is
                // placed last and remains visually on top.
                items = (gf_place_item_t *)calloc((size_t)n,
                                                  sizeof(gf_place_item_t));
                int isHidden = [gf_hiddenPids() containsObject:@(pid)] ? 1 : 0;
                for (int i = n - 1; i >= 0; i--) {
                    if (all[i].pid != pid || !all[i].axRef) continue;
                    if (!all[i].minimized && !all[i].onScreen && !isHidden)
                        continue;
                    gf_appendPlaceItem(items, &count, &all[i], isHidden);
                }

                for (int i = 0; i < n; i++) {
                    free(all[i].title);
                    free(all[i].appName);
                    if (all[i].axRef) gf_release(all[i].axRef);
                }
                free(all);
            }

            // Activate the app whether or not there was anything to arrange.
            void (^activate)(void) = ^{
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:(pid_t)pid];
                [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            };

            if (count == 0) { free(items); activate(); return; }
            gf_cascade_geom_t g = gf_cascadeGeometry(area);
            gf_runPlacement(items, count, ^int(gf_place_item_t *list, int total) {
                return arrange == GF_ARRANGE_TILE
                    ? gf_placeTiles(list, total, area)
                    : gf_placeCascade(list, total, &g);
            }, ^(gf_place_item_t *it, int c) {
                gf_freePlaceItems(it, c);
                activate();
            });
        }
    });
}

// =========================================================================
// Thumbnail cache
// =========================================================================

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

// Main thread only: insert into the cache with LRU bookkeeping.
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
}

// Capture in background, then cache + refresh the visible panel entry (if any).
static void gf_captureAsync(CGWindowID winID) {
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
static void gf_bootstrapCapture(void) {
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
    // If the user never opens the panel, don't pin the bootstrap thumbnails
    // forever — let the idle purge reclaim them.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!atomic_load(&gActive)) gf_scheduleThumbPurge();
    });
}

// =========================================================================
// MRU tracking
//
// We sort the switcher grid by most-recently-used so that the second entry
// (selected on first Cmd+Tab) is the previously-focused window — i.e. a
// quick Cmd+Tab toggles between the last two windows the user touched.
//
// Sources of MRU updates, all delivered on the main thread:
//   - NSWorkspaceDidActivateApplicationNotification: an app came forward.
//   - AXObserver(kAXFocusedWindowChangedNotification): user moved focus
//     between windows of the same app (e.g. clicked another window, used
//     in-app Cmd+`, etc.).
//
// We identify windows by CGWindowID, resolved from an AXUIElement via the
// long-stable private _AXUIElementGetWindow. Stale IDs (app quit) are
// harmless — they sit in the list but never match a live window.
// =========================================================================

static void gf_pushMRU(CGWindowID winID) {
    if (winID == 0 || !gMRU) return;
    if (gf_mruMuted()) return;
    NSNumber *boxed = @(winID);
    [gMRU removeObject:boxed];
    [gMRU insertObject:boxed atIndex:0];
    while (gMRU.count > kMRUCap) [gMRU removeLastObject];
}

/*
 * gf_seedMRUTail — record on-screen windows the MRU has never seen.
 *
 * A window enters the MRU only by being focused, and the focus events that
 * would do it are missed for an app that launches after go_fish: it activates
 * before its first window exists, so the AX query comes back empty. Such a
 * window is then absent from the list entirely and ranks behind every entry
 * in it - including windows minimized hours ago, which are never demoted.
 *
 * Appending at the tail rather than the front is the point: "seen, but not
 * recently used" is exactly true of a window we have no focus record for.
 *
 * No trim here. Appending can push the list past kMRUCap, and trimming from
 * the tail would drop precisely what was just added; the next gf_pushMRU
 * trims instead, from the least-recently-used end, which is correct.
 *
 * Inputs:
 *   ordered - front-to-back on-screen window IDs, from gf_onScreenWindows
 *
 * Output:
 *   none. Main thread only.
 */
static void gf_seedMRUTail(NSArray<NSNumber *> *ordered) {
    if (!gMRU || ordered.count == 0) return;
    NSSet<NSNumber *> *known = [NSSet setWithArray:gMRU];
    for (NSNumber *wid in ordered) {
        if (![known containsObject:wid]) [gMRU addObject:wid];
    }
}

static CGWindowID gf_focusedWindowForPID(pid_t pid);

// Activation-push retry schedule. An app that has just launched activates
// before it has a window, so the first AX query returns nothing; these back
// off across roughly nine seconds waiting for the window to appear.
static const int    kActivationRetries   = 6;
static const double kActivationRetryBase = 0.15;   // seconds; doubles per try

/*
 * gf_retryActivationPush — re-attempt the MRU push for a just-activated app.
 *
 * Inputs:
 *   pid     - the app that activated
 *   attempt - 0 on the first retry, incremented per reschedule
 *
 * Output:
 *   none. Gives up after kActivationRetries, or as soon as the app stops
 *   being frontmost - crediting a use the user never made would be worse
 *   than missing one. Main thread only.
 */
static void gf_retryActivationPush(pid_t pid, int attempt) {
    if (attempt >= kActivationRetries) return;
    double delay = kActivationRetryBase * (double)(1 << attempt);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSRunningApplication *app = [NSRunningApplication
                runningApplicationWithProcessIdentifier:pid];
            if (!app || app.terminated || !app.active) return;
            CGWindowID winID = gf_focusedWindowForPID(pid);
            if (winID == 0) {
                gf_retryActivationPush(pid, attempt + 1);
                return;
            }
            gf_pushMRU(winID);
            gf_captureAsync(winID);
        }
    });
}

// Resolve the currently focused window of an app (by pid) to a CGWindowID.
static CGWindowID gf_focusedWindowForPID(pid_t pid) {
    AXUIElementRef axApp = AXUIElementCreateApplication(pid);
    if (!axApp) return 0;
    // Runs on the main thread, on every app activation and again on each
    // activation retry. An app that is slow to answer must not stall the run
    // loop: a timeout here just reads as "no window yet", which the retry
    // path already handles.
    AXUIElementSetMessagingTimeout(axApp, kAXAppTimeout);
    CFTypeRef focused = NULL;
    AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute, &focused);
    CGWindowID winID = 0;
    if (focused) {
        _AXUIElementGetWindow((AXUIElementRef)focused, &winID);
        CFRelease(focused);
    }
    CFRelease(axApp);
    return winID;
}

// AX observer callback. `element` is normally the newly-focused window, but
// some apps deliver the AX app element instead — handle both.
static void gf_axObserverCallback(AXObserverRef obs, AXUIElementRef element,
                                  CFStringRef notif, void *ctx) {
    if (!CFEqual(notif, kAXFocusedWindowChangedNotification)) return;
    CGWindowID winID = 0;
    _AXUIElementGetWindow(element, &winID);
    if (winID == 0) {
        CFTypeRef focused = NULL;
        AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute, &focused);
        if (focused) {
            _AXUIElementGetWindow((AXUIElementRef)focused, &winID);
            CFRelease(focused);
        }
    }
    if (winID != 0) {
        gf_pushMRU(winID);
        gf_captureAsync(winID);
    }
}

// Observer-install retry schedule. An app that has just launched is not yet
// answering AX and fails the registration with kAXErrorCannotComplete; these
// back off across roughly eight seconds waiting for it to come up.
static const int    kObserverRetries   = 5;
static const double kObserverRetryBase = 0.25;   // seconds; doubles per try

/*
 * gf_installObserverForPID — observe an app's focused-window changes.
 *
 * The registration is what keeps the MRU current when the user moves between
 * windows of the same app, so a silent failure here costs that app its
 * recency tracking for the life of the process: the pid would be recorded as
 * installed and the guard below would refuse every later attempt. Failures
 * therefore drop the observer and reschedule rather than caching it.
 *
 * Inputs:
 *   pid     - the application to observe
 *   attempt - 0 for a first install, incremented per retry
 *
 * Output:
 *   none. Gives up after kObserverRetries. Main thread only.
 */
static void gf_installObserverForPID(pid_t pid, int attempt) {
    if (!gAXObservers || gAXObservers[@(pid)]) return;
    AXObserverRef observer = NULL;
    if (AXObserverCreate(pid, gf_axObserverCallback, &observer) != kAXErrorSuccess || !observer) {
        return;
    }
    AXUIElementRef axApp = AXUIElementCreateApplication(pid);
    if (!axApp) {
        CFRelease(observer);
        return;
    }
    AXError err = AXObserverAddNotification(
        observer, axApp, kAXFocusedWindowChangedNotification, NULL);
    CFRelease(axApp);
    if (err != kAXErrorSuccess) {
        CFRelease(observer);
        if (attempt + 1 >= kObserverRetries) return;
        double delay = kObserverRetryBase * (double)(1 << attempt);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:pid];
                if (!app || app.terminated) return;
                gf_installObserverForPID(pid, attempt + 1);
            }
        });
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(),
                       AXObserverGetRunLoopSource(observer),
                       kCFRunLoopDefaultMode);
    gAXObservers[@(pid)] = (__bridge_transfer id)observer; // ARC owns from here
}

static void gf_uninstallObserverForPID(pid_t pid) {
    if (!gAXObservers) return;
    id boxed = gAXObservers[@(pid)];
    if (!boxed) return;
    AXObserverRef obs = (__bridge AXObserverRef)boxed;
    CFRunLoopRemoveSource(CFRunLoopGetMain(),
                          AXObserverGetRunLoopSource(obs),
                          kCFRunLoopDefaultMode);
    [gAXObservers removeObjectForKey:@(pid)];
}

@interface GFMRUTracker : NSObject
- (void)appActivated:(NSNotification *)note;
- (void)appLaunched:(NSNotification *)note;
- (void)appTerminated:(NSNotification *)note;
@end

@implementation GFMRUTracker

- (void)appActivated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    CGWindowID winID = gf_focusedWindowForPID(pid);
    if (winID != 0) {
        // Guard against stale AX focused-window data. When the switcher just
        // activated a window via gf_activateWindow, we eagerly pushed that
        // winID to the MRU front. The NSWorkspace notification fires shortly
        // after, but gf_focusedWindowForPID may still return the *old*
        // focused window if the app hasn't processed our AX attributes yet.
        // If we're within the suppression window and AX returned a *different*
        // window than what we pushed, trust our eager push over the stale query.
        BOOL withinSuppress =
            gLastEagerPushWinID != 0 &&
            (CFAbsoluteTimeGetCurrent() - gLastEagerPushTime) < kEagerPushSuppressWindow;
        if (!withinSuppress || winID == gLastEagerPushWinID) {
            gf_pushMRU(winID);
        }
        gf_captureAsync(winID);
    } else {
        // An app that has just launched activates before its first window
        // exists, so the AX query above finds nothing. Dropping the
        // activation here would leave the app out of the MRU until the user
        // switched away and back to it; retry until the window shows up.
        gf_retryActivationPush(pid, 0);
    }
    gf_installObserverForPID(pid, 0); // in case it's a freshly-regular app
}

- (void)appLaunched:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    gf_installObserverForPID(app.processIdentifier, 0);
}

- (void)appTerminated:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    gf_uninstallObserverForPID(app.processIdentifier);
    gf_forgetMainWindowName(app.processIdentifier);
}

@end

static void gf_setupMRUTracking(void) {
    // On the system-wide element the timeout is the whole process's default
    // (AXUIElement.h): no call that sets none of its own can hold the main
    // thread, and with it Cmd+Tab, for the system's several seconds.
    AXUIElementRef everything = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(everything, kAXDefaultTimeout);
    CFRelease(everything);

    gMRU         = [NSMutableArray array];
    gAXObservers = [NSMutableDictionary dictionary];
    gMRUTracker  = [GFMRUTracker new];
    gThumbCache  = [NSMutableDictionary dictionary];
    gThumbLRU    = [NSMutableArray array];
    gThumbAge    = [NSMutableDictionary dictionary];

    NSNotificationCenter *nc = [[NSWorkspace sharedWorkspace] notificationCenter];
    [nc addObserver:gMRUTracker selector:@selector(appActivated:)
               name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [nc addObserver:gMRUTracker selector:@selector(appLaunched:)
               name:NSWorkspaceDidLaunchApplicationNotification    object:nil];
    [nc addObserver:gMRUTracker selector:@selector(appTerminated:)
               name:NSWorkspaceDidTerminateApplicationNotification object:nil];

    // Bootstrap: install observers for every running regular app and seed
    // the MRU with the current z-order so the very first activation has a
    // reasonable list even before any focus event has fired.
    for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular) {
            gf_installObserverForPID(app.processIdentifier, 0);
        }
    }
    gf_seedMRUTail(gf_onScreenWindows(NULL));

    // Pre-warm the thumbnail cache for the windows visible at launch.
    gf_fitThumbsToScreens();
    gf_bootstrapCapture();
}

/*
 * gf_bundle_png — load a PNG from the bundle's Contents/Resources.
 *
 * Loaded from its file rather than with imageNamed:, which would also match
 * app_icon.icns for @"app_icon" and keeps the image cached for good. Its size
 * in points follows the file's DPI tag, as the About window relies on.
 *
 * Inputs:
 *   name — the file's name without the .png extension
 *
 * Output:
 *   the image, or nil when the bundle has no such file (a binary run outside
 *   the .app, or a damaged bundle).
 */
static NSImage *
gf_bundle_png(NSString *name)
{
    NSString *path = [NSBundle.mainBundle pathForResource:name ofType:@"png"];
    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}

// =========================================================================
// About window
// =========================================================================
//
// Reached from the status menu. maui.png is loaded from the bundle's
// Resources, the version comes from the bundle's Info.plist, and the compile
// date is the compiler's __DATE__ for this translation unit — cocoa.m is
// rebuilt whenever any source changes, so it tracks the binary.

// maui.png is drawn at this fraction of its natural pixel size, with its
// corners rounded by this radius.
static const CGFloat kAboutImageScale  = 0.85;
static const CGFloat kAboutImageRadius = 12;
static NSString *const kAboutLinkURL    = @"https://github.com/IANatCAMBIO/hermit_os";
static NSString *const kAboutLicenseURL =
    @"https://opensource.org/license/bsd-3-clause";

@interface GFAboutWindowController : NSObject
@property (nonatomic, strong) NSWindow *aboutWindow;
- (void)showAbout:(id)sender;
@end
static GFAboutWindowController *gAboutController = nil;

@implementation GFAboutWindowController

// Short version string from Info.plist, so the plist stays the single source
// of truth. A loose binary has no bundle to read, hence the "dev" fallback.
- (NSString *)versionString {
    NSString *v = [[NSBundle mainBundle]
        objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    return v.length ? v : @"dev";
}

// Secondary-colour caption used for the version and compile-date rows.
- (NSTextField *)infoLabel:(NSString *)text {
    NSTextField *f = [NSTextField labelWithString:text];
    f.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    f.textColor = [NSColor secondaryLabelColor];
    f.alignment = NSTextAlignmentCenter;
    return f;
}

// Caption in which the `linkText` substring is drawn as a hyperlink to `url`.
// Pass the whole string as linkText for a bare-URL row.
//
// An NSTextView rather than an NSTextField: a text field only routes
// NSLinkAttributeName clicks through its field editor, which does not exist
// until the field is first responder, so the first click on the link is
// swallowed making it one. A text view opens the URL on the first click and
// gives the pointing-hand cursor for free.
- (NSTextView *)linkLabel:(NSString *)text
                 linkText:(NSString *)linkText
                      url:(NSString *)url {
    NSFont *font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
    // Centring lives in the attributed string; a text view has no alignment
    // property of its own to set from the layout pass.
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = NSTextAlignmentCenter;
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc]
        initWithString:text
            attributes:@{NSFontAttributeName           : font,
                         NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                         NSParagraphStyleAttributeName : ps}];
    NSRange r = [text rangeOfString:linkText];
    if (r.location != NSNotFound) {
        [as addAttribute:NSLinkAttributeName
                   value:[NSURL URLWithString:url]
                   range:r];
    }

    NSTextView *tv = [[NSTextView alloc] initWithFrame:NSZeroRect];
    tv.drawsBackground = NO;
    tv.editable        = NO;
    tv.selectable      = YES;   // link tracking is part of selection handling
    tv.textContainerInset = NSZeroSize;
    tv.textContainer.lineFragmentPadding = 0;
    // Styling for the link range. Set here rather than in the attributed
    // string because a text view paints link ranges from this dictionary and
    // would otherwise override the colours with its own defaults.
    tv.linkTextAttributes = @{
        NSForegroundColorAttributeName: [NSColor linkColor],
        NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle),
        NSCursorAttributeName         : [NSCursor pointingHandCursor]};
    [tv.textStorage setAttributedString:as];
    return tv;
}

- (void)buildWindow {
    const CGFloat margin = 24;

    NSImage *maui = gf_bundle_png(@"maui");
    // NSImage.size is in points, which for maui.png's 144-dpi tag is half its
    // 210x206 pixel size. Scaling from points is what keeps it pixel-crisp on
    // a Retina display: the 2x backing store asks for exactly the pixels the
    // file has, where scaling from the pixel count would upsample it.
    NSSize natural = maui ? maui.size : NSZeroSize;
    CGFloat imgW = natural.width  * kAboutImageScale;
    CGFloat imgH = natural.height * kAboutImageScale;

    // Rows are built before the window because its width is driven by the
    // widest of them — measuring beats guessing a constant that a larger
    // system font size would silently clip.
    NSTextField *name = [NSTextField labelWithString:@"Go Fish"];
    name.font = [NSFont boldSystemFontOfSize:22];
    name.alignment = NSTextAlignmentCenter;

    NSTextField *ver = [self infoLabel:
        [NSString stringWithFormat:@"Version: %@", [self versionString]]];

    // __DATE__ space-pads a single-digit day ("Sep  8 2026"); collapse the
    // padding so the label reads as a normal date.
    NSString *built = [@(__DATE__) stringByReplacingOccurrencesOfString:@"  "
                                                             withString:@" "];
    NSTextField *date = [self infoLabel:
        [NSString stringWithFormat:@"Compiled %@", built]];

    NSTextView *lic = [self linkLabel:@"Released under the BSD 3-Clause licence."
                             linkText:@"BSD 3-Clause licence"
                                  url:kAboutLicenseURL];

    NSTextView *link = [self linkLabel:kAboutLinkURL
                              linkText:kAboutLinkURL
                                   url:kAboutLinkURL];

    CGFloat widest = imgW;
    for (NSTextField *f in @[name, ver, date]) {
        widest = MAX(widest, ceil(f.fittingSize.width));
    }
    for (NSTextView *t in @[lic, link]) {
        widest = MAX(widest, ceil(t.textStorage.size.width));
    }
    const CGFloat W = MAX(300, widest + 2 * margin);

    // Laid out bottom-up: each row records its origin, then advances y past
    // its own height plus the gap below the row above it. The top gap is
    // tighter than the side/bottom margin because the title's 28pt row is
    // already taller than its 22pt glyphs, which adds its own slack above.
    const CGFloat topGap = 8;

    CGFloat y = margin;
    CGFloat linkY = y; y += 18 + 14;
    CGFloat licY  = y; y += 18 + 10;
    CGFloat dateY = y; y += 16 + 2;
    CGFloat verY  = y; y += 16 + 12;
    CGFloat imgY  = y; y += imgH + (imgH > 0 ? 12 : 0);
    CGFloat nameY = y; y += 28 + topGap;

    const CGFloat H = y;

    NSWindow *win = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, W, H)
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    win.title = @"About";
    [win center];
    // The controller holds the only strong reference; closing the window must
    // not deallocate it, or reopening from the menu would crash.
    win.releasedWhenClosed = NO;
    [[win standardWindowButton:NSWindowZoomButton] setHidden:YES];
    [[win standardWindowButton:NSWindowMiniaturizeButton] setHidden:YES];
    NSView *cv = win.contentView;

    if (maui) {
        NSImageView *iv = [[NSImageView alloc] initWithFrame:
            NSMakeRect((W - imgW) / 2, imgY, imgW, imgH)];
        iv.image = maui;
        iv.imageScaling = NSImageScaleProportionallyUpOrDown;
        // The frame matches the image's aspect ratio exactly, so clipping the
        // layer to a rounded rect rounds the artwork rather than empty
        // letterbox padding around it.
        iv.wantsLayer = YES;
        iv.layer.cornerRadius  = kAboutImageRadius;
        iv.layer.masksToBounds = YES;
        [cv addSubview:iv];
    }

    void (^place)(NSView *, CGFloat, CGFloat) =
        ^(NSView *v, CGFloat ly, CGFloat h) {
            v.frame = NSMakeRect(margin, ly, W - 2 * margin, h);
            [cv addSubview:v];
        };

    place(name, nameY, 28);
    place(ver,  verY,  16);
    place(date, dateY, 16);
    place(lic,  licY,  18);
    place(link, linkY, 18);

    self.aboutWindow = win;
}

- (void)showAbout:(id)sender {
    if (!self.aboutWindow) [self buildWindow];
    [self.aboutWindow makeKeyAndOrderFront:nil];
    // Accessory apps aren't activated by opening a window, so without this
    // the About window appears behind whatever the user was just using.
    [NSApp activateIgnoringOtherApps:YES];
}

@end

// =========================================================================
// Menu-bar status item
// =========================================================================

@interface GFStatusHandler : NSObject
- (void)showGrid:(id)sender;
- (void)minimizeAll:(id)sender;
- (void)cascadeAll:(id)sender;
- (void)showAbout:(id)sender;
- (void)showSettings:(id)sender;
- (void)quit:(id)sender;
@end


@implementation GFStatusHandler
- (void)showGrid:(id)sender {
    if (atomic_load(&gActive)) gfOnCancel();
    // Quick switch is a hotkey-only concept — there is no modifier to release
    // when the grid is opened from the menu. Clear it so a flag left set by an
    // abandoned hotkey press (one where gf_showPanel never ran to consume it)
    // can't make this show a no-op.
    atomic_store(&gQuickSwitch, 0);
    atomic_store(&gHotkeyPressNs, 0);
    gfOnHotkey(0, 0);
}
- (void)minimizeAll:(id)sender { gf_minimizeAll(); }
- (void)cascadeAll:(id)sender  { gf_cascadeAll();  }
- (void)showAbout:(id)sender {
    [gAboutController showAbout:nil];
}
- (void)showSettings:(id)sender {
    [gSettingsController showSettings:nil];
}
- (void)quit:(id)sender {
    [NSApp terminate:nil];
}
@end

// =========================================================================
// Login-item management ("Start at boot")
// =========================================================================
//
// We add/remove go_fish from the per-user Login Items list — the same list
// System Settings > General > Login Items shows and the "+" button populates.
// This is the LSSharedFileList session list: deprecated since 10.11 but still
// a working programmatic path (SMAppService is the modern alternative). The
// build passes -Wno-deprecated-declarations so these calls compile clean.
//
// We register the *.app bundle* rather than the inner Mach-O executable.
// LaunchServices runs a .app directly at login, with no window. A bare Unix
// binary, by contrast, has no LaunchServices opener, so macOS hosts it in
// Terminal.app — that's the stray terminal window users saw before. When
// go_fish is run loose (development, before `make app`), there is no bundle
// to register and we fall back to the executable path so the toggle still
// functions, terminal window and all.

// Resolve the running binary's absolute path. _NSGetExecutablePath may
// return a path with .. or symlinks; realpath flattens it so the login item
// holds a stable, canonical reference.
static NSString *gf_currentExecutablePath(void) {
    char buf[PATH_MAX];
    uint32_t size = sizeof(buf);
    if (_NSGetExecutablePath(buf, &size) != 0) return nil;
    char resolved[PATH_MAX];
    if (realpath(buf, resolved) != NULL) {
        return [NSString stringWithUTF8String:resolved];
    }
    return [NSString stringWithUTF8String:buf];
}

// The path we actually register as a login item: the enclosing .app bundle
// when we're running from one, otherwise the bare executable. Detected
// structurally — an executable at <X>.app/Contents/MacOS/<exe> means the
// bundle root is <X>.app.
static NSString *gf_loginItemPath(void) {
    NSString *exe = gf_currentExecutablePath();
    if (exe.length == 0) return exe;
    NSString *macosDir  = [exe stringByDeletingLastPathComponent];        // .../Contents/MacOS
    NSString *contents  = [macosDir stringByDeletingLastPathComponent];   // .../Contents
    NSString *appRoot   = [contents stringByDeletingLastPathComponent];   // .../<X>.app
    if ([[macosDir lastPathComponent] isEqualToString:@"MacOS"] &&
        [[contents lastPathComponent] isEqualToString:@"Contents"] &&
        [[appRoot pathExtension] isEqualToString:@"app"]) {
        return appRoot;
    }
    return exe;
}

static NSURL *gf_loginItemURL(void) {
    NSString *p = gf_loginItemPath();
    if (p.length == 0) return nil;
    return [NSURL fileURLWithPath:p];
}

// Find the login-item entry whose resolved path equals targetPath. Returns a
// retained LSSharedFileListItemRef (caller CFReleases) or NULL. `list` is
// borrowed. We match on the resolved filesystem path rather than the item's
// display name so a stale entry pointing at a different binary location
// doesn't masquerade as ours.
static LSSharedFileListItemRef gf_copyLoginItemMatching(LSSharedFileListRef list,
                                                        NSString *targetPath) {
    UInt32 seed = 0;
    CFArrayRef items = LSSharedFileListCopySnapshot(list, &seed);
    if (!items) return NULL;
    LSSharedFileListItemRef match = NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
        LSSharedFileListItemRef item =
            (LSSharedFileListItemRef)CFArrayGetValueAtIndex(items, i);
        CFURLRef cfURL = LSSharedFileListItemCopyResolvedURL(
            item, kLSSharedFileListNoUserInteraction
                | kLSSharedFileListDoNotMountVolumes, NULL);
        if (!cfURL) continue;
        NSString *itemPath = [(__bridge_transfer NSURL *)cfURL path];
        if ([itemPath isEqualToString:targetPath]) {
            match = (LSSharedFileListItemRef)CFRetain(item);
            break;
        }
    }
    CFRelease(items);
    return match;
}

int gf_isLoginItemInstalled(void) {
    NSString *path = gf_loginItemPath();
    if (path.length == 0) return 0;
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) return 0;
    LSSharedFileListItemRef item = gf_copyLoginItemMatching(list, path);
    int found = item ? 1 : 0;
    if (item) CFRelease(item);
    CFRelease(list);
    return found;
}

int gf_installLoginItem(void) {
    NSURL *url = gf_loginItemURL();
    if (!url) {
        fprintf(stderr, "go_fish: could not determine path for login item\n");
        return -1;
    }
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) {
        fprintf(stderr, "go_fish: could not open the Login Items list\n");
        return -1;
    }
    // Idempotent: if our binary is already registered, treat as success.
    LSSharedFileListItemRef existing = gf_copyLoginItemMatching(list, url.path);
    if (existing) {
        CFRelease(existing);
        CFRelease(list);
        return 0;
    }
    LSSharedFileListItemRef added = LSSharedFileListInsertItemURL(
        list, kLSSharedFileListItemLast, NULL, NULL,
        (__bridge CFURLRef)url, NULL, NULL);
    int rc = added ? 0 : -1;
    if (added) CFRelease(added);
    CFRelease(list);
    if (rc == 0) {
        fprintf(stderr, "go_fish: added login item %s — takes effect on next login.\n",
                url.path.UTF8String);
    } else {
        fprintf(stderr, "go_fish: failed to add login item\n");
    }
    return rc;
}

int gf_uninstallLoginItem(void) {
    NSString *path = gf_loginItemPath();
    if (path.length == 0) return -1;
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) {
        fprintf(stderr, "go_fish: could not open the Login Items list\n");
        return -1;
    }
    LSSharedFileListItemRef item = gf_copyLoginItemMatching(list, path);
    int rc = 0;
    if (item) {
        OSStatus s = LSSharedFileListItemRemove(list, item);
        CFRelease(item);
        if (s != noErr) {
            fprintf(stderr, "go_fish: failed to remove login item (status %d)\n", (int)s);
            rc = -1;
        } else {
            fprintf(stderr, "go_fish: removed login item %s\n", path.UTF8String);
        }
    }
    // Not present == already uninstalled == success.
    CFRelease(list);
    return rc;
}

// Build a template menu-bar image from an image of any size.
//
// Two source shapes are supported:
//   * Transparent-background images (e.g. PNG with an alpha channel) —
//     used directly; alpha already encodes the silhouette.
//   * Opaque-background images (e.g. JPEG, black-on-white) — we convert
//     luminance into alpha so the bright background becomes transparent
//     and the dark strokes stay opaque.
//
// Template images pick up the menu bar's foreground color automatically
// in light/dark mode + on hover/highlight.
static NSImage *gf_makeMenuIcon(NSImage *raw) {
    if (!raw) return nil;
    CGImageRef src = [raw CGImageForProposedRect:NULL context:nil hints:nil];
    if (!src) return raw;

    CGImageAlphaInfo info = CGImageGetAlphaInfo(src);
    BOOL srcHasAlpha = !(info == kCGImageAlphaNone        ||
                         info == kCGImageAlphaNoneSkipFirst ||
                         info == kCGImageAlphaNoneSkipLast);

    // Render into an RGBA bitmap at a size that comfortably exceeds the
    // menu bar's height.
    size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
    const size_t maxDim = 64;
    CGFloat scale = MIN((CGFloat)maxDim / sw, (CGFloat)maxDim / sh);
    if (scale > 1) scale = 1;
    size_t dw = MAX((size_t)1, (size_t)(sw * scale));
    size_t dh = MAX((size_t)1, (size_t)(sh * scale));

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, dw, dh, 8, dw*4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return raw;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, dw, dh), src);

    if (!srcHasAlpha) {
        // Opaque source: derive alpha from luminance, force RGB → black.
        uint8_t *px = (uint8_t *)CGBitmapContextGetData(ctx);
        size_t stride = CGBitmapContextGetBytesPerRow(ctx);
        for (size_t y = 0; y < dh; y++) {
            uint8_t *row = px + y*stride;
            for (size_t x = 0; x < dw; x++) {
                uint8_t *p = row + x*4;
                uint16_t luma = (uint16_t)p[0] + p[1] + p[2];
                uint8_t  a    = (uint8_t)(255 - (luma / 3));
                p[0] = 0; p[1] = 0; p[2] = 0; p[3] = a;
            }
        }
    }

    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSImage *icon = [[NSImage alloc] initWithCGImage:out size:NSMakeSize(18, 18)];
    CGImageRelease(out);
    icon.template = YES;
    return icon;
}

// =========================================================================
// Settings window
// =========================================================================

@implementation GFSettingsWindowController

// ---- Helpers ----

- (void)syncOverrideUIEnabled {
    BOOL on = (self.overrideEnableCheck.state == NSControlStateValueOn);
    self.overrideScrollView.alphaValue = on ? 1.0 : 0.4;
    self.overrideRemoveBtn.enabled     = on && (self.overrideTable.selectedRow >= 0);
    self.overrideTable.enabled         = on;
}

- (void)saveOverrideRules {
    [[NSUserDefaults standardUserDefaults]
        setObject:[self.overrideData copy] forKey:@"OverrideRules"];
    gf_reloadOverrideRules();
}

// ---- Construction and the public entry point ----

/*
 * init — the Settings window, the apps' one (shared_settings.h), with its
 * three sections: General, Behavior and Overrides.  Its controls are set
 * from the preferences each time it is shown (showSettings:).
 *
 * Output: the controller.
 */
- (instancetype)
init
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"general" label:@"General" symbol:@"gearshape"
                                                  colour:NSColor.systemBlueColor rows:[self general_rows]],
        [[shared_settings_section alloc] init_with_ident:@"behavior" label:@"Behavior" symbol:@"square.grid.2x2"
                                                  colour:NSColor.systemGreenColor rows:[self behavior_rows]],
        [[shared_settings_section alloc] init_with_ident:@"overrides" label:@"Overrides" symbol:@"character.cursor.ibeam"
                                                  colour:NSColor.systemPurpleColor rows:[self override_rows]],
    ]];
    return self;
}

- (void)showSettings:(id)sender {
    self.bootCheck.state = gf_isLoginItemInstalled()
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.windowlessCheck.state = atomic_load(&gShowWindowlessApps)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.minimizedLastCheck.state = atomic_load(&gMinimizedLast)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.tileCheck.state = atomic_load(&gShowTileButton)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.focusCheck.state = atomic_load(&gShowFocusButton)
        ? NSControlStateValueOn : NSControlStateValueOff;
    [self.hotkeyPopup selectItemAtIndex:gf_hotkey_modifier_index()];
    int cd = atomic_load(&gQuickSwitchDelayMs);
    [self.delayPopup selectItemAtIndex:(cd == 75) ? 0 : (cd == 150) ? 2 : 1];

    BOOL ovOn = atomic_load(&gOverridesEnabled) ? YES : NO;
    self.overrideEnableCheck.state =
        ovOn ? NSControlStateValueOn : NSControlStateValueOff;
    NSArray *saved = [[NSUserDefaults standardUserDefaults]
        arrayForKey:@"OverrideRules"] ?: @[];
    self.overrideData = [NSMutableArray arrayWithCapacity:saved.count];
    for (NSDictionary *d in saved)
        [self.overrideData addObject:[d mutableCopy]];
    [self.overrideTable reloadData];
    [self syncOverrideUIEnabled];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

// ---- Sections ----

/*
 * popup_row — a label and a pop-up menu side by side.
 *
 * Inputs:
 *   label   — the text at the left
 *   options — the menu's items
 *   target  — the receiver of the menu's action
 *   action  — sent when an item is chosen
 *   popup   — set to the menu
 *
 * Output: the row.
 */
static NSView *
popup_row(NSString *label, NSArray<NSString *> *options, id target, SEL action, NSPopUpButton **popup)
{
    NSPopUpButton *menu = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [menu addItemsWithTitles:options];
    menu.target = target;
    menu.action = action;
    *popup = menu;
    NSStackView *row = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:label], menu]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    return row;
}

/*
 * general_rows — the General section: Start at boot.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
general_rows
{
    self.bootCheck = [NSButton checkboxWithTitle:@"Start at boot" target:self action:@selector(toggleBoot:)];
    return @[self.bootCheck,
             shared_ui_note(@"Adds go_fish to the Login Items in System Settings; it takes effect at the next login.",
                            shared_settings_text_w())];
}

/*
 * behavior_rows — the Behavior section: what the grid shows, the hotkey
 * and the quick-switch delay.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
behavior_rows
{
    self.windowlessCheck = [NSButton checkboxWithTitle:@"Show apps without windows"
                                                target:self action:@selector(toggleWindowless:)];
    self.minimizedLastCheck = [NSButton checkboxWithTitle:@"Show minimized windows last in the grid"
                                                   target:self action:@selector(toggleMinimizedLast:)];
    self.focusCheck = [NSButton checkboxWithTitle:@"Show cascade button in grid"
                                           target:self action:@selector(toggleFocusButton:)];
    self.tileCheck = [NSButton checkboxWithTitle:@"Show tile button in grid"
                                          target:self action:@selector(toggleTileButton:)];
    NSPopUpButton *hotkey = nil;
    NSPopUpButton *delay  = nil;
    NSView *hotkey_row = popup_row(@"Hotkey:", @[@"Cmd+Tab (default)", @"Ctrl+Tab"],
                                   self, @selector(changeHotkey:), &hotkey);
    NSView *delay_row  = popup_row(@"Quick switch delay:", @[@"75 ms", @"100 ms (default)", @"150 ms"],
                                   self, @selector(changeDelay:), &delay);
    self.hotkeyPopup = hotkey;
    self.delayPopup  = delay;
    return @[self.windowlessCheck, self.minimizedLastCheck, self.focusCheck, self.tileCheck,
             hotkey_row, delay_row];
}

/*
 * override_rows — the Overrides section: the switch, the rules' table
 * (which takes the height the window is given), and the + and − buttons
 * under it.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
override_rows
{
    self.overrideEnableCheck = [NSButton checkboxWithTitle:@"Enable window title overrides"
                                                    target:self action:@selector(toggleOverridesEnabled:)];

    NSTableView *tv = [[NSTableView alloc] initWithFrame:NSZeroRect];
    tv.usesAlternatingRowBackgroundColors = YES;
    tv.rowHeight  = 20;
    tv.dataSource = self;
    tv.delegate   = self;
    tv.doubleAction = @selector(tableDoubleClicked:);
    tv.target       = self;
    // Last column auto-fills remaining width so the vertical scrollbar never clips columns.
    tv.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;

    CGFloat colWidths[] = {160, 90, 140, 0};
    NSString *colIDs[]    = {@"matchString", @"matchType", @"displayName", @"iconPath"};
    NSString *colTitles[] = {@"Match String", @"Match Type", @"New Process Name", @"New Icon (double-click)"};
    colWidths[3] = MAX(40, shared_settings_text_w() - colWidths[0] - colWidths[1] - colWidths[2] - 3);

    for (int c = 0; c < 4; c++) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:colIDs[c]];
        col.title        = colTitles[c];
        col.width        = colWidths[c];
        col.minWidth     = 40;
        col.resizingMask = NSTableColumnUserResizingMask;
        if (c == 1) {
            NSPopUpButtonCell *pc = [[NSPopUpButtonCell alloc]
                initTextCell:@"" pullsDown:NO];
            [pc addItemWithTitle:@"Substring"];
            [pc addItemWithTitle:@"Exact"];
            pc.controlSize = NSControlSizeSmall;
            pc.font        = [NSFont systemFontOfSize:
                [NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
            pc.bordered    = NO;
            col.dataCell   = pc;
        } else {
            NSTextFieldCell *tc = [[NSTextFieldCell alloc] initTextCell:@""];
            tc.editable      = (c != 3);
            tc.selectable    = (c != 3);
            tc.font          = [NSFont systemFontOfSize:
                [NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
            tc.lineBreakMode = NSLineBreakByTruncatingTail;
            col.dataCell     = tc;
        }
        [tv addTableColumn:col];
    }

    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.hasVerticalScroller = YES;
    sv.autohidesScrollers  = YES;
    sv.borderType          = NSBezelBorder;
    sv.documentView        = tv;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [sv.heightAnchor constraintGreaterThanOrEqualToConstant:shared_look_settings_table_h].active = YES;
    [sv setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression + 1
                   forOrientation:NSLayoutConstraintOrientationVertical];
    self.overrideScrollView = sv;
    self.overrideTable      = tv;

    NSButton *addBtn = [NSButton buttonWithTitle:@"+" target:self action:@selector(addOverrideRule:)];
    addBtn.bezelStyle = NSBezelStyleSmallSquare;
    self.overrideRemoveBtn = [NSButton buttonWithTitle:@"\u2212" target:self action:@selector(removeOverrideRule:)];
    self.overrideRemoveBtn.bezelStyle = NSBezelStyleSmallSquare;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[addBtn, self.overrideRemoveBtn]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.spacing     = 4;

    return @[self.overrideEnableCheck, sv, buttons];
}

// ---- NSTableViewDataSource ----

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    return (NSInteger)self.overrideData.count;
}

- (id)tableView:(NSTableView *)tv
    objectValueForTableColumn:(NSTableColumn *)col
                          row:(NSInteger)row {
    NSMutableDictionary *rule = self.overrideData[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"])
        return [rule[@"matchType"] isEqualToString:@"exact"] ? @1 : @0;
    if ([ident isEqualToString:@"iconPath"]) {
        NSString *path = rule[@"iconPath"] ?: @"";
        return path.length > 0 ? path.lastPathComponent : @"";
    }
    return rule[ident] ?: @"";
}

- (void)tableView:(NSTableView *)tv
   setObjectValue:(id)obj
   forTableColumn:(NSTableColumn *)col
              row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
    NSMutableDictionary *rule = self.overrideData[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"]) {
        rule[@"matchType"] = ([obj integerValue] == 1) ? @"exact" : @"substring";
    } else if (![ident isEqualToString:@"iconPath"]) {
        rule[ident] = obj ?: @"";
    }
    [self saveOverrideRules];
}

// ---- NSTableViewDelegate ----

- (BOOL)tableView:(NSTableView *)tv shouldEditTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    if ([col.identifier isEqualToString:@"iconPath"]) return NO;
    if ([col.identifier isEqualToString:@"matchType"]) return YES;
    // Text columns only edit when explicitly triggered from double-click.
    if (self.allowNextEdit) { self.allowNextEdit = NO; return YES; }
    return NO;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note {
    BOOL on  = (self.overrideEnableCheck.state == NSControlStateValueOn);
    BOOL sel = (self.overrideTable.selectedRow >= 0);
    self.overrideRemoveBtn.enabled = on && sel;
}

// ---- Override CRUD ----

- (void)toggleOverridesEnabled:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gOverridesEnabled, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"OverridesEnabled"];
    gf_reloadOverrideRules();
    [self syncOverrideUIEnabled];
}

- (void)addOverrideRule:(id)sender {
    [self.overrideData addObject:[@{
        @"matchString": @"",
        @"matchType":   @"substring",
        @"displayName": @"",
        @"iconPath":    @""
    } mutableCopy]];
    [self.overrideTable reloadData];
    NSInteger newRow = (NSInteger)self.overrideData.count - 1;
    [self.overrideTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)newRow]
                    byExtendingSelection:NO];
    [self.overrideTable scrollRowToVisible:newRow];
    [self saveOverrideRules];
    [self syncOverrideUIEnabled];
}

- (void)removeOverrideRule:(id)sender {
    NSInteger row = self.overrideTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
    [self.overrideData removeObjectAtIndex:(NSUInteger)row];
    [self.overrideTable reloadData];
    [self saveOverrideRules];
    [self syncOverrideUIEnabled];
}

- (void)tableDoubleClicked:(NSTableView *)tv {
    NSInteger col = tv.clickedColumn;
    NSInteger row = tv.clickedRow;
    if (col < 0 || row < 0) return;
    if (self.overrideEnableCheck.state != NSControlStateValueOn) return;
    NSString *ident = [tv.tableColumns[col] identifier];
    if ([ident isEqualToString:@"iconPath"]) {
        [self setOverrideIcon:tv];
    } else if (![ident isEqualToString:@"matchType"]) {
        // Text column — open the cell editor.
        self.allowNextEdit = YES;
        [tv editColumn:col row:row withEvent:nil select:YES];
    }
    // matchType: popup cell handles its own click tracking; no action needed here.
}

- (void)setOverrideIcon:(id)sender {
    NSInteger row = self.overrideTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Choose Icon";
    panel.allowedFileTypes = @[@"icns", @"ico", @"png"];
    panel.allowsMultipleSelection = NO;
    panel.canChooseDirectories    = NO;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSString *path = panel.URL.path;
        if (!path) return;
        self.overrideData[(NSUInteger)row][@"iconPath"] = path;
        [self.overrideTable reloadData];
        [self saveOverrideRules];
    }];
}

// ---- Existing settings actions ----

- (void)toggleBoot:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    int rc = on ? gf_installLoginItem() : gf_uninstallLoginItem();
    if (rc != 0) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = on ? @"Couldn't add go_fish to Login Items."
                           : @"Couldn't remove go_fish from Login Items.";
        a.informativeText = @"See the go_fish stderr log for details.";
        [a runModal];
    }
    sender.state = gf_isLoginItemInstalled()
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)toggleWindowless:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowWindowlessApps, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowWindowlessApps"];
}

- (void)toggleMinimizedLast:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gMinimizedLast, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"MinimizedLast"];
}

- (void)toggleFocusButton:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowFocusButton, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowFocusButton"];
}

/*
 * toggleTileButton: — show or hide the grid's ⊞ button, and remember the choice.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)toggleTileButton:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowTileButton, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowTileButton"];
}

- (void)changeHotkey:(NSPopUpButton *)sender {
    int choice = (int)sender.indexOfSelectedItem;
    atomic_store(&gHotkeyModifier, choice);
    [[NSUserDefaults standardUserDefaults] setInteger:choice forKey:@"HotkeyModifier"];
    gf_register_switch_hotkeys();
}

- (void)changeDelay:(NSPopUpButton *)sender {
    int vals[] = {75, 100, 150};
    int ms = vals[(int)sender.indexOfSelectedItem];
    atomic_store(&gQuickSwitchDelayMs, ms);
    [[NSUserDefaults standardUserDefaults] setInteger:ms forKey:@"QuickSwitchDelayMs"];
}

@end

static void installStatusItem(void) {
    NSImage *icon = gf_makeMenuIcon(gf_bundle_png(@"app_icon"));
    gStatusHandler = [GFStatusHandler new];
    gStatusItem = [[NSStatusBar systemStatusBar]
        statusItemWithLength:NSVariableStatusItemLength];
    gStatusItem.button.image   = icon;
    gStatusItem.button.toolTip = @"go_fish";

    // Restore the user's preferences.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults registerDefaults:@{@"ShowWindowlessApps": @NO,
                                 @"MinimizedLast": @YES,
                                 @"ShowFocusButton": @YES,
                                 @"ShowTileButton": @YES,
                                 @"HotkeyModifier": @0,
                                 @"QuickSwitchDelayMs": @100,
                                 @"OverridesEnabled": @NO,
                                 @"OverrideRules": @[],
                                 @"SortByApp": @NO}];
    atomic_store(&gOverridesEnabled, [defaults boolForKey:@"OverridesEnabled"] ? 1 : 0);
    gf_reloadOverrideRules();
    atomic_store(&gShowWindowlessApps,
                 [defaults boolForKey:@"ShowWindowlessApps"] ? 1 : 0);
    atomic_store(&gMinimizedLast,
                 [defaults boolForKey:@"MinimizedLast"] ? 1 : 0);
    atomic_store(&gShowFocusButton,
                 [defaults boolForKey:@"ShowFocusButton"] ? 1 : 0);
    atomic_store(&gShowTileButton,
                 [defaults boolForKey:@"ShowTileButton"] ? 1 : 0);
    atomic_store(&gHotkeyModifier, (int)[defaults integerForKey:@"HotkeyModifier"]);
    atomic_store(&gQuickSwitchDelayMs, (int)[defaults integerForKey:@"QuickSwitchDelayMs"]);
    atomic_store(&gSortByApp, [defaults boolForKey:@"SortByApp"] ? 1 : 0);

    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *showItem = [[NSMenuItem alloc] initWithTitle:@"Show Window Grid"
                                                      action:@selector(showGrid:)
                                               keyEquivalent:@""];
    showItem.target = gStatusHandler;
    [menu addItem:showItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *minItem = [[NSMenuItem alloc] initWithTitle:@"Minimize All"
                                                     action:@selector(minimizeAll:)
                                              keyEquivalent:@""];
    minItem.target = gStatusHandler;
    [menu addItem:minItem];

    NSMenuItem *cascadeItem = [[NSMenuItem alloc] initWithTitle:@"Cascade All"
                                                         action:@selector(cascadeAll:)
                                                  keyEquivalent:@""];
    cascadeItem.target = gStatusHandler;
    [menu addItem:cascadeItem];

    [menu addItem:[NSMenuItem separatorItem]];

    gAboutController = [GFAboutWindowController new];
    NSMenuItem *aboutItem = [[NSMenuItem alloc] initWithTitle:@"About…"
                                                       action:@selector(showAbout:)
                                                keyEquivalent:@""];
    aboutItem.target = gStatusHandler;
    [menu addItem:aboutItem];

    gSettingsController = [GFSettingsWindowController new];
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                          action:@selector(showSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = gStatusHandler;
    [menu addItem:settingsItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit"
                                                      action:@selector(quit:)
                                               keyEquivalent:@"q"];
    quitItem.target = gStatusHandler;
    [menu addItem:quitItem];
    gStatusItem.menu = menu; // clicking the icon now pops this menu
}

// =========================================================================
// Run loop
// =========================================================================

void gf_run(void) {
    @autoreleasepool {
        // Inner pool: drains setup-time temporaries (the full-size icon image,
        // the bootstrap NSArray of running apps, etc.) before [app run]
        // takes over the thread for the lifetime of the process.
        @autoreleasepool {
            gf_loadSymbols();
            NSApplication *app = [NSApplication sharedApplication];
            // Accessory: no Dock icon, no app menu; status item still shows.
            [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
            gf_setupMRUTracking();
            installStatusItem();
            gf_install_hotkeys();
        }
        [NSApp run];
    }
}
