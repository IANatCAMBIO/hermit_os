/*
 * open_panel_test — File > Open (MPDocumentController): with "Allow all
 * files" off the open panel accepts every content type the system has for
 * the kdb and kdbx extensions (whichever app claimed them first, MacPass
 * or KeePassXC, and Vault), so no database is greyed out; with it on, any
 * file; and a chosen file's type comes from its contents, so both samples
 * open as Vault's KDB and KDBX types even when renamed.  The panel is
 * made but never shown.
 */

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "check.h"
#import "MPConstants.h"
#import "MPDocumentController.h"

/*
 * system_database_types — every content type the system maps the kdb and
 * kdbx extensions to.
 *
 * Inputs: none
 * Output: their identifiers.
 */
static NSSet<NSString *> *
system_database_types(void)
{
    NSMutableSet *types = [NSMutableSet set];
    for (NSString *extension in @[ @"kdb", @"kdbx" ]) {
        for (UTType *type in [UTType typesWithTag:extension tagClass:UTTagClassFilenameExtension conformingToType:nil]) {
            [types addObject:type.identifier];
        }
    }
    return types;
}

/*
 * toggle_allow_all — click the accessory view's "Allow all files" box for
 * a panel, as the controller sees it while the panel runs.
 *
 * Inputs:
 *   controller — the document controller
 *   panel      — the open panel
 *   allow_all  — the box's new state
 *
 * Output: none
 */
static void
toggle_allow_all(MPDocumentController *controller, NSOpenPanel *panel, BOOL allow_all)
{
    NSButton *box = [NSButton checkboxWithTitle:@"Allow all files" target:nil action:NULL];
    box.state = allow_all ? NSControlStateValueOn : NSControlStateValueOff;
    [controller setValue:panel forKey:@"openPanel"];
    [controller toggleAllowAllFiles:box];
}

/*
 * check_content_type — a sample, renamed to hide its extension, is still
 * read as its database type.
 *
 * Inputs:
 *   controller — the document controller
 *   name       — the sample
 *   want       — the type it should be read as
 *
 * Output: none
 */
static void
check_content_type(MPDocumentController *controller, NSString *name, NSString *want)
{
    NSURL *copy    = check_sample_copy(name);
    NSURL *renamed = [copy URLByAppendingPathExtension:@"renamed"];
    [NSFileManager.defaultManager moveItemAtURL:copy toURL:renamed error:NULL];
    check_str([controller typeForContentsOfURL:renamed error:NULL], want,
              [NSString stringWithFormat:@"contents: %@, renamed, is read as %@", name, want]);
}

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
        check_launch_app();

        MPDocumentController *controller = (MPDocumentController *)NSDocumentController.sharedDocumentController;
        check([controller isKindOfClass:MPDocumentController.class], @"the document controller is Vault's");

        NSOpenPanel *panel = [NSOpenPanel openPanel];
        toggle_allow_all(controller, panel, NO);
        NSSet *accepted = [NSSet setWithArray:[panel.allowedContentTypes valueForKey:@"identifier"]];
        NSSet *wanted   = system_database_types();
        check(wanted.count > 0 && [accepted isEqualToSet:wanted],
              [NSString stringWithFormat:@"panel: it accepts every type registered for kdb and kdbx (%@)",
                                         [wanted.allObjects componentsJoinedByString:@", "]]);
        toggle_allow_all(controller, panel, YES);
        check(panel.allowedContentTypes.count == 0, @"panel: Allow all files accepts any file");
        toggle_allow_all(controller, panel, NO);
        check(panel.allowedContentTypes.count == wanted.count, @"panel: turning it off again restricts it again");

        check_content_type(controller, @"Test_Password_1234.kdbx", MPKdbxDocumentUTI);
        check_content_type(controller, @"Test_Password_1234.kdb", MPKdbDocumentUTI);
        return check_result();
    }
}
