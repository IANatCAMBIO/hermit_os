/*
 * file_change_lock_test — the database locks while the "file changed"
 * question is open: what is in the file is kept, and so is what was not
 * saved yet.
 */

#import "check.h"

/*
 * change_file — change the database's file as another program would.
 *
 * Inputs:
 *   document — the document whose file it is
 *   title    — the title of the entry the other program adds
 *   key      — the key it saves with
 * Output: whether it was written.
 */
static BOOL
change_file(MPDocument *document, NSString *title, KPKCompositeKey *key)
{
    KPKTree  *tree  = [[KPKTree alloc] initWithContentsOfUrl:document.fileURL key:document.compositeKey error:NULL];
    KPKEntry *entry = [tree createEntry:tree.root];
    entry.title = title;
    [entry addToGroup:tree.root];
    NSData *data = [tree encryptWithKey:key format:KPKDatabaseFormatKdbx error:NULL];
    BOOL written = [data writeToURL:document.fileURL options:0 error:NULL];
    NSDate *later = [NSDate dateWithTimeIntervalSinceNow:60];
    [NSFileManager.defaultManager setAttributes:@{ NSFileModificationDate: later } ofItemAtPath:document.fileURL.path error:NULL];
    return written;
}

/*
 * ask — have the document notice the change and show its question.
 *
 * Inputs:
 *   document — the document
 * Output: whether the question is shown.
 */
static BOOL
ask(MPDocument *document)
{
    [document presentedItemDidChange];
    return check_wait(^bool {
        return document.windowForSheet.attachedSheet != nil;
    }, 10.0);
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
        [NSUserDefaults.standardUserDefaults setInteger:MPFileChangeStrategyAsk forKey:kMPSettingsKeyFileChangeStrategy];
        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }
        [document makeWindowControllers];
        [document showWindows];
        NSArray *(^titles)(void) = ^{
            return [document.tree.allEntries valueForKey:@"title"];
        };
        BOOL (^locks)(void) = ^bool {
            [document lockDatabase:nil];
            return check_wait(^bool {
                return document.encrypted;
            }, 30.0);
        };

        check(change_file(document, @"Theirs 1", document.compositeKey) && ask(document), @"nothing unsaved: the question is asked");
        check(locks(), @"nothing unsaved: the database locks all the same");
        check(check_unlock(document) && [titles() containsObject:@"Theirs 1"], @"nothing unsaved: the file's version is read at the unlock");

        check(change_file(document, @"Theirs 2", document.compositeKey) && ask(document), @"unsaved: the question is asked");
        document.tree.allEntries.firstObject.title = @"Mine";
        [document updateChangeCount:NSChangeDone];
        check(locks(), @"unsaved: the database locks all the same");
        check(check_unlock(document) && [titles() containsObject:@"Theirs 2"] && [titles() containsObject:@"Mine"],
              @"unsaved: both changes are kept");

        KPKCompositeKey *other = composite_key_create(@"another password", nil, NULL);
        check(change_file(document, @"Theirs 3", other) && ask(document), @"another key: the question is asked");
        [document updateChangeCount:NSChangeDone];
        [document lockDatabase:nil];
        check(!document.encrypted && document.windowForSheet.attachedSheet != nil,
              @"another key: neither version is dropped, the question stays");
        return check_result();
    }
}
