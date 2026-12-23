/*
 * window_corners_test.m — loads the built tweak into this program and asks
 * AppKit for the corner radius of windows of its own, before and after.
 *
 * Usage: unit_test <the dylib>
 */
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <objc/message.h>

#include "test_check.h"

/*
 * radius_of — the corner radius AppKit gives a new window.
 *
 * Inputs:
 *   style — the window's style mask
 *
 * Output:
 *   the radius, in points.
 */
static CGFloat
radius_of(NSWindowStyleMask style)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:style
                                                     backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    return ((CGFloat (*)(id, SEL))objc_msgSend)(window.contentView.superview,
                                                NSSelectorFromString(@"_getCachedWindowCornerRadius"));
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
        /* For this program only: macOS's own setting would hide the tweak's. */
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{ @"NSConvolutionOverride1": @0,
                                                                  @"NSConvolutionOverride2": @0 }
                                                       forName:NSArgumentDomain];
        CGFloat stock = radius_of(NSWindowStyleMaskTitled);
        check(stock > 5, "without the tweak, a titled window is rounder");
        if (!check(argc == 2 && dlopen(argv[1], RTLD_NOW) != NULL, "the tweak loads")) {
            return check_result();
        }
        CGFloat radius = radius_of(NSWindowStyleMaskTitled);
        check(radius != stock && radius >= 0, "a titled window has the tweak's radius");
        check(radius_of(NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow) == radius,
              "and so has a utility window");
    }
    return check_result();
}
