//
//  MPGeneralSettingsController.m
//  MacPass
//
//  Created by Michael Starke on 23.07.12.
//  Copyright (c) 2012 HicknHack Software GmbH. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import "MPGeneralPreferencesController.h"
#import "MPSettingsHelper.h"
#import "MPIconHelper.h"
#import "MPPreferencesWindowController.h"
#import "vault_ui.h"
#import "keepass_file_types.h"

#define GENERAL_STRING(key, english) VAULT_UI_STRING(@"GeneralPreferences", key, english)

@implementation MPGeneralPreferencesController

/*
 * loadView — builds the General tab (what MacPass's GeneralPreferences
 * interface file held, with Vault's Menu Bar box first): a Menu Bar box
 * with "Keep Vault in the menu bar" and what it does, a KeePass Files box
 * saying which app opens them with a button to make it Vault, a File
 * Handling box
 * with the reopen and autosave
 * checkboxes and the file change strategy menu, and a Network box with the
 * favicon download menu and its explanation. viewDidLoad fills the menus
 * and binds the controls.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 406, 300)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  /* Menu Bar */
  NSBox *menu_bar_box = preferences_box(GENERAL_STRING(@"menu_bar.title", @"Menu Bar"));
  [menu_bar_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *menu_bar_content = menu_bar_box.contentView;
  self.menu_bar_check_button = preferences_checkbox(GENERAL_STRING(@"menu_bar.keep", @"Keep Vault in the menu bar"));
  NSTextField *menu_bar_note = vault_ui_note(GENERAL_STRING(@"menu_bar.note", @"Minimize hides a window into the menu bar instead of the Dock, and Vault leaves the Dock while none of its windows is open. Click the chest to bring Vault back; Control-click it for its menu."), 324);
  [menu_bar_content addSubview:self.menu_bar_check_button];
  [menu_bar_content addSubview:menu_bar_note];
  [NSLayoutConstraint activateConstraints:@[
    [self.menu_bar_check_button.leadingAnchor constraintEqualToAnchor:menu_bar_content.leadingAnchor constant:16],
    [self.menu_bar_check_button.topAnchor constraintEqualToAnchor:menu_bar_content.topAnchor constant:16],
    [menu_bar_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.menu_bar_check_button.trailingAnchor constant:20],
    [menu_bar_note.topAnchor constraintEqualToAnchor:self.menu_bar_check_button.bottomAnchor constant:8],
    [menu_bar_note.leadingAnchor constraintEqualToAnchor:menu_bar_content.leadingAnchor constant:20],
    [menu_bar_content.trailingAnchor constraintEqualToAnchor:menu_bar_note.trailingAnchor constant:20],
    [menu_bar_content.bottomAnchor constraintEqualToAnchor:menu_bar_note.bottomAnchor constant:16],
  ]];

  /* KeePass Files */
  NSBox *types_box = preferences_box(GENERAL_STRING(@"default_app.title", @"KeePass Files"));
  [types_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *types_content = types_box.contentView;
  self.default_app_note = vault_ui_note(@"", 324);
  self.default_app_button = [NSButton buttonWithTitle:GENERAL_STRING(@"default_app.button", @"Make Vault the Default App")
                                               target:self
                                               action:@selector(make_default_app:)];
  self.default_app_button.translatesAutoresizingMaskIntoConstraints = NO;
  [types_content addSubview:self.default_app_note];
  [types_content addSubview:self.default_app_button];
  [NSLayoutConstraint activateConstraints:@[
    [self.default_app_note.topAnchor constraintEqualToAnchor:types_content.topAnchor constant:16],
    [self.default_app_note.leadingAnchor constraintEqualToAnchor:types_content.leadingAnchor constant:20],
    [types_content.trailingAnchor constraintEqualToAnchor:self.default_app_note.trailingAnchor constant:20],
    [self.default_app_button.topAnchor constraintEqualToAnchor:self.default_app_note.bottomAnchor constant:8],
    [self.default_app_button.leadingAnchor constraintEqualToAnchor:types_content.leadingAnchor constant:14],
    [types_content.bottomAnchor constraintEqualToAnchor:self.default_app_button.bottomAnchor constant:16],
  ]];

  /* File Handling */
  NSBox *file_box = preferences_box(GENERAL_STRING(@"888.title", @"File Handling"));
  [file_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *file_content = file_box.contentView;

  self.reopenLastDatabase = preferences_checkbox(GENERAL_STRING(@"531.title", @"Reopen last Database after Launch"));
  [self.reopenLastDatabase setContentHuggingPriority:252 forOrientation:NSLayoutConstraintOrientationVertical];

  self.enableAutosaveCheckButton = preferences_checkbox(GENERAL_STRING(@"wG7-bi-2fi.title", @"Enable Autosave"));
  [self.enableAutosaveCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *reopen_note = vault_ui_note(GENERAL_STRING(@"ya5-ps-c4W.title", @"Close and open all documents for changes to take effect"), 324);
  [reopen_note setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *strategy_label = [NSTextField labelWithString:GENERAL_STRING(@"QrK-hM-Xt1.title", @"If file changes:")];
  strategy_label.translatesAutoresizingMaskIntoConstraints = NO;
  [strategy_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [strategy_label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  self.fileChangeStrategyPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  self.fileChangeStrategyPopup.translatesAutoresizingMaskIntoConstraints = NO;
  [self.fileChangeStrategyPopup setContentCompressionResistancePriority:749 forOrientation:NSLayoutConstraintOrientationHorizontal];

  for(NSView *subview in @[ self.reopenLastDatabase, self.enableAutosaveCheckButton, reopen_note, strategy_label, self.fileChangeStrategyPopup ]) {
    [file_content addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [self.reopenLastDatabase.leadingAnchor constraintEqualToAnchor:file_content.leadingAnchor constant:16],
    [self.reopenLastDatabase.topAnchor constraintEqualToAnchor:file_content.topAnchor constant:16],
    [file_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.reopenLastDatabase.trailingAnchor constant:20],
    [self.enableAutosaveCheckButton.topAnchor constraintEqualToAnchor:self.reopenLastDatabase.bottomAnchor constant:6],
    [self.enableAutosaveCheckButton.leadingAnchor constraintEqualToAnchor:file_content.leadingAnchor constant:16],
    [file_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.enableAutosaveCheckButton.trailingAnchor constant:20],
    [reopen_note.topAnchor constraintEqualToAnchor:self.enableAutosaveCheckButton.bottomAnchor constant:8],
    [reopen_note.leadingAnchor constraintEqualToAnchor:file_content.leadingAnchor constant:20],
    [file_content.trailingAnchor constraintEqualToAnchor:reopen_note.trailingAnchor constant:20],
    [strategy_label.topAnchor constraintEqualToAnchor:reopen_note.bottomAnchor constant:8],
    [strategy_label.leadingAnchor constraintEqualToAnchor:self.reopenLastDatabase.leadingAnchor],
    [file_content.bottomAnchor constraintEqualToAnchor:strategy_label.bottomAnchor constant:20],
    [self.fileChangeStrategyPopup.leadingAnchor constraintEqualToAnchor:strategy_label.trailingAnchor constant:8],
    [self.fileChangeStrategyPopup.firstBaselineAnchor constraintEqualToAnchor:strategy_label.firstBaselineAnchor],
    [file_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.fileChangeStrategyPopup.trailingAnchor constant:20],
  ]];

  /* Network */
  NSBox *network_box = preferences_box(GENERAL_STRING(@"wD1-ag-7V5.title", @"Network"));
  [network_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *network_content = network_box.contentView;

  NSTextField *favicon_label = [NSTextField labelWithString:GENERAL_STRING(@"YGj-dH-duz.title", @"Favicon download")];
  favicon_label.translatesAutoresizingMaskIntoConstraints = NO;
  [favicon_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [favicon_label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *favicon_note = vault_ui_note(GENERAL_STRING(@"DaG-1a-SET.title", @"By default web site icon is downloaded directly from entry's host URL. For some websites it doesn't work and you might prefer using 3rdparty APIs. In this case only host from the URL will be used to get the icon from selected service."), 325);

  self.faviconDownloadMethodPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  self.faviconDownloadMethodPopup.translatesAutoresizingMaskIntoConstraints = NO;
  [self.faviconDownloadMethodPopup setContentCompressionResistancePriority:749 forOrientation:NSLayoutConstraintOrientationHorizontal];

  for(NSView *subview in @[ favicon_label, favicon_note, self.faviconDownloadMethodPopup ]) {
    [network_content addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [favicon_label.heightAnchor constraintEqualToConstant:16],
    [favicon_label.leadingAnchor constraintEqualToAnchor:network_content.leadingAnchor constant:16],
    [favicon_label.topAnchor constraintEqualToAnchor:network_box.topAnchor constant:26],
    [self.faviconDownloadMethodPopup.centerYAnchor constraintEqualToAnchor:favicon_label.centerYAnchor],
    [self.faviconDownloadMethodPopup.leadingAnchor constraintEqualToAnchor:favicon_label.trailingAnchor constant:8],
    [network_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.faviconDownloadMethodPopup.trailingAnchor constant:16],
    [favicon_note.leadingAnchor constraintEqualToAnchor:network_content.leadingAnchor constant:20],
    [favicon_note.topAnchor constraintEqualToAnchor:favicon_label.bottomAnchor constant:12],
    [network_box.trailingAnchor constraintEqualToAnchor:favicon_note.trailingAnchor constant:20],
    [network_box.bottomAnchor constraintEqualToAnchor:favicon_note.bottomAnchor constant:12],
  ]];

  [view addSubview:menu_bar_box];
  [view addSubview:types_box];
  [view addSubview:file_box];
  [view addSubview:network_box];
  [NSLayoutConstraint activateConstraints:@[
    [view.widthAnchor constraintGreaterThanOrEqualToConstant:400],
    [file_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:file_box.trailingAnchor constant:20],
    [menu_bar_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:menu_bar_box.trailingAnchor constant:20],
    [menu_bar_box.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [types_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:types_box.trailingAnchor constant:20],
    [types_box.topAnchor constraintEqualToAnchor:menu_bar_box.bottomAnchor constant:8],
    [file_box.topAnchor constraintEqualToAnchor:types_box.bottomAnchor constant:8],
    [network_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:network_box.trailingAnchor constant:20],
    [network_box.topAnchor constraintEqualToAnchor:file_box.bottomAnchor constant:8],
    [network_box.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-20],
  ]];
  self.view = view;
}

- (NSString *)identifier {
  return @"GeneralPreferences";
}

/*
 * willShowTab — the tab is coming up: say which app opens KeePass files
 * now, as it may have changed in Finder meanwhile.
 *
 * Inputs: none
 * Output: none
 */
- (void)willShowTab {
  [self show_default_app:nil];
}

/*
 * show_default_app: — fill in the KeePass Files box: whether Vault opens
 * every KeePass file type, or which apps open some of them (the button is
 * on only then), or what went wrong when making Vault the default.
 *
 * Inputs:
 *   error — the error from making Vault the default, or nil
 *
 * Output: none
 */
- (void)show_default_app:(NSError *)error {
  NSArray<NSString *> *others = keepass_file_types_other_apps();
  NSString *text;
  if(error != nil) {
    text = [NSString stringWithFormat:GENERAL_STRING(@"default_app.failed", @"macOS did not make Vault the default: %@"), error.localizedDescription];
  }
  else if(others.count == 0) {
    text = GENERAL_STRING(@"default_app.vault", @"Vault opens KeePass databases (.kdbx and .kdb) and key files (.keyx). Databases show its chest, key files its key.");
  }
  else {
    text = [NSString stringWithFormat:GENERAL_STRING(@"default_app.other", @"Some KeePass files (.kdbx, .kdb and .keyx) open in %@ instead of Vault. Make Vault the app for all of them: databases show its chest, key files its key."),
            [NSListFormatter localizedStringByJoiningStrings:others]];
  }
  self.default_app_note.stringValue = text;
  self.default_app_button.enabled = others.count > 0;
}

/*
 * make_default_app: — the Make Vault the Default App button: Vault becomes
 * the app for every KeePass file type, then the box says how that went.
 *
 * Inputs:
 *   sender — the button
 *
 * Output: none
 */
- (void)make_default_app:(id)sender {
  self.default_app_button.enabled = NO;
  keepass_file_types_make_default(^(NSError *error) {
    [self show_default_app:error];
  });
}

- (NSString *)label {
  return NSLocalizedString(@"GENERAL_PREFERENCES", @"General Settings Label");
}

- (void)viewDidLoad {
  NSUserDefaultsController *defaultsController = [NSUserDefaultsController sharedUserDefaultsController];

  [self show_default_app:nil];
  [self.menu_bar_check_button bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyShowInMenuBar] options:nil];
  [self.reopenLastDatabase bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyReopenLastDatabaseOnLaunch] options:nil];
  [self.enableAutosaveCheckButton bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyEnableAutosave] options:nil];

  /* Favicon download method menu */
  NSDictionary *faviconDownloadMethodDict = @{ @(MPFaviconDownloadMethodDirect) : NSLocalizedString(@"FAVICON_DOWNLOAD_METHOD_DIRECT", @"Favicon download method: directly download from the host"),
                                               @(MPFaviconDownloadMethodDuckDuckGo) : NSLocalizedString(@"FAVICON_DOWNLOAD_METHOD_DUCKDUCKGO", @"Favicon download method: use DuckDuckGo's favicon fetching service"),
                                               @(MPFaviconDownloadMethodGoogle) : NSLocalizedString(@"FAVICON_DOWNLOAD_METHOD_GOOGLE", @"Favicon download method: use Google's favicon fetching service"),
                                               };
  [self.faviconDownloadMethodPopup.menu removeAllItems];
  for(NSNumber *key in faviconDownloadMethodDict) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:faviconDownloadMethodDict[key] action:NULL keyEquivalent:@""];
    item.tag = key.integerValue;
    [self.faviconDownloadMethodPopup.menu addItem:item];
  }
  [self.faviconDownloadMethodPopup bind:NSSelectedTagBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyFaviconDownloadMethod] options:nil];

  /* File Change Strategy Menu */
  NSDictionary *fileChangeStragegyDict = @{ @(MPFileChangeStrategyAsk) : NSLocalizedString(@"FILE_CHANGE_STRATEGY_ASK", @"External file change strategy option: ask what to do"),
                                            @(MPFileChangeStrategyUseOther) : NSLocalizedString(@"FILE_CHANGE_STRATEGY_USE_OTHER", @"External file change strategy option: Use the changed file and discard local changes"),
                                            @(MPFileChangeStrategyKeepMine) : NSLocalizedString(@"FILE_CHANGE_STRATEGY_KEEP_MINE", @"External file change strategy option: Keep local file an ignore external changes"),
                                            @(MPFileChangeStrategyMerge) : NSLocalizedString(@"FILE_CHANGE_STRATEGY_MERGE", @"External file change strategy option: Merge external changes into local file."),
                                            };
  [self.fileChangeStrategyPopup.menu removeAllItems];
  for(NSNumber *key in fileChangeStragegyDict) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:fileChangeStragegyDict[key] action:NULL keyEquivalent:@""];
    item.tag = key.integerValue;
    [self.fileChangeStrategyPopup.menu addItem:item];
  }
  [self.fileChangeStrategyPopup bind:NSSelectedTagBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyFileChangeStrategy] options:nil];
}
@end
