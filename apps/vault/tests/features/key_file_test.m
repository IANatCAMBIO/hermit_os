/*
 * key_file_test — a .keyx key file opened from Finder, driven through the
 * app delegate's own handler: it is chosen on the unlock screen of a locked
 * database, which stays locked; with no database open it opens no document.
 */

#import "check.h"
#import "MPDocumentWindowController.h"
#import "MPPasswordInputController.h"

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        MPAppDelegate *delegate = check_launch_app();
        NSURL *key_url = check_scratch_url(@"sample.KEYX");
        NSData *key    = [NSData kpk_generateKeyfileDataOfType:KPKKeyFileTypeXMLVersion2];
        check([key writeToURL:key_url atomically:YES], @"a key file is written");

        [delegate application:NSApp openFile:key_url.path];
        check(NSDocumentController.sharedDocumentController.documents.count == 0,
              @"with no database open, the key file opens no document");

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        [document makeWindowControllers];
        MPDocumentWindowController *controller = document.windowControllers.firstObject;
        check(controller.window != nil, @"the locked database has its window");
        controller.window.alphaValue = 0;
        [controller.window orderFront:nil];
        [delegate application:NSApp openFile:key_url.path];
        NSPathControl *path_control = [controller.passwordInputController valueForKey:@"keyPathControl"];
        check_str(path_control.URL.path, key_url.path, @"the key file is chosen on the locked database's unlock screen");
        check(document.encrypted, @"the database stays locked");
        [document close];
        return check_result();
    }
}
