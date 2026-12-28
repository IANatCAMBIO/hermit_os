/*
 * menu_bar_test — Vault in the menu bar: with the setting on (the default)
 * the chest is in the menu bar, Minimize hides a window into it and Vault
 * leaves the Dock, and the chest brings the window back; turning the
 * setting off takes the chest away, brings hidden windows back and gives
 * Minimize back to the Dock.  Closing a database's window closes it, or
 * with "Keep databases unlocked" on hides it, still unlocked.  The window is transparent, so nothing shows;
 * Vault's Dock icon does come and go as it would for the user.
 */

#import "check.h"
#import "MPSecurityPreferencesController.h"
#import "MPSettingsHelper.h"
#import "vault_menu_bar.h"

/*
 * test_window — a titled window with a Minimize button, on screen but
 * transparent, announced as key as AppKit would once the user clicks it.
 *
 * Inputs: none
 * Output: the window.
 */
static NSWindow *
test_window(void)
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 200)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.releasedWhenClosed = NO;
    window.alphaValue = 0;
    [window orderFront:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:window];
    return window;
}

/*
 * wait_policy — wait for Vault to be in or out of the Dock.
 *
 * Inputs:
 *   want — the activation policy
 *
 * Output: whether it got there in time.
 */
static BOOL
wait_policy(NSApplicationActivationPolicy want)
{
    return check_wait(^bool {
        return NSApp.activationPolicy == want;
    }, 3.0);
}

/*
 * set_menu_bar_setting — turn "Keep Vault in the menu bar" on or off as
 * the Settings checkbox does, and wait for the chest to follow.
 *
 * Inputs:
 *   menu_bar — Vault's menu bar object
 *   on       — the setting
 *
 * Output: whether the chest followed in time.
 */
static BOOL
set_menu_bar_setting(vault_menu_bar *menu_bar, BOOL on)
{
    [NSUserDefaults.standardUserDefaults setBool:on forKey:kMPSettingsKeyShowInMenuBar];
    return check_wait(^bool {
        return (menu_bar.status_item != nil) == on;
    }, 3.0);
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
        MPAppDelegate  *delegate = check_launch_app();
        vault_menu_bar *menu_bar = delegate.menu_bar;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;

        check([defaults boolForKey:kMPSettingsKeyShowInMenuBar], @"setting: Keep Vault in the menu bar is on by default");
        [menu_bar start];
        NSStatusBarButton *chest = menu_bar.status_item.button;
        check(chest != nil, @"item: the chest is in the menu bar");
        check(chest.image != nil && NSEqualSizes(chest.image.size, NSMakeSize(20, 20)),
              @"item: it shows the chest at 20 points");
        check(wait_policy(NSApplicationActivationPolicyAccessory), @"dock: with no window open Vault is not in the Dock");

        NSMenuItem *minimize = nil;
        for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
            for (NSMenuItem *item in menu.submenu.itemArray) {
                minimize = item.action == @selector(minimize_window:) ? item : minimize;
            }
        }
        check(minimize != nil && minimize.target == menu_bar && [minimize.keyEquivalent isEqualToString:@"m"],
              @"menu: Window ▸ Minimize (⌘M) goes to the menu bar object");

        NSWindow *window = test_window();
        NSButton *yellow = [window standardWindowButton:NSWindowMiniaturizeButton];
        check(check_wait(^bool {
            return yellow.target == menu_bar && yellow.action == @selector(minimize_window:);
        }, 3.0), @"window: its Minimize button is taken over");
        check(wait_policy(NSApplicationActivationPolicyRegular), @"dock: with a window open Vault is in the Dock");

        [yellow performClick:nil];
        check(!window.visible && !window.miniaturized, @"minimize: the window is hidden, not put in the Dock");
        check(wait_policy(NSApplicationActivationPolicyAccessory), @"minimize: Vault leaves the Dock");

        [menu_bar show_vault:nil];
        check(window.visible, @"chest: Show Vault brings the hidden window back");
        check(wait_policy(NSApplicationActivationPolicyRegular), @"chest: Vault is back in the Dock");

        [NSApp deactivate];
        check(check_wait(^bool {
            return !NSApp.active;
        }, 3.0), @"click: (Vault is not in front)");
        [chest performClick:nil];
        check(!window.visible, @"click: the chest hides the window though Vault is not in front");
        [chest performClick:nil];
        check(window.visible, @"click: and shows it again");

        [defaults setBool:YES forKey:kMPSettingsKeyQuitOnLastWindowClose];
        check(![delegate applicationShouldTerminateAfterLastWindowClosed:NSApp],
              @"quit: closing the last window does not quit while Vault keeps to the menu bar");

        [yellow performClick:nil];
        check(!window.visible, @"off: (the window is hidden again)");
        check(set_menu_bar_setting(menu_bar, NO), @"off: turning the setting off takes the chest away");
        check(window.visible, @"off: and brings the hidden window back");
        check(yellow.target == window && yellow.action == @selector(miniaturize:),
              @"off: Minimize is the window's own again");
        check(wait_policy(NSApplicationActivationPolicyRegular), @"off: Vault stays in the Dock");
        check([delegate applicationShouldTerminateAfterLastWindowClosed:NSApp],
              @"off: closing the last window quits when that is asked for");
        [defaults removeObjectForKey:kMPSettingsKeyQuitOnLastWindowClose];

        check(set_menu_bar_setting(menu_bar, YES), @"on: turning it on again puts the chest back");
        check(yellow.target == menu_bar, @"on: and takes Minimize over again");
        [window close];
        check(wait_policy(NSApplicationActivationPolicyAccessory), @"close: closing the last window leaves the Dock");

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }
        [NSDocumentController.sharedDocumentController addDocument:document];
        [document makeWindowControllers];
        [document showWindows];
        NSWindow *database = document.windowControllers.firstObject.window;
        check(![defaults boolForKey:kMPSettingsKeyKeepUnlockedOnClose], @"keep unlocked: off by default");
        check([database.delegate windowShouldClose:database], @"keep unlocked: off, the window closes");
        MPSecurityPreferencesController *security = [[MPSecurityPreferencesController alloc] init];
        (void)security.view;
        check(security.keep_unlocked_check_button.enabled, @"keep unlocked: its checkbox is on offer");
        [security.keep_unlocked_check_button performClick:nil];
        check([defaults boolForKey:kMPSettingsKeyKeepUnlockedOnClose], @"keep unlocked: ticking it saves the setting");
        [[database standardWindowButton:NSWindowCloseButton] performClick:nil];
        /* AppKit asks the document first, and closes the window later. */
        check(check_wait(^bool {
            return !database.visible;
        }, 3.0) && !document.encrypted && document.tree != nil &&
              [NSDocumentController.sharedDocumentController.documents containsObject:document],
              @"keep unlocked: on, closing hides the window and the database stays unlocked");
        [menu_bar show_vault:nil];
        check(database.visible && !document.encrypted, @"keep unlocked: the chest brings it back unlocked");
        [document lockDatabase:nil];
        check(check_wait(^bool {
            return document.encrypted;
        }, 30.0), @"keep unlocked: (the database locks)");
        check([database.delegate windowShouldClose:database], @"keep unlocked: a locked database's window closes");
        [defaults removeObjectForKey:kMPSettingsKeyKeepUnlockedOnClose];
        return check_result();
    }
}
