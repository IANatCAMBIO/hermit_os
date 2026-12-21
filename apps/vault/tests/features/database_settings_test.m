/*
 * database_settings_test — Database Settings' Security tab, driven
 * through its own controls on a scratch copy of the KDBX sample: choosing
 * Argon2id and pressing Generate Parameters measures this Mac and fills in
 * the iterations for about one second at the memory and threads shown,
 * and OK puts them on the database.
 */

#import "check.h"
#import "MPDatabaseSettingsWindowController.h"
#import "MPDocument.h"

/*
 * check_argon2_generate_parameters — on the Security tab, pick Argon2id,
 * set its iterations to 1, press Generate Parameters, wait for the button
 * to come back, and press OK.
 *
 * Inputs:
 *   document — the unlocked sample
 *
 * Output: none
 */
static void
check_argon2_generate_parameters(MPDocument *document)
{
    MPDatabaseSettingsWindowController *settings = [[MPDatabaseSettingsWindowController alloc] init];
    [document addWindowController:settings];
    check(settings.window != nil, @"settings: the Database Settings window is built");
    [settings showSettingsTab:MPDatabaseSettingsTabSecurity];

    NSPopUpButton *kdf_popup = settings.keyDerivationPopupButton;
    NSInteger      argon2id  = [kdf_popup indexOfItemWithRepresentedObject:[KPKArgon2IDKeyDerivation uuid]];
    if (!check(argon2id >= 0, @"settings: the key derivation menu offers Argon2id")) {
        return;
    }
    [kdf_popup selectItemAtIndex:argon2id];
    [kdf_popup sendAction:kdf_popup.action to:kdf_popup.target];
    check([settings.keyDerivationSettingsTabView.selectedTabViewItem.identifier isEqual:[KPKArgon2IDKeyDerivation uuid]],
          @"settings: choosing Argon2id shows its parameters");
    check(settings.argon2idMemoryTextField.stringValue.length > 0 && settings.argon2idThreadsTextField.integerValue == 4,
          @"settings: Argon2id starts at the default memory and 4 threads");

    settings.argon2idIterationsTextField.integerValue = 1;
    NSButton *generate = settings.createKeyDerivationParametersButton;
    [generate performClick:nil];
    check(!generate.enabled, @"settings: Generate Parameters is disabled while it measures");
    check(check_wait(^BOOL {
        return generate.enabled;
    }, 30.0), @"settings: Generate Parameters finishes and is enabled again");
    NSInteger iterations = settings.argon2idIterationsTextField.integerValue;
    check(iterations > 1, [NSString stringWithFormat:@"settings: it fills in the iterations (%ld)", (long)iterations]);

    NSButton *save = check_button_titled(settings.window.contentView, @"OK");
    if (!check(save != nil, @"settings: the window has OK")) {
        return;
    }
    [save performClick:nil];
    KPKKeyDerivation *kdf = [KPKKeyDerivation keyDerivationWithParameters:document.tree.metaData.keyDerivationParameters];
    check([kdf isMemberOfClass:KPKArgon2IDKeyDerivation.class]
              && ((KPKArgon2DKeyDerivation *)kdf).iterations == (uint64_t)iterations
              && ((KPKArgon2DKeyDerivation *)kdf).memory == 64 * 1024 * 1024,
          @"settings: OK puts Argon2id with the measured iterations at 64 MiB on the database");

    [kdf randomize]; /* the salt saving adds */
    NSDate *start = [NSDate date];
    [kdf deriveData:[@"1234" dataUsingEncoding:NSUTF8StringEncoding]];
    double seconds = -start.timeIntervalSinceNow;
    check(seconds > 0.3 && seconds < 3.0,
          [NSString stringWithFormat:@"settings: unlocking with them takes about a second (%.2f s)", seconds]);
    [document removeWindowController:settings];
}

/*
 * main — run the checks, in an application set up as Vault's, so the
 * settings window can be built (it is never shown).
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
        if (check_unlock(document)) {
            check_argon2_generate_parameters(document);
        }
        return check_result();
    }
}
