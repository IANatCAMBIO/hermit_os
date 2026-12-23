/*
 * database_test — working with a database, driven through Vault's own
 * document and window code on scratch copies of the sample databases:
 * open and unlock both formats, refuse a wrong password, search from the
 * toolbar's search field, add an entry and a group, edit a field and undo
 * the edit, lock and unlock again, and save to a new file that, reopened,
 * shows every change.
 */

#import "check.h"
#import "MPConstants.h"
#import "MPDocument.h"
#import "MPDocumentWindowController.h"
#import "MPEntrySearchContext.h"

/*
 * entry_titled — the first entry of a document with a title.
 *
 * Inputs:
 *   document — the unlocked document
 *   title    — the title
 *
 * Output: the entry, or nil.
 */
static KPKEntry *
entry_titled(MPDocument *document, NSString *title)
{
    for (KPKEntry *entry in document.tree.allEntries) {
        if ([entry.title isEqualToString:title]) {
            return entry;
        }
    }
    return nil;
}

/*
 * group_titled — the first group of a document with a title.
 *
 * Inputs:
 *   document — the unlocked document
 *   title    — the title
 *
 * Output: the group, or nil.
 */
static KPKGroup *
group_titled(MPDocument *document, NSString *title)
{
    for (KPKGroup *group in document.tree.allGroups) {
        if ([group.title isEqualToString:title]) {
            return group;
        }
    }
    return nil;
}

/*
 * check_open_both_formats — both samples open and unlock, and show what
 * they hold: the KDBX one its entry, the KDB one its two groups.
 *
 * Inputs: none
 * Output: none
 */
static void
check_open_both_formats(void)
{
    MPDocument *kdbx = check_open_sample(@"test_password_1234.kdbx");
    if (check_unlock(kdbx)) {
        KPKEntry *entry = entry_titled(kdbx, @"Entry");
        check(entry != nil && [entry.username isEqualToString:@"Username"]
                  && [entry.password isEqualToString:@"password"] && [entry.url isEqualToString:@"URL"],
              @"open: the KDBX sample shows its entry with user name, password and URL");
    }
    MPDocument *kdb = check_open_sample(@"test_password_1234.kdb");
    if (check_unlock(kdb)) {
        check(group_titled(kdb, @"Internet") != nil && group_titled(kdb, @"eMail") != nil,
              @"open: the KDB sample shows its groups Internet and eMail");
    }
}

/*
 * check_wrong_password — a wrong password leaves the database locked, with
 * an error to show, and the right one still opens it afterwards.
 *
 * Inputs: none
 * Output: none
 */
static void
check_wrong_password(void)
{
    MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
    NSError    *error    = nil;

    check(![document unlockWithPassword:check_password_key(@"wrong") keyFileURL:nil error:&error]
              && error.localizedDescription.length > 0 && document.encrypted,
          @"wrong password: refused, with an error, the database stays locked");
    check_unlock(document);
}

/*
 * search_results — search a document as the toolbar's search field does:
 * type into the field, enter search, and wait for the results.
 *
 * Inputs:
 *   document   — the unlocked document, with its window controller
 *   controller — that window controller
 *   text       — what to type into the search field
 *
 * Output: the entries found, or nil when no results came.
 */
static NSArray<KPKEntry *> *
search_results(MPDocument *document, MPDocumentWindowController *controller, NSString *text)
{
    __block NSArray *results = nil;
    id observer = [NSNotificationCenter.defaultCenter
        addObserverForName:MPDocumentDidChangeSearchResults
                    object:document
                     queue:nil
                usingBlock:^(NSNotification *note) {
        results = note.userInfo[kMPDocumentSearchResultsKey];
    }];

    controller.searchField.stringValue = text;
    [document enterSearchWithContext:[[MPEntrySearchContext alloc] initWithString:text flags:MPEntrySearchTitles]];
    check_wait(^bool {
        return results != nil;
    }, 5.0);
    [NSNotificationCenter.defaultCenter removeObserver:observer];
    [document exitSearch:nil];
    return results;
}

/*
 * check_search_timing — a burst of searches gives one result, that of the
 * last text; a search ended or a database locked meanwhile gives none.
 *
 * Inputs:
 *   document   — the unlocked document, with its window controller
 *   controller — that window controller
 *
 * Output: none
 */
static void
check_search_timing(MPDocument *document, MPDocumentWindowController *controller)
{
    __block NSUInteger posted = 0;
    __block NSArray   *last   = nil;
    id observer = [NSNotificationCenter.defaultCenter
        addObserverForName:MPDocumentDidChangeSearchResults
                    object:document
                     queue:nil
                usingBlock:^(NSNotification *note) {
        posted++;
        last = note.userInfo[kMPDocumentSearchResultsKey];
    }];
    [document enterSearchWithContext:[[MPEntrySearchContext alloc] initWithString:@"" flags:MPEntrySearchTitles]];
    for (NSString *text in @[@"n", @"no", @"no such title"]) {
        controller.searchField.stringValue = text;
        [document updateSearch:nil];
    }
    check_wait(^bool { return posted > 1; }, 0.5);
    check(posted == 1 && last != nil && last.count == 0, @"search: fast typing is one search, for the last text");

    [document updateSearch:nil];
    [document exitSearch:nil];
    check_wait(^bool { return posted > 1; }, 0.5);
    check(posted == 1, @"search: one that was ended gives no results");
    controller.searchField.stringValue = @"";
    [NSNotificationCenter.defaultCenter removeObserver:observer];
}

/*
 * check_search — the toolbar's search finds the sample's entry by part of
 * its title, ignoring case, and finds nothing for text no title holds.
 *
 * Inputs:
 *   document   — the unlocked KDBX sample
 *   controller — its window controller
 *
 * Output: none
 */
static void
check_search(MPDocument *document, MPDocumentWindowController *controller)
{
    if (!check(controller.searchField != nil, @"search: the window has its search field")) {
        return;
    }
    NSArray *found = search_results(document, controller, @"ntr");
    check(found.count == 1 && [[found.firstObject title] isEqualToString:@"Entry"],
          @"search: \"ntr\" finds the entry titled Entry");
    found = search_results(document, controller, @"ENTRY");
    check(found.count == 1, @"search: \"ENTRY\" finds it too, ignoring case");
    found = search_results(document, controller, @"no such title");
    check(found != nil && found.count == 0, @"search: text no title holds finds nothing");
}

/*
 * check_add_and_edit — add a group and an entry in it, then edit the
 * entry's fields and undo one edit, as the inspector and Edit > Undo do.
 *
 * Inputs:
 *   document — the unlocked KDBX sample
 *
 * Output: none
 */
static void
check_add_and_edit(MPDocument *document)
{
    NSUInteger groups  = document.tree.allGroups.count;
    NSUInteger entries = document.tree.allEntries.count;

    KPKGroup *group = [document createGroup:document.root];
    check(group != nil && document.tree.allGroups.count == groups + 1, @"add: a new group is in the tree");
    group.title = @"Scratch Group";

    KPKEntry *entry = [document createEntry:group];
    check(entry != nil && entry.parent == group && document.tree.allEntries.count == entries + 1,
          @"add: a new entry is in the new group");
    entry.title    = @"Scratch Entry";
    entry.username = @"scratch-user";
    entry.password = @"scratch-password";

    /* The undo manager groups the changes of one turn of the run loop,
     * one event in the app: a turn after each edit makes it one undo step. */
    check_spin(0.05);

    KPKEntry *sample = entry_titled(document, @"Entry");
    sample.username = @"edited-user";
    check_spin(0.05);
    check_str(sample.username, @"edited-user", @"edit: the sample entry's user name changes");
    [document.undoManager undo];
    check_str(sample.username, @"Username", @"edit: Undo puts the user name back");
    check_str(entry.username, @"scratch-user", @"edit: Undo leaves the earlier edits alone");
    sample.username = @"edited-user";
    check_spin(0.05);
    check(document.isDocumentEdited, @"edit: the document is marked as edited");
}

/*
 * check_lock_unlock — locking a saved database hides its tree; unlocking
 * reads it back from the file, changes and all.
 *
 * Inputs:
 *   document — the unlocked KDBX sample, saved
 *
 * Output: none
 */
static void
check_lock_unlock(MPDocument *document)
{
    check(!document.isDocumentEdited, @"lock: the saved database has no unsaved changes");
    [document lockDatabase:nil];
    check(check_wait(^bool {
        return document.encrypted && document.tree == nil;
    }, 10.0), @"lock: the database locks and its tree is gone");
    if (check_unlock(document)) {
        check(entry_titled(document, @"Scratch Entry") != nil, @"lock: unlocked again, the saved new entry is there");
    }
}

/*
 * check_save_and_reopen — Save As to a new scratch file, then open that
 * file afresh: every change is there.
 *
 * Inputs:
 *   document — the unlocked, edited KDBX sample
 *
 * Output: none
 */
static void
check_save_and_reopen(MPDocument *document)
{
    NSURL         *url  = check_scratch_url(@"saved.kdbx");
    __block BOOL   done = NO;
    __block NSError *save_error = nil;

    [document saveToURL:url
                 ofType:MPKdbxDocumentUTI
       forSaveOperation:NSSaveAsOperation
      completionHandler:^(NSError *error) {
        save_error = error;
        done       = YES;
    }];
    check(check_wait(^bool {
        return done;
    }, 30.0) && save_error == nil, [NSString stringWithFormat:@"save: Save As writes a new file%@",
                                       save_error ? [@": " stringByAppendingString:save_error.localizedDescription] : @""]);

    MPDocument *reopened = check_open_url(url);
    if (!check_unlock(reopened)) {
        return;
    }
    KPKEntry *entry = entry_titled(reopened, @"Scratch Entry");
    check(entry != nil && [entry.parent.title isEqualToString:@"Scratch Group"],
          @"save: reopened, the new entry is in the new group");
    check([entry.username isEqualToString:@"scratch-user"] && [entry.password isEqualToString:@"scratch-password"],
          @"save: reopened, the new entry keeps its user name and password");
    check_str(entry_titled(reopened, @"Entry").username, @"edited-user", @"save: reopened, the edited field is saved");
}

/*
 * main — run the checks, in an application set up as Vault's, so the
 * document's window can be built (it is never shown).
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

        check_open_both_formats();
        check_wrong_password();

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (check_unlock(document)) {
            [document makeWindowControllers];
            MPDocumentWindowController *controller = document.windowControllers.firstObject;
            check(controller.window != nil, @"window: the database window is built");
            check_search(document, controller);
            check_search_timing(document, controller);
            check_add_and_edit(document);
            check_save_and_reopen(document);
            check_lock_unlock(document);
            [document close];
        }
        return check_result();
    }
}
