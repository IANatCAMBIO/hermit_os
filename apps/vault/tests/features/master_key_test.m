/*
 * master_key_test — a database locked with a password only, a key file
 * only, and both, driven through Change Password and the unlock form's own
 * Unlock button on scratch copies of the KDBX sample. A key file that
 * cannot be read is refused by both, and the old key stays in use.
 */

#import "check.h"
#import "MPPasswordInputController.h"

/*
 * submit_unlock — fill in a new unlock form and press Unlock.
 *
 * Inputs:
 *   password — the password, or nil to untick the form's password
 *   key_url  — the key file, or nil for none
 *
 * Output: the key the form handed over, or nil when it handed over none.
 */
static KPKCompositeKey *
submit_unlock(NSString *password, NSURL *key_url)
{
    MPPasswordInputController *form = [[MPPasswordInputController alloc] init];
    __block KPKCompositeKey   *key  = nil;

    (void)form.view;
    [form requestPasswordWithMessage:nil cancelLabel:nil completionHandler:^BOOL(KPKCompositeKey *made, NSURL *url,
                                                                                 BOOL cancelled, NSError **error) {
        key = made;
        return YES;
    }];
    [form setValue:@(password != nil) forKey:@"enablePassword"];
    ((NSTextField *)[form valueForKey:@"passwordTextField"]).stringValue = password ?: @"";
    ((NSPathControl *)[form valueForKey:@"keyPathControl"]).URL          = key_url;
    [(NSButton *)[form valueForKey:@"unlockButton"] performClick:nil];
    return key;
}

/*
 * check_change — change a sample's key, save it, and unlock the saved file
 * with what the unlock form makes of the same password and key file.
 *
 * Inputs:
 *   password — the new password, or nil for none
 *   key_url  — the new key file, or nil for none
 *   what     — the case, for the report
 *
 * Output: none
 */
static void
check_change(NSString *password, NSURL *key_url, NSString *what)
{
    MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
    NSError    *error    = nil;

    if (!check_unlock(document)) {
        return;
    }
    check([document changePassword:password keyFileURL:key_url error:&error] && error == nil,
          [what stringByAppendingString:@": the key is changed"]);
    check(document.documentEdited, [what stringByAppendingString:@": the database has a change to save"]);
    check([document writeToURL:document.fileURL ofType:document.fileType error:&error],
          [what stringByAppendingString:@": the database is written"]);

    MPDocument      *reopened = check_open_url(document.fileURL);
    KPKCompositeKey *key      = submit_unlock(password, key_url);
    check(key != nil, [what stringByAppendingString:@": Unlock hands over a key"]);
    check(![reopened unlockWithPassword:check_password_key(@"1234") keyFileURL:nil error:NULL],
          [what stringByAppendingString:@": the old password no longer opens it"]);
    check(key != nil && [reopened unlockWithPassword:key keyFileURL:key_url error:&error],
          [what stringByAppendingString:@": the new key opens it"]);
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
        NSURL *key_url = check_scratch_url(@"master.keyx");
        NSURL *missing = check_scratch_url(@"missing.keyx");
        check([[NSData kpk_generateKeyfileDataOfType:KPKKeyFileTypeXMLVersion2] writeToURL:key_url atomically:YES],
              @"a key file is written");

        check_change(@"new password", nil, @"password only");
        check_change(nil, key_url, @"key file only");
        check_change(@"new password", key_url, @"password and key file");

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (check_unlock(document)) {
            KPKCompositeKey *before = document.compositeKey;
            NSError         *error  = nil;
            check(![document changePassword:@"new password" keyFileURL:missing error:&error] && error != nil,
                  @"a key file that cannot be read: the change is refused, with an error");
            check(document.compositeKey == before && !document.documentEdited,
                  @"a key file that cannot be read: the old key stays in use");
        }
        check(submit_unlock(@"1234", missing) == nil, @"a key file that cannot be read: Unlock hands over no key");
        return check_result();
    }
}
