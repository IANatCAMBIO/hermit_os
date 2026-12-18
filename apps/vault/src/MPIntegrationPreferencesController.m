//
//  MPServerSettingsController.m
//  MacPass
//
//  Created by Michael Starke on 17.06.13.
//  Copyright (c) 2013 HicknHack Software GmbH. All rights reserved.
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

#import "MPIntegrationPreferencesController.h"
#import "MPSettingsHelper.h"
#import "MPIconHelper.h"
#import "MPAutotypeDoctor.h"

#import "DDHotKeyCenter.h"
#import "DDHotKey+MacPassAdditions.h"
#import "DDHotKeyTextField.h"

#import "MPPreferencesWindowController.h"
#import "vault_ui.h"

#define INTEGRATION_STRING(key, english) VAULT_UI_STRING(@"IntegrationPreferences", key, english)

@interface MPIntegrationPreferencesController ()

@property (nonatomic, strong) DDHotKey *hotKey;

@end

@implementation MPIntegrationPreferencesController

- (NSString *)identifier {
  return @"Integration";
}

- (NSImage *)image {
  return [NSImage imageNamed:NSImageNameComputer];
}

- (NSString *)label {
  return NSLocalizedString(@"INTEGRATION_SETTINGS", "Label for the integration settings tab");
}

/*
 * loadView — builds the Integration tab (what MacPass's
 * IntegrationPreferences interface file held): an Autotype box (the
 * permission warning and Autotype Doctor button, global Autotype and its
 * shortcut, and the matching options) and a Preview box for Quicklook.
 * viewDidLoad binds the controls.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 417, 666)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  /* Autotype */
  NSBox *autotype_box = preferences_box(INTEGRATION_STRING(@"P9N-HM-wER.title", @"Autotype"));
  [autotype_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];

  self.autotypeWarningTextField = vault_ui_note(INTEGRATION_STRING(@"H37-ku-aTc.title", @"Autotype might not work properly. Some issues were found that prevent Autotype or Global Autotype to work. Please run the Autotype Doctor to fix those issues."), 345);

  self.openPreferencesButton = [NSButton buttonWithTitle:INTEGRATION_STRING(@"NP0-R3-m6n.title", @"Run Autotype Doctor…")
                                                  target:self
                                                  action:@selector(runAutotypeDoctor:)];
  self.openPreferencesButton.translatesAutoresizingMaskIntoConstraints = NO;
  [self.openPreferencesButton setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [self.openPreferencesButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  self.enableGlobalAutotypeCheckBox = preferences_checkbox(INTEGRATION_STRING(@"1qb-Rd-jYu.title", @"Enable global Autotype"));

  NSTextField *shortcut_label = [NSTextField labelWithString:INTEGRATION_STRING(@"6oN-CH-T0O.title", @"Shortcut")];
  shortcut_label.translatesAutoresizingMaskIntoConstraints = NO;
  [shortcut_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [shortcut_label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  self.hotKeyTextField = [[DDHotKeyTextField alloc] initWithFrame:NSMakeRect(0, 0, 89, 21)];
  self.hotKeyTextField.translatesAutoresizingMaskIntoConstraints = NO;
  self.hotKeyTextField.editable = YES;
  self.hotKeyTextField.selectable = YES;
  self.hotKeyTextField.bezeled = YES;
  self.hotKeyTextField.bezelStyle = NSTextFieldSquareBezel;
  self.hotKeyTextField.drawsBackground = YES;
  self.hotKeyTextField.lineBreakMode = NSLineBreakByClipping;
  self.hotKeyTextField.cell.scrollable = YES;
  self.hotKeyTextField.cell.sendsActionOnEndEditing = YES;
  self.hotKeyTextField.focusRingType = NSFocusRingTypeNone;
  [self.hotKeyTextField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [self.hotKeyTextField.widthAnchor constraintEqualToConstant:89].active = YES;

  self.hotkeyWarningTextField = [NSTextField labelWithString:INTEGRATION_STRING(@"Lxp-wI-yQy.title", @"Shortcut is missing Key")];
  self.hotkeyWarningTextField.translatesAutoresizingMaskIntoConstraints = NO;
  self.hotkeyWarningTextField.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  self.hotkeyWarningTextField.textColor = NSColor.disabledControlTextColor;
  [self.hotkeyWarningTextField setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [self.hotkeyWarningTextField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSStackView *shortcut_row = [NSStackView stackViewWithViews:@[ shortcut_label, self.hotKeyTextField, self.hotkeyWarningTextField ]];
  shortcut_row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  shortcut_row.alignment = NSLayoutAttributeCenterY;
  shortcut_row.translatesAutoresizingMaskIntoConstraints = NO;
  /* Hug the row's views just below their own hugging, so they keep their
   * natural sizes and the row's size is not ambiguous in the tab's column
   * (see labeled_row in MPSecurityPreferencesController.m). */
  [shortcut_row setHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationVertical];
  [shortcut_row setHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  self.alwaysShowConfirmationBeforeAutotypeCheckBox = preferences_checkbox(INTEGRATION_STRING(@"rrU-70-Ara.title", @"Always show confirmation before executing Autotype"));
  [self.alwaysShowConfirmationBeforeAutotypeCheckBox setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *confirmation_note = vault_ui_note(INTEGRATION_STRING(@"VjU-Hz-cu4.title", @"If enabled, a dialog will show up before Autotype is executed even if only a single match was found to prevent accidental input and wrong matches"), 345);
  confirmation_note.selectable = YES;
  [confirmation_note setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];

  self.matchTitleCheckBox = preferences_checkbox(INTEGRATION_STRING(@"tmL-dT-D0G.title", @"Include Entry Title for matches"));
  self.matchURLCheckBox = preferences_checkbox(INTEGRATION_STRING(@"TzR-00-Vp3.title", @"Include Entry URL for matches"));
  self.matchHostCheckBox = preferences_checkbox(INTEGRATION_STRING(@"B1D-j9-L8x.title", @"Include Entry URL Host for matches"));
  self.matchTagsCheckBox = preferences_checkbox(INTEGRATION_STRING(@"rbu-G7-MT8.title", @"Include Entry Tags for matches"));
  self.sendCommandForControlCheckBox = preferences_checkbox(INTEGRATION_STRING(@"QfO-yG-l3F.title", @"Interpret ⌃ as ⌘"));
  [self.sendCommandForControlCheckBox setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  for(NSButton *check_box in @[ self.enableGlobalAutotypeCheckBox, self.matchTitleCheckBox, self.matchURLCheckBox,
                                self.matchHostCheckBox, self.matchTagsCheckBox, self.sendCommandForControlCheckBox ]) {
    [check_box setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }

  NSTextField *control_note = vault_ui_note(INTEGRATION_STRING(@"QRy-CY-ENC.title", @"If enabled, every {CONTROL} command will be sent as ⌘. Only disable this if you are sure you need to."), 345);

  self.autotypeStackView = [NSStackView stackViewWithViews:@[ self.autotypeWarningTextField,
                                                              self.openPreferencesButton,
                                                              self.enableGlobalAutotypeCheckBox,
                                                              shortcut_row,
                                                              self.alwaysShowConfirmationBeforeAutotypeCheckBox,
                                                              confirmation_note,
                                                              self.matchTitleCheckBox,
                                                              self.matchURLCheckBox,
                                                              self.matchHostCheckBox,
                                                              self.matchTagsCheckBox,
                                                              self.sendCommandForControlCheckBox,
                                                              control_note ]];
  self.autotypeStackView.orientation = NSUserInterfaceLayoutOrientationVertical;
  self.autotypeStackView.alignment = NSLayoutAttributeLeading;
  self.autotypeStackView.translatesAutoresizingMaskIntoConstraints = NO;
  [self.autotypeStackView setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [autotype_box.contentView addSubview:self.autotypeStackView];
  [NSLayoutConstraint activateConstraints:@[
    [self.autotypeStackView.topAnchor constraintEqualToAnchor:autotype_box.topAnchor constant:25],
    [self.autotypeStackView.leadingAnchor constraintEqualToAnchor:autotype_box.leadingAnchor constant:16],
    [autotype_box.trailingAnchor constraintEqualToAnchor:self.autotypeStackView.trailingAnchor constant:16],
    [autotype_box.bottomAnchor constraintEqualToAnchor:self.autotypeStackView.bottomAnchor constant:16],
  ]];

  /* Preview */
  NSBox *preview_box = preferences_box(INTEGRATION_STRING(@"VVs-b5-cX9.title", @"Preview"));
  [preview_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  self.enableQuicklookCheckBox = preferences_checkbox(INTEGRATION_STRING(@"ERs-ct-Eyx.title", @"Enable Quicklook Preview"));
  NSTextField *quicklook_note = vault_ui_note(INTEGRATION_STRING(@"WmI-IB-Aso.title", @"If enabled attached files will be copied to a temporary location for preview and deleted after the preview is closed."), 345);
  [preview_box.contentView addSubview:self.enableQuicklookCheckBox];
  [preview_box.contentView addSubview:quicklook_note];
  [NSLayoutConstraint activateConstraints:@[
    [self.enableQuicklookCheckBox.topAnchor constraintEqualToAnchor:preview_box.topAnchor constant:25],
    [self.enableQuicklookCheckBox.leadingAnchor constraintEqualToAnchor:preview_box.leadingAnchor constant:16],
    [preview_box.contentView.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.enableQuicklookCheckBox.trailingAnchor constant:20],
    [quicklook_note.topAnchor constraintEqualToAnchor:self.enableQuicklookCheckBox.bottomAnchor constant:8],
    [quicklook_note.leadingAnchor constraintEqualToAnchor:preview_box.leadingAnchor constant:16],
    [preview_box.trailingAnchor constraintGreaterThanOrEqualToAnchor:quicklook_note.trailingAnchor constant:16],
    [preview_box.bottomAnchor constraintEqualToAnchor:quicklook_note.bottomAnchor constant:16],
  ]];

  [view addSubview:autotype_box];
  [view addSubview:preview_box];
  [NSLayoutConstraint activateConstraints:@[
    [autotype_box.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [autotype_box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:autotype_box.trailingAnchor constant:20],
    [preview_box.topAnchor constraintEqualToAnchor:autotype_box.bottomAnchor constant:8],
    [preview_box.leadingAnchor constraintEqualToAnchor:autotype_box.leadingAnchor],
    [preview_box.trailingAnchor constraintEqualToAnchor:autotype_box.trailingAnchor],
    [view.bottomAnchor constraintEqualToAnchor:preview_box.bottomAnchor constant:20],
  ]];
  self.view = view;
}

/*
 * viewDidLoad — binds the controls to the user defaults, makes this
 * controller the shortcut field's delegate, and shows or hides the
 * shortcut and Autotype permission warnings.
 *
 * Inputs: none
 * Output: none
 */
- (void)viewDidLoad {
  NSUserDefaultsController *defaultsController = NSUserDefaultsController.sharedUserDefaultsController;
  NSString *enableGlobalAutotypeKeyPath = [MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyEnableGlobalAutotype];
  NSString *quicklookKeyPath = [MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyEnableQuicklookPreview];
  [self.enableGlobalAutotypeCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:enableGlobalAutotypeKeyPath options:nil];
  [self.enableQuicklookCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:quicklookKeyPath options:nil];
  [self.hotKeyTextField bind:NSEnabledBinding toObject:defaultsController withKeyPath:enableGlobalAutotypeKeyPath options:nil];
  self.hotKeyTextField.delegate = self;
  
  [self.matchTitleCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAutotypeMatchTitle ] options:nil];
  [self.matchURLCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAutotypeMatchURL] options:nil];
  [self.matchHostCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAutotypeMatchHost] options:nil];
  [self.matchTagsCheckBox bind:NSValueBinding toObject:defaultsController withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAutotypeMatchTags] options:nil];
  
  [self.sendCommandForControlCheckBox bind:NSValueBinding
                                  toObject:defaultsController
                               withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeySendCommandForControlKey]
                                   options:nil];
  
  [self.alwaysShowConfirmationBeforeAutotypeCheckBox bind:NSValueBinding
                                                 toObject:defaultsController
                                              withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyGloablAutotypeAlwaysShowCandidateSelection]
                                                  options:nil];
  
  [self _showKeyCodeMissingKeyWarning:NO];
  [self _updateAccessabilityWarning];
}

- (void)willShowTab {
  if(!_hotKey) {
    _hotKey = [DDHotKey hotKeyWithKeyData:[NSUserDefaults.standardUserDefaults dataForKey:kMPSettingsKeyGlobalAutotypeKeyDataKey]];
  }
  /* Only call the setter if the hotkeys are different, otherwise the dealloc call will unregister them*/
  if(![self.hotKeyTextField.hotKey isEqual:self.hotKey]) {
    self.hotKeyTextField.hotKey = self.hotKey;
  }
}

#pragma mark -
#pragma mark Properties
- (void)setHotKey:(DDHotKey *)hotKey {
  if([self.hotKey isEqual:hotKey]) {
    return; // Nothing of interest has changed;
  }
  _hotKey = hotKey;
  [NSUserDefaults.standardUserDefaults setObject:self.hotKey.keyData forKey:kMPSettingsKeyGlobalAutotypeKeyDataKey];
}

#pragma mark -
#pragma mark NSTextFieldDelegate

- (void)controlTextDidChange:(NSNotification *)obj {
  BOOL validHotKey = self.hotKeyTextField.hotKey.valid;
  [self _showKeyCodeMissingKeyWarning:!validHotKey];
  if(validHotKey) {
    self.hotKey = self.hotKeyTextField.hotKey;
  }
}

- (void)_showKeyCodeMissingKeyWarning:(BOOL)show {
  self.hotkeyWarningTextField.hidden = !show;
}

- (void)_updateAccessabilityWarning {
  
  BOOL hasAutotypeSupport = MPAutotypeDoctor.defaultDoctor.hasNecessaryAutotypePermissions;
  
  if(hasAutotypeSupport) {
    [self.autotypeStackView setVisibilityPriority:NSStackViewVisibilityPriorityNotVisible forView:self.autotypeWarningTextField];
    [self.autotypeStackView setVisibilityPriority:NSStackViewVisibilityPriorityNotVisible forView:self.openPreferencesButton];
  }
  else {
    [self.autotypeStackView setVisibilityPriority:NSStackViewVisibilityPriorityMustHold forView:self.autotypeWarningTextField];
    [self.autotypeStackView setVisibilityPriority:NSStackViewVisibilityPriorityMustHold forView:self.openPreferencesButton];
  }
}

- (void)runAutotypeDoctor:(id)sender {
  [MPAutotypeDoctor.defaultDoctor runChecksAndPresentResults];
}

@end
