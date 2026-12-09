/*
 * main.m — the entry point.  There is no nib: the delegate builds the menu
 * bar and the windows in code.
 */

#import <Cocoa/Cocoa.h>

#import "app_delegate.h"

/*
 * main — run the app.
 *
 * Inputs:
 *   argc — argument count (unused; the app takes URLs through the system)
 *   argv — argument vector (unused)
 *
 * Output:
 *   never returns normally; the app exits through NSApp terminate:.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        browser_app_delegate *delegate = [[browser_app_delegate alloc] init];
        app.delegate = delegate;    /* weak: `delegate` keeps it alive */
        [app run];
    }
    return 0;
}
