/*
 * database_upgrade_test — the offer to upgrade an older database, driven
 * through Vault's own document and window code on scratch copies of the
 * sample databases: unlocking the KDBX 3.1 sample offers the upgrade, and
 * Upgrade and Save writes it back as KDBX 4 with Argon2id; "Don't ask
 * again" stops the offer for that file; a KeePass 1 database is saved as
 * a new KDBX 4 file and the .kdb file is left as it was.
 */

#import "check.h"
#import "MPConstants.h"
#import "MPDocument.h"
#import "MPDocumentWindowController.h"
#import "MPSettingsHelper.h"
#import "NSString+MPHash.h"
#import "database_upgrade.h"

/*
 * unlock_in_window — build a document's window, then unlock it, as the
 * password prompt in that window does, so the controller sees the unlock.
 *
 * Inputs:
 *   document — the locked document
 *
 * Output: the window controller, or nil when it did not unlock.
 */
static MPDocumentWindowController *
unlock_in_window(MPDocument *document)
{
    [document makeWindowControllers];
    MPDocumentWindowController *controller = document.windowControllers.firstObject;
    /*
     * The controller watches for the unlock once its window is loaded, and
     * AppKit attaches a sheet only to a window on screen: in Vault the
     * window is showing its password prompt. Here it is ordered in, but
     * fully transparent, so nothing shows.
     */
    check(controller.window != nil, @"window: the database window is built");
    controller.window.alphaValue = 0;
    [controller.window orderFront:nil];
    return check_unlock(document) ? controller : nil;
}

/*
 * offer_sheet — wait for the upgrade offer to appear on a window.
 *
 * Inputs:
 *   controller — the window's controller
 *   limit      — the most seconds to wait
 *
 * Output: the offer's sheet, or nil when none came.
 */
static NSWindow *
offer_sheet(MPDocumentWindowController *controller, double limit)
{
    check_wait(^BOOL {
        return check_button_titled(controller.window.attachedSheet.contentView, @"Upgrade and Save") != nil
            || check_button_titled(controller.window.attachedSheet.contentView, @"Upgrade and Save As…") != nil;
    }, limit);
    return controller.window.attachedSheet;
}

/*
 * reopened_tree — open a saved file afresh and unlock it.
 *
 * Inputs:
 *   url — the file
 *
 * Output: its tree, or nil.
 */
static KPKTree *
reopened_tree(NSURL *url)
{
    MPDocument *document = check_open_url(url);
    return check_unlock(document) ? document.tree : nil;
}

/*
 * check_upgrade_kdbx — the KDBX 3.1 sample is offered the upgrade on
 * unlock; Upgrade and Save writes it in place as KDBX 4.0 with Argon2id,
 * its entry intact, and it is then current.
 *
 * Inputs: none
 * Output: none
 */
static void
check_upgrade_kdbx(void)
{
    NSURL                      *url        = check_sample_copy(@"test_password_1234.kdbx");
    MPDocument                 *document   = check_open_url(url);
    MPDocumentWindowController *controller = unlock_in_window(document);
    if (!controller) {
        return;
    }
    NSWindow *sheet = offer_sheet(controller, 5.0);
    NSButton *upgrade = check_button_titled(sheet.contentView, @"Upgrade and Save");
    if (!check(upgrade != nil, @"kdbx: unlocking the KDBX 3.1 sample offers Upgrade and Save")) {
        return;
    }
    [upgrade performClick:nil];
    check(check_wait(^BOOL {
        return !document.isDocumentEdited && document.tree.fileVersion.version == kKPKKdbxFileVersion4;
    }, 30.0), @"kdbx: Upgrade and Save saves the database");
    [document close];

    KPKTree *tree = reopened_tree(url);
    if (!tree) {
        return;
    }
    check(tree.fileVersion.format == KPKDatabaseFormatKdbx && tree.fileVersion.version == kKPKKdbxFileVersion4,
          @"kdbx: reopened, the file is KDBX 4.0");
    check([[KPKKeyDerivation keyDerivationWithParameters:tree.metaData.keyDerivationParameters]
              isMemberOfClass:KPKArgon2IDKeyDerivation.class],
          @"kdbx: reopened, it uses Argon2id");
    check(tree.allEntries.count == 1 && [tree.allEntries.firstObject.password isEqualToString:@"password"],
          @"kdbx: reopened, its entry and password are intact");
    check(!database_upgrade_is_needed(tree), @"kdbx: reopened, it is current");
}

/*
 * check_dont_ask_again — Not Now with "Don't ask again for this database"
 * ticked records the file, and the next time it is opened no offer comes.
 * The file itself is not changed.
 *
 * Inputs: none
 * Output: none
 */
static void
check_dont_ask_again(void)
{
    NSURL                      *url        = check_sample_copy(@"test_password_1234.kdbx");
    NSData                     *before     = [NSData dataWithContentsOfURL:url];
    MPDocument                 *document   = check_open_url(url);
    MPDocumentWindowController *controller = unlock_in_window(document);
    if (!controller) {
        return;
    }
    NSWindow *sheet    = offer_sheet(controller, 5.0);
    NSButton *dont_ask = check_button_titled(sheet.contentView, @"Don't ask again for this database");
    NSButton *not_now  = check_button_titled(sheet.contentView, @"Not Now");
    if (!check(dont_ask != nil && not_now != nil, @"don't ask: the offer has Not Now and Don't ask again")) {
        return;
    }
    [dont_ask performClick:nil];
    [not_now performClick:nil];
    check_spin(0.2);
    NSArray *declined = [NSUserDefaults.standardUserDefaults arrayForKey:kMPSettingsKeyDatabasesNotToUpgrade];
    check([declined containsObject:url.path.sha1HexDigest], @"don't ask: the file is remembered");
    check([[NSData dataWithContentsOfURL:url] isEqualToData:before], @"don't ask: the file is not changed");
    [document close];

    MPDocument *again = check_open_url(url);
    MPDocumentWindowController *again_controller = unlock_in_window(again);
    check(again_controller != nil && offer_sheet(again_controller, 1.0) == nil,
          @"don't ask: opened again, no offer comes");
    [again close];
}

/*
 * check_upgrade_kdb — a KeePass 1 database is saved as a new .kdbx file,
 * as Upgrade and Save As… does once its panel names the file: KDBX 4 with
 * Argon2id, its groups intact, the document now that file, and the .kdb
 * file unchanged.
 *
 * Inputs: none
 * Output: none
 */
static void
check_upgrade_kdb(void)
{
    NSURL      *kdb_url  = check_sample_copy(@"test_password_1234.kdb");
    NSData     *before   = [NSData dataWithContentsOfURL:kdb_url];
    MPDocument *document = check_open_url(kdb_url);
    if (!check_unlock(document)) {
        return;
    }
    check(database_upgrade_is_needed(document.tree), @"kdb: a KeePass 1 database is offered the upgrade");

    NSURL            *kdbx_url   = [kdb_url.URLByDeletingPathExtension URLByAppendingPathExtension:@"kdbx"];
    __block BOOL      done       = NO;
    __block NSError  *save_error = nil;
    database_upgrade_set_recommended_kdf(document.tree.metaData);
    [document saveToURL:kdbx_url ofType:MPKdbxDocumentUTI forSaveOperation:NSSaveAsOperation
      completionHandler:^(NSError *error) {
        save_error = error;
        done       = YES;
    }];
    check(check_wait(^BOOL {
        return done;
    }, 30.0) && save_error == nil, @"kdb: saved as a new .kdbx file");
    check([document.fileURL isEqual:kdbx_url] && [document.fileType isEqualToString:MPKdbxDocumentUTI],
          @"kdb: the document is now the .kdbx file");
    check([[NSData dataWithContentsOfURL:kdb_url] isEqualToData:before], @"kdb: the .kdb file is unchanged");
    [document close];

    KPKTree *tree = reopened_tree(kdbx_url);
    if (!tree) {
        return;
    }
    check(tree.fileVersion.format == KPKDatabaseFormatKdbx && tree.fileVersion.version >= kKPKKdbxFileVersion4,
          @"kdb: the new file is KDBX 4");
    check(!database_upgrade_is_needed(tree), @"kdb: the new file is current");
    NSArray *titles = [tree.allGroups valueForKey:@"title"];
    check([titles containsObject:@"Internet"] && [titles containsObject:@"eMail"], @"kdb: its groups came across");
}

/*
 * main — run the checks, in an application set up as Vault's, so the
 * document's window and its sheets can be built (it is never shown).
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
        check_upgrade_kdbx();
        check_dont_ask_again();
        check_upgrade_kdb();
        return check_result();
    }
}
