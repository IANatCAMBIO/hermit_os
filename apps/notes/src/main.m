#import <Cocoa/Cocoa.h>
#import "app_delegate.h"

#include "config.h"

/*
 * main — the app's entry point.  The order is the one in app_lifecycle.h:
 * the configuration first, then the application (whose delegate takes the
 * data directory's lock before anything else).
 *
 * Before the application exists, macOS AutoFill is switched off for this
 * app: its guesses ("Fill with code … from Mail", contacts, addresses)
 * popped up on clicks in the note.  No field here declares a content type,
 * so requiring one for one-time codes and dropping the heuristics leaves
 * AutoFill nothing to offer.  These are registration defaults, this app
 * only; the Browser keeps its AutoFill.
 *
 * Inputs:
 *   argc — argument count (unused: the app takes no arguments)
 *   argv — argument vector (unused)
 *
 * Output: does not return (the app ends in applicationShouldTerminate:).
 */
int
main(int argc, char *argv[])
{
    on_app_config_init();

    @autoreleasepool {
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            @"NSAutoFillRequiresTextContentTypeForOneTimeCodeOnMac" : @YES,
            @"NSAutoFillHeuristicsEnabled"                          : @NO,
        }];
        NSApplication *app         = [NSApplication sharedApplication];
        NotesAppDelegate *delegate = [[NotesAppDelegate alloc] init];
        app.delegate               = delegate;
        [app run];
    }
    return 0;
}
