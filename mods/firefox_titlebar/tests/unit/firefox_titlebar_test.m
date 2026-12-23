/*
 * firefox_titlebar_test.m — loads the built tweak into this program and asks
 * AppKit where the title belongs, in a window of the class Firefox uses and
 * in an ordinary one.
 *
 * Usage: unit_test <the dylib>
 */
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/message.h>

#include "test_check.h"

/* Gecko's name for a browser window's class, which the tweak looks for. */
@interface ToolbarWindow : NSWindow
@end

@implementation ToolbarWindow
@end

/*
 * title_rect — where AppKit puts a window's title.
 *
 * Inputs:
 *   window — the window
 *   method — the name of the NSThemeFrame method that answers
 *
 * Output:
 *   the rectangle, in the frame view's coordinates.
 */
static NSRect
title_rect(NSWindow *window, NSString *method)
{
    return ((NSRect (*)(id, SEL))objc_msgSend)(window.contentView.superview, NSSelectorFromString(method));
}

/*
 * make_window — a titled window.
 *
 * Inputs:
 *   cls — its class
 *
 * Output:
 *   the window, not on screen.
 */
static NSWindow *
make_window(Class cls)
{
    NSWindow *window = [[cls alloc] initWithContentRect:NSMakeRect(0, 0, 600, 300)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.title = @"Mozilla Firefox";
    return window;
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
        NSString *asked = @"_defaultTitlebarTitleRect", *centred = @"_defaultCenteredTitlebarTitleRect";
        [NSApplication sharedApplication];
        NSWindow *browser = make_window(ToolbarWindow.class);
        NSWindow *other = make_window(NSWindow.class);
        NSRect other_before = title_rect(other, asked);

        if (!check(argc == 2 && dlopen(argv[1], RTLD_NOW) != NULL, "the tweak loads")) {
            return check_result();
        }
        check(NSEqualRects(title_rect(browser, asked), title_rect(browser, centred)),
              "a browser window's title is centred");
        check(NSEqualRects(title_rect(other, asked), other_before), "another window's title stays where it was");
        check((browser.styleMask & NSWindowStyleMaskClosable) != 0, "the window's style is left alone");
        check_spin(0.1);    /* the tweak's sweep of windows already open */
        check(NSEqualRects(title_rect(browser, asked), title_rect(browser, centred)),
              "and still is after the sweep of open windows");
    }
    return check_result();
}
