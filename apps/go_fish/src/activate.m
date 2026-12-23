/* activate.m — bringing a window forward, closing it, quitting its app. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "mru.h"
#import "private_api.h"
#import "thumbs.h"

/*
 * Sends the app at `pid` a reopen Apple event (kAEReopenApplication) — exactly
 * what a Dock-icon click delivers. An app with no open windows responds by
 * creating its default window; one that already has windows just comes forward.
 */
static void
gf_send_reopen(pid_t pid)
{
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

void
gf_activate_window(void *ax_ref_ptr, int pid, int minimized, int windowless)
{
    /* No AX ref: an unresponsive-app or windowless placeholder. Bring the app
     * forward, and for windowless apps also reopen so they surface a window. */
    if (!ax_ref_ptr) {
        if (pid <= 0) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSRunningApplication *app = [NSRunningApplication
                    runningApplicationWithProcessIdentifier:(pid_t)pid];
                [app activateWithOptions:NSApplicationActivateIgnoringOtherApps];
                if (windowless) gf_send_reopen((pid_t)pid);
            }
        });
        return;
    }
    AXUIElementRef w = (AXUIElementRef)ax_ref_ptr;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            /* Push to the MRU front immediately, before activation. We can't
             * rely on the notification path here: switching between windows
             * of the already-frontmost app fires no NSWorkspace notification,
             * and the AX kAXFocusedWindowChangedNotification arrives async
             * (sometimes after the user's next hotkey press). Doing it
             * eagerly makes quick toggle behave correctly.
             * Record the push so app_activated: can detect stale AX queries. */
            CGWindowID win_id = 0;
            _AXUIElementGetWindow(w, &win_id);
            if (win_id != 0) {
                g_last_eager_push_win_id = win_id;
                g_last_eager_push_time   = CFAbsoluteTimeGetCurrent();
                gf_push_mru(win_id);
                gf_capture_async(win_id);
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

void
gf_close_window(void *ax_ref_ptr)
{
    if (!ax_ref_ptr) return;
    /* Retain because the caller may release its own reference before this
     * block runs. Off the main thread: an app that asks "save?" answers the
     * press only once the user has, and the hotkey must work meanwhile. */
    AXUIElementRef w = (AXUIElementRef)CFRetain((CFTypeRef)ax_ref_ptr);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            AXUIElementRef close_btn = NULL;
            AXError err = AXUIElementCopyAttributeValue(
                w, kAXCloseButtonAttribute, (CFTypeRef *)&close_btn);
            if (err == kAXErrorSuccess && close_btn) {
                AXUIElementPerformAction(close_btn, kAXPressAction);
                CFRelease(close_btn);
            }
            CFRelease(w);
        }
    });
}

void
gf_quit_app(int pid)
{
    if (pid <= 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSRunningApplication *app = [NSRunningApplication
                runningApplicationWithProcessIdentifier:(pid_t)pid];
            [app terminate];
        }
    });
}
