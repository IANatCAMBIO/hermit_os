/*
 * check.h — the harness every Vault test program shares: one line per
 * check ("ok  " or "FAIL"), a failure count that becomes the exit status,
 * scratch copies of the sample databases (tests/data, password 1234)
 * opened as Vault opens a database, and a way to let the main run loop
 * turn.  Each test is a plain main() that calls check_setup() first
 * and returns check_result().
 *
 * Tests never touch the user's data.  The Makefile runs each program from
 * a bundle of its own (identifier io.camb.hermit.vault.test.<name>) with
 * HOME and CFFIXED_USER_HOME pointing into a scratch folder under
 * build/tests/run, VAULT_TEST_SCRATCH naming that folder and
 * VAULT_TEST_DATA naming tests/data.  The preferences of a process live in
 * the domain of its bundle identifier, and cfprefsd ignores HOME, so
 * check_setup refuses to run under Vault's own identifier and empties the
 * test's domain; it is emptied again as the test exits.
 */

#ifndef VAULT_TESTS_CHECK_H
#define VAULT_TESTS_CHECK_H

#import <Cocoa/Cocoa.h>
#import <KeePassKit/KeePassKit.h>

#import "KPKFormat+MPUTIDetection.h"
#import "MPAppDelegate.h"
#import "MPDocument.h"
#import "MPSettingsHelper.h"
#import "composite_key.h"
#import "vault_main_menu.h"
#import "shared_db.h"
#import "test_check.h"

#define CHECK_BUNDLE_PREFIX @"io.camb.hermit.vault.test."

/*
 * check_forget_settings — empty this program's preference domain, so a
 * run starts from and leaves behind no settings.
 *
 * Inputs: none
 * Output: none
 */
static inline void
check_forget_settings(void)
{
    [NSUserDefaults.standardUserDefaults
        removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
}

/*
 * check_setup — refuse to run outside the sandbox the Makefile sets up,
 * then start from empty settings with Vault's defaults registered, as
 * Vault registers them at launch.  Exits with status 2 when the program
 * is not in a test bundle, or when VAULT_TEST_SCRATCH or VAULT_TEST_DATA
 * is missing or the scratch folder is not under build/tests.
 *
 * Inputs: none
 * Output: none
 */
static inline void
check_setup(void)
{
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    NSString *scratch    = NSProcessInfo.processInfo.environment[@"VAULT_TEST_SCRATCH"];
    NSString *data       = NSProcessInfo.processInfo.environment[@"VAULT_TEST_DATA"];

    if (![identifier hasPrefix:CHECK_BUNDLE_PREFIX] || ![scratch containsString:@"/build/tests/"]
        || [scratch containsString:@"/.."] || data.length == 0
        || ![NSHomeDirectory() hasPrefix:scratch]) {
        fprintf(stderr, "run the tests with `make test` (they need the sandbox it sets up)\n");
        exit(2);
    }
    /* One line at a time, so a test killed for hanging shows how far it got. */
    setvbuf(stdout, NULL, _IOLBF, 0);
    /* The shared database, which Vault never creates, as the Database Manager would have made it. */
    const char *shared = getenv(SHARED_DB_ENV_VAR);
    if (shared == NULL || ![@(shared) hasPrefix:scratch]) {
        fprintf(stderr, "refusing to run: %s must name a file in the scratch folder\n", SHARED_DB_ENV_VAR);
        exit(2);
    }
    shared_db_close(shared_db_open(shared, NULL));
    check_forget_settings();
    atexit(check_forget_settings);
    [MPSettingsHelper setupDefaults];
}

/*
 * check_launch_app — set the application up as Vault's main() does (its
 * delegate, which registers the value transformers and the document
 * controller, and the menu bar), as an accessory application so no Dock
 * icon appears and the user's front app keeps the keyboard.  It does not
 * finish launching: that would start Vault's daemons (global Auto-Type
 * hot key, idle lock) and its welcome window.
 *
 * Inputs: none
 * Output: the application delegate (kept for the life of the program).
 */
static inline MPAppDelegate *
check_launch_app(void)
{
    static MPAppDelegate *delegate;

    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    delegate       = [[MPAppDelegate alloc] init];
    NSApp.delegate = delegate;
    vault_install_main_menu(delegate);
    return delegate;
}

/*
 * check_scratch_url — a path inside this run's scratch folder.
 *
 * Inputs:
 *   name — the file name
 *
 * Output: its URL (the file need not exist).
 */
static inline NSURL *
check_scratch_url(NSString *name)
{
    NSString *scratch = NSProcessInfo.processInfo.environment[@"VAULT_TEST_SCRATCH"];
    return [NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:name]];
}

/*
 * check_sample_copy — copy one of the sample databases in tests/data into
 * a folder of its own in the scratch folder, keeping its name (it shows
 * in window titles), so a test can open, change and save it without
 * touching the original.
 *
 * Inputs:
 *   name — the sample's file name, such as test_password_1234.kdbx
 *
 * Output: the copy's URL, or nil (and a failed check) when it could not
 * be made.
 */
static inline NSURL *
check_sample_copy(NSString *name)
{
    static int copies;
    NSString *data   = NSProcessInfo.processInfo.environment[@"VAULT_TEST_DATA"];
    NSURL    *from   = [NSURL fileURLWithPath:[data stringByAppendingPathComponent:name]];
    NSURL    *folder = check_scratch_url([NSString stringWithFormat:@"copy-%d", ++copies]);
    NSURL    *to     = [folder URLByAppendingPathComponent:name];
    NSError  *error  = nil;

    if (![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil
                                                      error:&error]
        || ![NSFileManager.defaultManager copyItemAtURL:from toURL:to error:&error]) {
        check(NO, [NSString stringWithFormat:@"copy the sample %@: %@", name, error.localizedDescription]);
        return nil;
    }
    return to;
}

/*
 * check_password_key — the composite key Vault's password prompt builds
 * for a password and no key file.
 *
 * Inputs:
 *   password — the password
 *
 * Output: the key.
 */
static inline KPKCompositeKey *
check_password_key(NSString *password)
{
    return composite_key_create(password, nil, NULL);
}

/*
 * check_open_url — open a database file as Vault does: its type read from
 * its contents (as MPDocumentController does), then an MPDocument of that
 * type, still locked.  Records whether that worked.
 *
 * Inputs:
 *   url — the file
 *
 * Output: the locked document, or nil.
 */
static inline MPDocument *
check_open_url(NSURL *url)
{
    NSString   *type     = url ? [KPKFormat.sharedFormat typeForContentOfURL:url] : nil;
    NSError    *error    = nil;
    MPDocument *document = type ? [[MPDocument alloc] initWithContentsOfURL:url ofType:type error:&error] : nil;

    check(document != nil && error == nil && document.encrypted,
          [NSString stringWithFormat:@"%@ opens, locked, as %@", url.lastPathComponent, type]);
    return document;
}

/*
 * check_open_sample — open a scratch copy of a sample database, locked.
 *
 * Inputs:
 *   name — the sample's file name, such as test_password_1234.kdbx
 *
 * Output: the locked document, or nil.
 */
static inline MPDocument *
check_open_sample(NSString *name)
{
    NSURL *url = check_sample_copy(name);
    return url ? check_open_url(url) : nil;
}

/*
 * check_try_unlock — try a key on a locked document and wait for the answer.
 *
 * Inputs:
 *   document     — the locked document (nil allowed: NO)
 *   key          — the key
 *   key_file_url — the key file it was made with, or nil
 *   error        — receives why it did not open; may be NULL
 *
 * Output: whether it unlocked.
 */
static inline BOOL
check_try_unlock(MPDocument *document, KPKCompositeKey *key, NSURL *key_file_url, NSError **error)
{
    __block bool     answered = false;
    __block BOOL     opened   = NO;
    __block NSError *reason   = nil;

    [document unlock_with_key:key key_file:key_file_url done:^(BOOL unlocked, NSError *why) {
        opened   = unlocked;
        reason   = why;
        answered = true;
    }];
    if (document) {
        check_pump(&answered, 30.0);
    }
    if (error) {
        *error = reason;
    }
    return opened;
}

/*
 * check_unlock — unlock a document with the samples' password, 1234, and
 * record whether that worked.
 *
 * Inputs:
 *   document — the locked document (nil allowed: the check fails)
 *
 * Output: whether it unlocked.
 */
static inline BOOL
check_unlock(MPDocument *document)
{
    NSError *error = nil;
    BOOL     ok    = check_try_unlock(document, check_password_key(@"1234"), nil, &error);

    return check(ok && error == nil && !document.encrypted && document.tree != nil,
                 [NSString stringWithFormat:@"%@ unlocks with its password", document.fileURL.lastPathComponent]);
}

/*
 * check_button_titled — the first button with a title in a view's subtree.
 *
 * Inputs:
 *   view  — where to look
 *   title — the title
 *
 * Output: the button, or nil.
 */
static inline NSButton *
check_button_titled(NSView *view, NSString *title)
{
    if ([view isKindOfClass:NSButton.class] && [((NSButton *)view).title isEqualToString:title]) {
        return (NSButton *)view;
    }
    for (NSView *subview in view.subviews) {
        NSButton *found = check_button_titled(subview, title);
        if (found) {
            return found;
        }
    }
    return nil;
}

#endif /* VAULT_TESTS_CHECK_H */
