/*
 * main.m — Drives.app's entry point.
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
        drive_library *library = [[drive_library alloc] init_with_mounts:[[mounts alloc] init]
                                                                 session:google_session.shared
                                                                  client:drive_client.shared];
        app_delegate *delegate = [[app_delegate alloc] init_with_library:library];  /* NSApplication does not keep it */

        app.delegate = delegate;
        [app run];
    }
    return 0;
}
