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

#define GENERAL_STRING(key, english) VAULT_UI_STRING(@"GeneralPreferences", key, english)

@implementation MPGeneralPreferencesController

/*
 * loadView — builds the General tab (what MacPass's GeneralPreferences
 * interface file held): a File Handling box with the reopen and autosave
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

  /* File Handling */
  NSBox *file_box = preferences_box(GENERAL_STRING(@"888.title", @"File Handling"));
  [file_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *file_content = file_box.contentView;

  self.reopenLastDatabase = preferences_checkbox(GENERAL_STRING(@"531.title", @"Reopen last Database after Launch"));
  [self.reopenLastDatabase setContentHuggingPriority:252 forOrientation:NSLayoutConstraintOrientationVertical];

  self.enableAutosaveCheckButton = preferences_checkbox(GENERAL_STRING(@"wG7-bi-2fi.title", @"Enable Autosave"));
  [self.enableAutosaveCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *reopen_note = preferences_note(GENERAL_STRING(@"ya5-ps-c4W.title", @"Close and open all documents for changes to take effect"), 324);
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

  NSTextField *favicon_note = preferences_note(GENERAL_STRING(@"DaG-1a-SET.title", @"By default web site icon is downloaded directly from entry's host URL. For some websites it doesn't work and you might prefer using 3rdparty APIs. In this case only host from the URL will be used to get the icon from selected service."), 325);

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

  [view addSubview:file_box];
  [view addSubview:network_box];
  [NSLayoutConstraint activateConstraints:@[
    [view.widthAnchor constraintGreaterThanOrEqualToConstant:400],
    [file_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:file_box.trailingAnchor constant:20],
    [file_box.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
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

- (NSImage *)image {
  return [NSImage imageNamed:NSImageNamePreferencesGeneral];
}

- (NSString *)label {
  return NSLocalizedString(@"GENERAL_PREFERENCES", @"General Settings Label");
}

- (void)viewDidLoad {
  NSUserDefaultsController *defaultsController = [NSUserDefaultsController sharedUserDefaultsController];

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
