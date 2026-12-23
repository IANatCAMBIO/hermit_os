/*
 * import_merge_test — importing opens a new database and leaves the open one
 * alone, and merging a file another program has given a new key takes that
 * key over, so the next save does not put the old one back.
 */

#import "check.h"

/*
 * check_import — import an exported sample while another database is open.
 *
 * Inputs: none
 * Output: none
 */
static void
check_import(void)
{
    MPDocument *open = check_open_sample(@"test_password_1234.kdbx");
    if (!check_unlock(open)) {
        return;
    }
    NSURL           *xml_url = check_scratch_url(@"export.xml");
    KPKTree         *tree    = open.tree;
    KPKCompositeKey *key     = open.compositeKey;
    NSError         *error   = nil;
    check([open writeXMLToURL:xml_url error:&error], @"export: the XML file is written");
    NSDictionary *file = [NSFileManager.defaultManager attributesOfItemAtPath:xml_url.path error:NULL];
    check(file.filePosixPermissions == 0600, @"export: only the user can read it");
    check(![open writeXMLToURL:[xml_url URLByAppendingPathComponent:@"no.xml"] error:&error] && error != nil,
          @"export: a file that cannot be written gives an error");

    KPKTree *imported = [[KPKTree alloc] initWithXmlContentsOfURL:xml_url error:&error];
    if (!check(imported != nil, @"import: the exported XML is read")) {
        return;
    }
    MPDocument *made = [MPDocument open_imported_tree:imported];
    check(made != open && made.tree == imported, @"import: a new document holds the data");
    check(made.fileURL == nil && made.documentEdited, @"import: it is unsaved");
    check(made.windowControllers.count == 1 && made.windowControllers.firstObject.window.visible,
          @"import: it has a window");
    check([NSDocumentController.sharedDocumentController.documents containsObject:made],
          @"import: the document controller knows it");
    check(open.tree == tree && open.compositeKey == key && !open.documentEdited,
          @"import: the open database is unchanged");
    check([made changePassword:@"imported" keyFileURL:nil error:&error]
          && [made writeToURL:check_scratch_url(@"imported.kdbx") ofType:made.fileType error:&error],
          @"import: it saves once it has a password");
    [made updateChangeCount:NSChangeCleared];
    [made close];

    [@"not a database" writeToURL:xml_url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    check([[KPKTree alloc] initWithXmlContentsOfURL:xml_url error:&error] == nil,
          @"import: a file that is not KeePass XML gives nothing to open");
}

/*
 * check_merge — merge a document's own file after another document has
 * saved it with a new password.
 *
 * Inputs:
 *   changed_here — whether this document's password was changed too, later
 *                  and not yet saved, in which case it is kept
 *
 * Output: none
 */
static void
check_merge(BOOL changed_here)
{
    MPDocument *mine   = check_open_sample(@"test_password_1234.kdbx");
    MPDocument *theirs = mine ? check_open_url(mine.fileURL) : nil;
    NSError    *error  = nil;
    if (!check_unlock(mine) || !check_unlock(theirs)) {
        return;
    }
    check([theirs changePassword:@"theirs" keyFileURL:nil error:&error]
          && [theirs writeToURL:mine.fileURL ofType:mine.fileType error:&error],
          @"merge: another program saves the file with a new password");
    if (changed_here) {
        [mine changePassword:@"mine" keyFileURL:nil error:&error];
        mine.tree.metaData.masterKeyChanged = [NSDate dateWithTimeIntervalSinceNow:60];
    }
    [mine mergeWithContentsFromURL:mine.fileURL key:check_password_key(@"theirs")];
    NSDictionary *file = [NSFileManager.defaultManager attributesOfItemAtPath:mine.fileURL.path error:nil];
    check(check_wait(^bool { return [mine.fileModificationDate isEqual:file.fileModificationDate]; }, 30.0),
          @"merge: the file is read and merged");
    check([mine writeToURL:mine.fileURL ofType:mine.fileType error:&error], @"merge: the result is saved");

    NSString   *wanted   = changed_here ? @"mine" : @"theirs";
    MPDocument *reopened = check_open_url(mine.fileURL);
    check(check_try_unlock(reopened, check_password_key(wanted), nil, &error),
          changed_here ? @"merge: a password changed here since is kept"
                       : @"merge: the file keeps its new password");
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
        check_import();
        check_merge(NO);
        check_merge(YES);
        return check_result();
    }
}
