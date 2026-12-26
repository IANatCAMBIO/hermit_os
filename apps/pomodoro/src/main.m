/*
 * main.m — Pomodoro.app's entry point.
 */
#import "app_delegate.h"

/*
 * main — run the application with an app_delegate.
 *
 * Output:
 *   the exit status (NSApplication does not return).
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app_delegate *delegate = [[app_delegate alloc] init];   /* NSApplication does not keep it */

        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
