//
//  MPSecurityPreferencesController.m
//  MacPass
//
//  Created by Michael Starke on 11.04.25.
//  Copyright © 2025 HicknHack Software GmbH. All rights reserved.
//

#import "MPSecurityPreferencesController.h"
#import "MPSettingsHelper.h"
#import "MPPreferencesWindowController.h"
#import "vault_ui.h"

#define SECURITY_STRING(key, english) VAULT_UI_STRING(@"MPSecurityPreferencesController", key, english)

@interface MPSecurityPreferencesController ()

@end

@implementation MPSecurityPreferencesController

- (NSString *)identifier {
  return @"SecurityPreferences";
}

- (NSImage *)image {
  return [NSImage imageNamed:NSImageNameCaution];
}

- (NSString *)label {
  return NSLocalizedString(@"SECURITY_PREFERENCES", @"Security Settings Label");
}

/*
 * tagged_popup — a pop-up menu of choices, each standing for a number of
 * seconds through its tag, ready to bind its selected tag.
 *
 * Inputs:
 *   titles — the choices' titles, in menu order
 *   tags   — each choice's tag, in the same order
 *
 * Output: the pop-up button, set up for Auto Layout.
 */
static NSPopUpButton *
tagged_popup(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags)
{
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  popup.translatesAutoresizingMaskIntoConstraints = NO;
  [popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  for(NSUInteger index = 0; index < titles.count; index++) {
    [popup addItemWithTitle:titles[index]];
    popup.lastItem.tag = tags[index].integerValue;
  }
  return popup;
}

/*
 * labeled_row — a label and a control side by side, on one baseline.
 *
 * Inputs:
 *   label   — the label's text
 *   control — the control it names
 *
 * Output: the horizontal stack holding both.
 */
static NSStackView *
labeled_row(NSString *label, NSView *control)
{
  NSTextField *label_field = [NSTextField labelWithString:label];
  label_field.translatesAutoresizingMaskIntoConstraints = NO;
  [label_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSStackView *row = [NSStackView stackViewWithViews:@[ label_field, control ]];
  row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  row.alignment = NSLayoutAttributeFirstBaseline;
  row.detachesHiddenViews = YES;
  row.translatesAutoresizingMaskIntoConstraints = NO;
  return row;
}

/*
 * loadView — builds the Security tab (what MacPass's
 * MPSecurityPreferencesController interface file held): one column of
 * clipboard, locking and key file settings, each explanation below its
 * setting, and the lock options indented. viewDidLoad binds the controls.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 440, 425)];

  self.clearPasteboardTimeoutPopup = tagged_popup(@[ SECURITY_STRING(@"3PG-ge-sez.title", @"Never"),
                                                     SECURITY_STRING(@"KPs-XT-xJQ.title", @"after 10 Seconds"),
                                                     SECURITY_STRING(@"nXQ-XQ-OjR.title", @"after 30 Seconds"),
                                                     SECURITY_STRING(@"GjO-Rq-CcJ.title", @"after 1 Minute"),
                                                     SECURITY_STRING(@"GOb-x5-v3v.title", @"after 5 Minutes") ],
                                                  @[ @0, @10, @30, @60, @300 ]);
  NSStackView *clear_row = labeled_row(SECURITY_STRING(@"NMx-H8-qw1.title", @"Clear Copied Items"), self.clearPasteboardTimeoutPopup);
  [clear_row.views.firstObject.heightAnchor constraintEqualToConstant:17].active = YES;

  self.clearPasteboardOnQuitCheckButton = preferences_checkbox(SECURITY_STRING(@"t4Z-bK-KMl.title", @"Clear Clipboard on Quit"));
  [self.clearPasteboardOnQuitCheckButton setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];
  self.preventUniversalClipboardSupportCheckButton = preferences_checkbox(SECURITY_STRING(@"KvW-RN-z6j.title", @"Prevent Universal Clipboard support"));
  [self.preventUniversalClipboardSupportCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *clipboard_note = preferences_note(SECURITY_STRING(@"vCZ-9c-5s7.title", @"Disabling this compromises security. If enabled, anything copied to the Clipboard in Vault will be available on your connected iOS devices. You should clear the clipboard on those devices manually."), 400);

  self.idleTimeOutPopup = tagged_popup(@[ SECURITY_STRING(@"Eho-b6-2r3.title", @"Never"),
                                          SECURITY_STRING(@"hcu-tg-UHB.title", @"for 1 Minute"),
                                          SECURITY_STRING(@"DUt-fV-xPf.title", @"for 5 Minutes"),
                                          SECURITY_STRING(@"pPY-4B-V6t.title", @"for 15 Minutes") ],
                                       @[ @0, @60, @300, @900 ]);
  NSStackView *idle_row = labeled_row(SECURITY_STRING(@"mJZ-10-3aY.title", @"Lock while idle"), self.idleTimeOutPopup);

  self.lockOnSleepCheckButton = preferences_checkbox(SECURITY_STRING(@"zjF-CD-1DV.title", @"Lock after sleep"));
  self.lockOnLogoutCheckButton = preferences_checkbox(SECURITY_STRING(@"fdI-0a-VRg.title", @"Lock after log out"));
  self.lockOnScreenSleepCheckButton = preferences_checkbox(SECURITY_STRING(@"8mt-iT-q7d.title", @"Lock after screen sleep"));
  [self.lockOnScreenSleepCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  self.rememberKeyFileCheckButton = preferences_checkbox(SECURITY_STRING(@"Q9B-M0-yCP.title", @"Remember Keyfile for Databases"));
  [self.rememberKeyFileCheckButton setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *key_file_note = preferences_note(SECURITY_STRING(@"5aM-bw-1qA.title", @"Enabling this compromises security. If enabled, your preferences will contain mappings from database to keyfile. Key locations for databases without a password will not be saved."), 400);

  NSButton *clear_key_files = [NSButton buttonWithTitle:SECURITY_STRING(@"uaC-TX-Vza.title", @"Clear all stored locations")
                                                 target:nil
                                                 action:@selector(clearRememberdKeyFiles:)];
  clear_key_files.translatesAutoresizingMaskIntoConstraints = NO;
  [clear_key_files setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  self.allowScreenshotsCheckButton = preferences_checkbox(SECURITY_STRING(@"8Ik-1T-6SR.title", @"Allow Window Screenshots"));
  [self.allowScreenshotsCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSStackView *column = [NSStackView stackViewWithViews:@[ clear_row,
                                                           self.clearPasteboardOnQuitCheckButton,
                                                           self.preventUniversalClipboardSupportCheckButton,
                                                           clipboard_note,
                                                           idle_row,
                                                           self.lockOnSleepCheckButton,
                                                           self.lockOnLogoutCheckButton,
                                                           self.lockOnScreenSleepCheckButton,
                                                           self.rememberKeyFileCheckButton,
                                                           key_file_note,
                                                           clear_key_files,
                                                           self.allowScreenshotsCheckButton ]];
  column.orientation = NSUserInterfaceLayoutOrientationVertical;
  column.alignment = NSLayoutAttributeLeading;
  column.detachesHiddenViews = YES;
  column.translatesAutoresizingMaskIntoConstraints = NO;
  [view addSubview:column];
  [NSLayoutConstraint activateConstraints:@[
    [column.widthAnchor constraintGreaterThanOrEqualToConstant:400],
    [column.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [column.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:column.trailingAnchor constant:20],
    [self.clearPasteboardOnQuitCheckButton.leadingAnchor constraintEqualToAnchor:column.leadingAnchor constant:20],
    [self.lockOnSleepCheckButton.leadingAnchor constraintEqualToAnchor:column.leadingAnchor constant:20],
    [self.lockOnLogoutCheckButton.leadingAnchor constraintEqualToAnchor:column.leadingAnchor constant:20],
    [self.lockOnScreenSleepCheckButton.leadingAnchor constraintEqualToAnchor:column.leadingAnchor constant:20],
  ]];
  self.view = view;
}

- (void)viewDidLoad {
  [self.clearPasteboardOnQuitCheckButton bind:NSValueBinding
                                     toObject:NSUserDefaultsController.sharedUserDefaultsController
                                  withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyClearPasteboardOnQuit]
                                      options:nil];
  [self.clearPasteboardTimeoutPopup bind:NSSelectedTagBinding
                                toObject:NSUserDefaultsController.sharedUserDefaultsController
                             withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyPasteboardClearTimeout]
                                 options:nil];
  [self.preventUniversalClipboardSupportCheckButton bind:NSValueBinding
                                                toObject:NSUserDefaultsController.sharedUserDefaultsController
                                             withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyPreventUniversalClipboard]
                                                 options:nil];
  [self.lockOnSleepCheckButton bind:NSValueBinding
                           toObject:NSUserDefaultsController.sharedUserDefaultsController
                        withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyLockOnSleep]
                            options:nil];
  [self.lockOnLogoutCheckButton bind:NSValueBinding
                            toObject:NSUserDefaultsController.sharedUserDefaultsController
                         withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingskeyLockOnLogout]
                             options:nil];
  [self.lockOnScreenSleepCheckButton bind:NSValueBinding
                                 toObject:NSUserDefaultsController.sharedUserDefaultsController
                              withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingskeyLockOnScreenSleep]
                                  options:nil];
  [self.idleTimeOutPopup bind:NSSelectedTagBinding
                     toObject:NSUserDefaultsController.sharedUserDefaultsController
                  withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyIdleLockTimeOut]
                      options:nil];
  [self.rememberKeyFileCheckButton bind:NSValueBinding
                               toObject:NSUserDefaultsController.sharedUserDefaultsController
                            withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyRememberKeyFilesForDatabases]
                                options:nil];
  [self.allowScreenshotsCheckButton bind:NSValueBinding
                                toObject:NSUserDefaultsController.sharedUserDefaultsController
                             withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAllowScreenshots]
                                 options:nil];
}
@end
