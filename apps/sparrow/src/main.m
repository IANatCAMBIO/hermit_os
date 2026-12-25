/*
 * main.m — the app's entry point.
 */
#import "app_delegate.h"

/*
 * main — run the application.
 *
 * Inputs:
 *   argc, argv — not used
 *
 * Output:
 *   0; the app ends in AppKit.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        app_delegate *delegate = [[app_delegate alloc] init];

        NSApplication.sharedApplication.delegate = delegate;
        [NSApp run];
    }
    return 0;
}
