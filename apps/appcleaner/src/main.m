/*
 * main.m — AppCleaner.app's entry point.
 */
#import "app_delegate.h"

/*
 * main — run the application with an app_delegate.
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app_delegate *delegate = [[app_delegate alloc] init];   /* NSApplication does not keep it */

        app.delegate = delegate;
        [app run];
    }
    return 0;
}
