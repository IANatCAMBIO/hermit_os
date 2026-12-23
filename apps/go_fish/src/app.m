/* app.m — permissions and the run loop. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "hotkeys.h"
#import "mru.h"
#import "private_api.h"
#import "status_menu.h"

int
gf_has_accessibility(void)
{
    return AXIsProcessTrusted() ? 1 : 0;
}

void
gf_prompt_accessibility(void)
{
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
}

int
gf_has_screen_recording(void)
{
    if (@available(macOS 10.15, *)) {
        return CGPreflightScreenCaptureAccess() ? 1 : 0;
    }
    return 1;
}

void
gf_prompt_screen_recording(void)
{
    if (@available(macOS 10.15, *)) {
        CGRequestScreenCaptureAccess();
    }
}

void
gf_run(void)
{
    @autoreleasepool {
        /* Inner pool: drains setup-time temporaries (the full-size icon image,
         * the bootstrap NSArray of running apps, etc.) before [app run]
         * takes over the thread for the lifetime of the process. */
        @autoreleasepool {
            gf_load_symbols();
            NSApplication *app = [NSApplication sharedApplication];
            /* Accessory: no Dock icon, no app menu; status item still shows. */
            [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
            gf_setup_mru_tracking();
            install_status_item();
            gf_install_hotkeys();
        }
        [NSApp run];
    }
}
