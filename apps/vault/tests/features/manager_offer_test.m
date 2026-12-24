/*
 * manager_offer_test — a new database (manager_offer.h): the save panel
 * starts in the shared database's folder, and only for a database without a
 * file; the question about Hermit OS Database Manager names the file, says
 * when it would take the manager off another one, and is not asked about
 * the file the manager has already.
 */

#import "check.h"
#import "MPConstants.h"
#import "manager_offer.h"
#import "vault_proof.h"

/* A document that can be saved though a test bundle declares no document
 * types, which the save panel's Format menu is made from. */
@interface test_document : MPDocument
@end

@implementation test_document
- (NSArray<NSString *> *)
writableTypesForSaveOperation:(NSSaveOperationType)operation
{
    return @[MPKdbxDocumentUTI, MPKdbDocumentUTI];
}
@end

/*
 * same_folder — whether two folders are one, however their URLs are spelled.
 *
 * Inputs:
 *   a, b — the folders; nil is no folder
 *
 * Output: YES when they are.
 */
static BOOL
same_folder(NSURL *a, NSURL *b)
{
    return a != nil && b != nil && [a.URLByResolvingSymlinksInPath.path isEqualToString:b.URLByResolvingSymlinksInPath.path];
}

/*
 * check_folder — where the save panel starts.
 *
 * Inputs: none
 * Output: none
 */
static void
check_folder(void)
{
    NSURL *shared = [NSURL fileURLWithPath:@(getenv(SHARED_DB_ENV_VAR))].URLByDeletingLastPathComponent;
    NSURL *other  = [NSURL fileURLWithPath:NSHomeDirectory()];
    check(same_folder(manager_offer_folder(), shared), @"folder: the shared database's");

    NSSavePanel *panel  = [NSSavePanel savePanel];
    MPDocument  *fresh  = [[test_document alloc] initWithType:MPKdbxDocumentUTI error:NULL];
    panel.directoryURL  = other;
    check([fresh prepareSavePanel:panel] && same_folder(panel.directoryURL, shared),
          @"folder: a new database's save panel starts there");

    MPDocument *saved  = [[test_document alloc] initWithContentsOfURL:check_sample_copy(@"test_password_1234.kdbx")
                                                               ofType:MPKdbxDocumentUTI error:NULL];
    panel.directoryURL = other;
    check([saved prepareSavePanel:panel] && same_folder(panel.directoryURL, other),
          @"folder: that of a database with a file is left alone");
    [fresh close];
    [saved close];
}

/*
 * check_question — what is asked, and when.
 *
 * Inputs: none
 * Output: none
 */
static void
check_question(void)
{
    NSURL *url = check_sample_copy(@"test_password_1234.kdbx");
    check(manager_offer_managed() == nil, @"question: no file is managed at first");
    NSAlert *alert = manager_offer_question(url, nil);
    check([alert.messageText containsString:url.lastPathComponent] && alert.buttons.count == 2
              && [alert.buttons[0].keyEquivalent isEqualToString:@"\r"],
          @"question: names the file, Return means yes");

    shared_db *db = vault_proof_open();
    shared_settings_set(db, SHARED_SETTING_VAULT_PATH, "/elsewhere/Master.kdbx", NULL);
    shared_db_close(db);
    check([manager_offer_managed() isEqualToString:@"/elsewhere/Master.kdbx"], @"question: the managed file is read");
    alert = manager_offer_question(url, manager_offer_managed());
    check([alert.informativeText containsString:@"/elsewhere/Master.kdbx"]
              && alert.buttons[0].keyEquivalent.length == 0 && [alert.buttons[1].keyEquivalent isEqualToString:@"\r"],
          @"question: says which file would be dropped, Return means no");

    NSURL *link = check_scratch_url(@"link.kdbx");
    [NSFileManager.defaultManager createSymbolicLinkAtURL:link withDestinationURL:url error:NULL];
    check(manager_offer_question(url, url.path) == nil && manager_offer_question(link, url.path) == nil,
          @"question: not asked about the managed file, nor through a link");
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
        check_folder();
        check_question();
        return check_result();
    }
}
