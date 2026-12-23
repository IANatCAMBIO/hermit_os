// mru.m — which window was used last.

#import <Cocoa/Cocoa.h>

#import "hotkeys.h"
#import "mru.h"
#import "private_api.h"
#import "thumbs.h"
#import "windows.h"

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
void gf_muteMRU(void) {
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
CGWindowID     gLastEagerPushWinID  = 0;
CFAbsoluteTime gLastEagerPushTime   = 0;
static const CFAbsoluteTime kEagerPushSuppressWindow = 0.5;

@class GFMRUTracker;
NSMutableArray<NSNumber *>            *gMRU         = nil;  // CGWindowIDs, front-to-back MRU
static NSMutableDictionary<NSNumber *, id>   *gAXObservers = nil;  // pid -> AXObserverRef (bridged into ARC)
static GFMRUTracker                          *gMRUTracker  = nil;
static const NSUInteger                       kMRUCap      = 100;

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

void gf_pushMRU(CGWindowID winID) {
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
void gf_seedMRUTail(NSArray<NSNumber *> *ordered) {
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

void gf_setupMRUTracking(void) {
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
