/* mru.m — which window was used last. */

#import <Cocoa/Cocoa.h>

#import "hotkeys.h"
#import "mru.h"
#import "private_api.h"
#import "thumbs.h"
#import "windows.h"

/*
 * Uptime after which MRU tracking resumes. Bulk window operations (Minimize
 * All, Cascade All, focus-app) make every affected app hand focus to a sibling
 * window, and gf_ax_observer_callback would otherwise record each of those
 * AXFocusedWindowChanged notifications as a use. Measured on a Minimize All
 * over 11 windows: 6 focus changes fired and 8 of the 11 MRU positions moved,
 * dropping the frontmost window to position 6 — which the next Cascade All
 * then faithfully rendered as a scrambled stack. Rearranging windows is not
 * using them.
 */
static atomic_ullong g_mru_mute_until_ns = 0;

/*
 * Quiet period after the last re-arm. The notifications trail the AX writes
 * that caused them, so the mute has to outlive the operation itself.
 */
static const double bulk_mru_mute = 2.0;   /* seconds */

/*
 * Suppress MRU tracking for the next bulk_mru_mute seconds. Callers re-arm as
 * they go rather than bracketing begin/end: a cascade runs across the main
 * queue and the placement queue and can take seconds, and a mute that expires
 * on its own can never be leaked by an early return.
 */
void
gf_mute_mru(void)
{
    atomic_store(&g_mru_mute_until_ns,
                 gf_now_ns() + (uint64_t)(bulk_mru_mute * NSEC_PER_SEC));
}

static BOOL
gf_mru_muted(void)
{
    uint64_t until = atomic_load(&g_mru_mute_until_ns);
    return until != 0 && gf_now_ns() < until;
}

/*
 * Eager-push guard: when gf_activate_window pushes a win_id to the MRU front
 * before the OS activation completes, app_activated: may fire shortly after
 * and overwrite it with a stale AX focused-window result. We record the
 * pushed win_id and timestamp here; app_activated: skips its push if the AX
 * query returns a *different* window within the suppression window.
 */
CGWindowID     g_last_eager_push_win_id = 0;
CFAbsoluteTime g_last_eager_push_time   = 0;
static const CFAbsoluteTime eager_push_suppress_window = 0.5;

@class gf_mru_tracker;
NSMutableArray<NSNumber *>            *g_mru         = nil;  /* CGWindowIDs, front-to-back MRU */
static NSMutableDictionary<NSNumber *, id>   *g_ax_observers  = nil;  /* pid -> AXObserverRef (bridged into ARC) */
static gf_mru_tracker                          *g_mru_tracker = nil;
static const NSUInteger                       mru_cap         = 100;

/*
 * =========================================================================
 * MRU tracking
 *
 * We sort the switcher grid by most-recently-used so that the second entry
 * (selected on first Cmd+Tab) is the previously-focused window — i.e. a
 * quick Cmd+Tab toggles between the last two windows the user touched.
 *
 * Sources of MRU updates, all delivered on the main thread:
 *   - NSWorkspaceDidActivateApplicationNotification: an app came forward.
 *   - AXObserver(kAXFocusedWindowChangedNotification): user moved focus
 *     between windows of the same app (e.g. clicked another window, used
 *     in-app Cmd+`, etc.).
 *
 * We identify windows by CGWindowID, resolved from an AXUIElement via the
 * long-stable private _AXUIElementGetWindow. Stale IDs (app quit) are
 * harmless — they sit in the list but never match a live window.
 * =========================================================================
 */

void
gf_push_mru(CGWindowID win_id)
{
    if (win_id == 0 || !g_mru) return;
    if (gf_mru_muted()) return;
    NSNumber *boxed = @(win_id);
    [g_mru removeObject:boxed];
    [g_mru insertObject:boxed atIndex:0];
    while (g_mru.count > mru_cap) [g_mru removeLastObject];
}

/*
 * gf_seed_mru_tail — record on-screen windows the MRU has never seen.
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
 * No trim here. Appending can push the list past mru_cap, and trimming from
 * the tail would drop precisely what was just added; the next gf_push_mru
 * trims instead, from the least-recently-used end, which is correct.
 *
 * Inputs:
 *   ordered - front-to-back on-screen window IDs, from gf_on_screen_windows
 *
 * Output:
 *   none. Main thread only.
 */
void
gf_seed_mru_tail(NSArray<NSNumber *> *ordered)
{
    if (!g_mru || ordered.count == 0) return;
    NSSet<NSNumber *> *known = [NSSet setWithArray:g_mru];
    for (NSNumber *wid in ordered) {
        if (![known containsObject:wid]) [g_mru addObject:wid];
    }
}

static CGWindowID gf_focused_window_for_pid(pid_t pid);

/*
 * Activation-push retry schedule. An app that has just launched activates
 * before it has a window, so the first AX query returns nothing; these back
 * off across roughly nine seconds waiting for the window to appear.
 */
static const int    activation_retries    = 6;
static const double activation_retry_base = 0.15;   /* seconds; doubles per try */

/*
 * gf_retry_activation_push — re-attempt the MRU push for a just-activated app.
 *
 * Inputs:
 *   pid     - the app that activated
 *   attempt - 0 on the first retry, incremented per reschedule
 *
 * Output:
 *   none. Gives up after activation_retries, or as soon as the app stops
 *   being frontmost - crediting a use the user never made would be worse
 *   than missing one. Main thread only.
 */
static void
gf_retry_activation_push(pid_t pid, int attempt)
{
    if (attempt >= activation_retries) return;
    double delay = activation_retry_base * (double)(1 << attempt);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSRunningApplication *app = [NSRunningApplication
                runningApplicationWithProcessIdentifier:pid];
            if (!app || app.terminated || !app.active) return;
            CGWindowID win_id = gf_focused_window_for_pid(pid);
            if (win_id == 0) {
                gf_retry_activation_push(pid, attempt + 1);
                return;
            }
            gf_push_mru(win_id);
            gf_capture_async(win_id);
        }
    });
}

/* Resolve the currently focused window of an app (by pid) to a CGWindowID. */
static CGWindowID
gf_focused_window_for_pid(pid_t pid)
{
    AXUIElementRef ax_app = AXUIElementCreateApplication(pid);
    if (!ax_app) return 0;
    /* Runs on the main thread, on every app activation and again on each
     * activation retry. An app that is slow to answer must not stall the run
     * loop: a timeout here just reads as "no window yet", which the retry
     * path already handles. */
    AXUIElementSetMessagingTimeout(ax_app, ax_app_timeout);
    CFTypeRef focused = NULL;
    AXUIElementCopyAttributeValue(ax_app, kAXFocusedWindowAttribute, &focused);
    CGWindowID win_id = 0;
    if (focused) {
        _AXUIElementGetWindow((AXUIElementRef)focused, &win_id);
        CFRelease(focused);
    }
    CFRelease(ax_app);
    return win_id;
}

/*
 * AX observer callback. `element` is normally the newly-focused window, but
 * some apps deliver the AX app element instead — handle both.
 */
static void
gf_ax_observer_callback(AXObserverRef obs, AXUIElementRef element,
                        CFStringRef notif, void *ctx)
{
    if (!CFEqual(notif, kAXFocusedWindowChangedNotification)) return;
    CGWindowID win_id = 0;
    _AXUIElementGetWindow(element, &win_id);
    if (win_id == 0) {
        CFTypeRef focused = NULL;
        AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute, &focused);
        if (focused) {
            _AXUIElementGetWindow((AXUIElementRef)focused, &win_id);
            CFRelease(focused);
        }
    }
    if (win_id != 0) {
        gf_push_mru(win_id);
        gf_capture_async(win_id);
    }
}

/*
 * Observer-install retry schedule. An app that has just launched is not yet
 * answering AX and fails the registration with kAXErrorCannotComplete; these
 * back off across roughly eight seconds waiting for it to come up.
 */
static const int    observer_retries    = 5;
static const double observer_retry_base = 0.25;   /* seconds; doubles per try */

/*
 * gf_install_observer_for_pid — observe an app's focused-window changes.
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
 *   none. Gives up after observer_retries. Main thread only.
 */
static void
gf_install_observer_for_pid(pid_t pid, int attempt)
{
    if (!g_ax_observers || g_ax_observers[@(pid)]) return;
    AXObserverRef observer = NULL;
    if (AXObserverCreate(pid, gf_ax_observer_callback, &observer) != kAXErrorSuccess || !observer) {
        return;
    }
    AXUIElementRef ax_app = AXUIElementCreateApplication(pid);
    if (!ax_app) {
        CFRelease(observer);
        return;
    }
    AXError err = AXObserverAddNotification(
        observer, ax_app, kAXFocusedWindowChangedNotification, NULL);
    CFRelease(ax_app);
    if (err != kAXErrorSuccess) {
        CFRelease(observer);
        if (attempt + 1 >= observer_retries) return;
        double delay = observer_retry_base * (double)(1 << attempt);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:pid];
                if (!app || app.terminated) return;
                gf_install_observer_for_pid(pid, attempt + 1);
            }
        });
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(),
                       AXObserverGetRunLoopSource(observer),
                       kCFRunLoopDefaultMode);
    g_ax_observers[@(pid)] = (__bridge_transfer id)observer; /* ARC owns from here */
}

static void
gf_uninstall_observer_for_pid(pid_t pid)
{
    if (!g_ax_observers) return;
    id boxed = g_ax_observers[@(pid)];
    if (!boxed) return;
    AXObserverRef obs = (__bridge AXObserverRef)boxed;
    CFRunLoopRemoveSource(CFRunLoopGetMain(),
                          AXObserverGetRunLoopSource(obs),
                          kCFRunLoopDefaultMode);
    [g_ax_observers removeObjectForKey:@(pid)];
}

@interface gf_mru_tracker : NSObject
- (void)app_activated:(NSNotification *)note;
- (void)app_launched:(NSNotification *)note;
- (void)app_terminated:(NSNotification *)note;
@end

@implementation gf_mru_tracker

- (void)
app_activated:(NSNotification *)note
{
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    pid_t pid = app.processIdentifier;
    CGWindowID win_id = gf_focused_window_for_pid(pid);
    if (win_id != 0) {
        /* Guard against stale AX focused-window data. When the switcher just
         * activated a window via gf_activate_window, we eagerly pushed that
         * win_id to the MRU front. The NSWorkspace notification fires shortly
         * after, but gf_focused_window_for_pid may still return the *old*
         * focused window if the app hasn't processed our AX attributes yet.
         * If we're within the suppression window and AX returned a *different*
         * window than what we pushed, trust our eager push over the stale query. */
        BOOL within_suppress =
            g_last_eager_push_win_id != 0 &&
            (CFAbsoluteTimeGetCurrent() - g_last_eager_push_time) < eager_push_suppress_window;
        if (!within_suppress || win_id == g_last_eager_push_win_id) {
            gf_push_mru(win_id);
        }
        gf_capture_async(win_id);
    } else {
        /* An app that has just launched activates before its first window
         * exists, so the AX query above finds nothing. Dropping the
         * activation here would leave the app out of the MRU until the user
         * switched away and back to it; retry until the window shows up. */
        gf_retry_activation_push(pid, 0);
    }
    gf_install_observer_for_pid(pid, 0); /* in case it's a freshly-regular app */
}

- (void)
app_launched:(NSNotification *)note
{
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app || app.activationPolicy != NSApplicationActivationPolicyRegular) return;
    gf_install_observer_for_pid(app.processIdentifier, 0);
}

- (void)
app_terminated:(NSNotification *)note
{
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (!app) return;
    gf_uninstall_observer_for_pid(app.processIdentifier);
    gf_forget_main_window_name(app.processIdentifier);
}

@end

void
gf_setup_mru_tracking(void)
{
    /* On the system-wide element the timeout is the whole process's default
     * (AXUIElement.h): no call that sets none of its own can hold the main
     * thread, and with it Cmd+Tab, for the system's several seconds. */
    AXUIElementRef everything = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(everything, ax_default_timeout);
    CFRelease(everything);

    g_mru          = [NSMutableArray array];
    g_ax_observers = [NSMutableDictionary dictionary];
    g_mru_tracker  = [gf_mru_tracker new];
    g_thumb_cache  = [NSMutableDictionary dictionary];
    g_thumb_lru    = [NSMutableArray array];
    g_thumb_age    = [NSMutableDictionary dictionary];

    NSNotificationCenter *nc = [[NSWorkspace sharedWorkspace] notificationCenter];
    [nc addObserver:g_mru_tracker selector:@selector(app_activated:)
               name:NSWorkspaceDidActivateApplicationNotification object:nil];
    [nc addObserver:g_mru_tracker selector:@selector(app_launched:)
               name:NSWorkspaceDidLaunchApplicationNotification    object:nil];
    [nc addObserver:g_mru_tracker selector:@selector(app_terminated:)
               name:NSWorkspaceDidTerminateApplicationNotification object:nil];

    /* Bootstrap: install observers for every running regular app and seed
     * the MRU with the current z-order so the very first activation has a
     * reasonable list even before any focus event has fired. */
    for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
        if (app.activationPolicy == NSApplicationActivationPolicyRegular) {
            gf_install_observer_for_pid(app.processIdentifier, 0);
        }
    }
    gf_seed_mru_tail(gf_on_screen_windows(NULL));

    /* Pre-warm the thumbnail cache for the windows visible at launch. */
    gf_fit_thumbs_to_screens();
    gf_bootstrap_capture();
}
