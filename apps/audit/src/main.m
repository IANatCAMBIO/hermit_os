/*
 * main.m — Audit.app's entry point.
 */
#import "app_delegate.h"

#include "identity.h"

/*
 * main — run the application with an app_delegate.
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        monitor *watcher = [[monitor alloc]
            init_with_client:[[helper_client alloc] init_with_socket:@AUDIT_SOCKET]
                    approver:[[approver alloc] init]];
        app_delegate *delegate = [[app_delegate alloc] init_with_monitor:watcher];  /* NSApplication does not keep it */

        app.delegate = delegate;
        [app run];
    }
    return 0;
}
