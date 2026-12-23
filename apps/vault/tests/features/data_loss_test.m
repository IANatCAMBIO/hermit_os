/*
 * data_loss_test — a file that cannot be read never replaces what is open or
 * becomes an empty attachment, and locking saves an edit made while the
 * save before it was running.
 */

#import "check.h"

@interface MPDocument (DataLossTest)
- (void)_lockDatabaseForDocument:(NSDocument *)document didSave:(BOOL)didSave contextInfo:(void *)contextInfo;
@end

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
        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }
        [document makeWindowControllers];
        (void)document.windowControllers.firstObject.window;
        NSURL    *missing = check_scratch_url(@"missing.bin");
        KPKTree  *tree    = document.tree;
        KPKEntry *entry   = document.tree.allEntries.firstObject;
        NSError  *error   = nil;

        check(![document revertToContentsOfURL:missing ofType:document.fileType error:&error] && error != nil,
              @"revert: a file that cannot be read is refused, with an error");
        check(document.tree == tree && !document.encrypted, @"revert: the open database stays open");

        NSUInteger before = entry.binaries.count;
        [document addAttachment:missing toEntry:entry];
        check(entry.binaries.count == before && !document.documentEdited,
              @"attachment: a file that cannot be read adds nothing");
        for (NSWindow *sheet in document.windowForSheet.sheets) {
            [document.windowForSheet endSheet:sheet];
        }
        NSURL *file = check_scratch_url(@"note.txt");
        [@"text" writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [document addAttachment:file toEntry:entry];
        check(entry.binaries.count == before + 1 && entry.binaries.lastObject.data.length == 4,
              @"attachment: a file that can is added with its data");

        /* As the end of a save during which the entry was edited. */
        entry.title = @"Edited while saving";
        [document updateChangeCount:NSChangeDone];
        [document _lockDatabaseForDocument:document didSave:YES contextInfo:NULL];
        check(check_wait(^bool {
            return document.encrypted;
        }, 30.0), @"lock: the database locks");
        if (check_unlock(document)) {
            NSArray *titles = [document.tree.allEntries valueForKey:@"title"];
            check([titles containsObject:@"Edited while saving"], @"lock: the edit made during the save is kept");
        }
        return check_result();
    }
}
