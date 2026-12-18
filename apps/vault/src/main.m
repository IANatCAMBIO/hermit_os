/*
 * main — Vault's entry point: make the application delegate, build the
 * menu bar in code (Vault has no interface files) and run the app.
 */

#import <Cocoa/Cocoa.h>

#import "MPAppDelegate.h"
#import "vault_main_menu.h"

/*
 * main — start Vault.
 *
 * Inputs:
 *   argc, argv — the command line, passed on to NSApplicationMain
 *
 * Output: does not return while the app runs; the exit status when it
 * quits.
 */
int
main(int argc, const char *argv[])
{
    /* NSApplication holds its delegate weakly; this keeps it for the life
     * of the app. */
    static MPAppDelegate *delegate;

    @autoreleasepool {
        [NSApplication sharedApplication];
        delegate = [[MPAppDelegate alloc] init];
        NSApp.delegate = delegate;
        vault_install_main_menu(delegate);
    }
    return NSApplicationMain(argc, argv);
}
