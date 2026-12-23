/*
 * classic_titlebar_test.m — loads the built tweak into this program and
 * checks what it does to windows of its own: an ordinary one, a panel, a
 * small one and one the app made without a title bar.
 *
 * Usage: unit_test <the dylib>
 */
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>

#include "test_check.h"

/*
 * make_window — a window whose content reaches under a clear title bar, as
 * the apps the tweak is for make them.
 *
 * Inputs:
 *   cls   — its class
 *   size  — its content's size
 *   style — its style mask
 *
 * Output:
 *   the window, not on screen.
 */
static NSWindow *
make_window(Class cls, NSSize size, NSWindowStyleMask style)
{
    NSWindow *window = [[cls alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                              styleMask:style backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.titlebarAppearsTransparent = YES;
    window.titleVisibility = NSWindowTitleHidden;
    return window;
}

/*
 * is_classic — whether a window has an ordinary title bar.
 *
 * Inputs:
 *   window — the window
 *
 * Output:
 *   YES when its title shows on an opaque bar with the content below it.
 */
static BOOL
is_classic(NSWindow *window)
{
    return (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 && !window.titlebarAppearsTransparent &&
           window.titleVisibility == NSWindowTitleVisible;
}

/*
 * main — the checks.
 *
 * Inputs:
 *   argv[1] — the dylib
 *
 * Output:
 *   0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char **argv)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        if (!check(argc == 2 && dlopen(argv[1], RTLD_NOW) != NULL, "the tweak loads")) {
            return check_result();
        }
        NSWindowStyleMask modern = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                                   NSWindowStyleMaskFullSizeContentView;
        NSWindow *window = make_window(NSWindow.class, NSMakeSize(600, 400), modern);
        NSWindow *small = make_window(NSWindow.class, NSMakeSize(200, 100), modern);
        NSWindow *panel = make_window(NSPanel.class, NSMakeSize(600, 400), modern);
        NSWindow *bare = make_window(NSWindow.class, NSMakeSize(600, 400), NSWindowStyleMaskBorderless);

        for (NSWindow *each in @[ window, small, panel, bare ]) {
            [each orderFront:nil];
        }
        check_spin(0.2);
        check(is_classic(window), "a window gets a classic title bar");
        check(![window standardWindowButton:NSWindowCloseButton].hidden, "with its buttons showing");
        window.styleMask |= NSWindowStyleMaskFullSizeContentView;
        check(is_classic(window), "and keeps it when the app asks for the content to reach under it");
        check(!is_classic(small), "a small window is left alone");
        check(!is_classic(panel), "a panel is left alone");
        check((bare.styleMask & NSWindowStyleMaskTitled) == 0, "a window made without a title bar gets none");
        for (NSWindow *each in @[ window, small, panel, bare ]) {
            [each close];
        }
    }
    return check_result();
}
