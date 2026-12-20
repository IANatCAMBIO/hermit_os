//
//  MPDocumentSettingsWindowController.m
//  MacPass
//
//  Created by Michael Starke on 26.06.13.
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

#import "MPDatabaseSettingsWindowController.h"
#import "MPDocument.h"
#import "MPDocumentWindowController.h"
#import "MPDatabaseVersion.h"
#import "MPIconHelper.h"
#import "MPSettingsHelper.h"
#import "MPNumericalInputFormatter.h"
#import "MPDayCountFormatter.h"

#import "KeePassKit/KeePassKit.h"

#import "HNHUi/HNHUi.h"

#import "KPKNode+IconImage.h"
#import "vault_ui.h"

#define SETTINGS_STRING(key, english) VAULT_UI_STRING(@"DatabaseSettingsWindow", key, english)

/*
 * The steppers' upper bound. MacPass used NSIntegerMax, which a double
 * cannot hold: it rounded up to 2^63, one past the largest NSInteger, so a
 * stepper at its top would overflow the NSInteger property it is bound to.
 * This is the largest double below 2^63 (2^63 - 1024), exact as both a
 * double and an NSInteger — the same "no practical limit".
 */
static const double max_stepper_value = 0x1p63 - 0x1p10;

/*
 * byte_count_formatter — shows a byte count in binary units (KB = 1024
 * bytes), always as a number.
 *
 * Inputs: none
 * Output: the formatter.
 */
static NSByteCountFormatter *
byte_count_formatter(void)
{
  NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
  formatter.countStyle = NSByteCountFormatterCountStyleBinary;
  formatter.allowsNonnumericFormatting = NO;
  return formatter;
}

/*
 * integer_formatter — accepts a whole number in a range, written without
 * grouping separators.
 *
 * Inputs:
 *   minimum — the smallest value accepted
 *   maximum — the largest value accepted
 *
 * Output: the formatter.
 */
static NSNumberFormatter *
integer_formatter(double minimum, double maximum)
{
  NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
  formatter.formatterBehavior = NSNumberFormatterBehavior10_4;
  formatter.usesGroupingSeparator = NO;
  formatter.groupingSize = 0;
  formatter.minimumIntegerDigits = 0;
  formatter.maximumIntegerDigits = 42;
  formatter.minimum = @(minimum);
  formatter.maximum = @(maximum);
  return formatter;
}

/*
 * formatted_field — a bezeled text field (vault_ui_field) showing a value
 * through a formatter: one the user types in, or one the user changes only
 * with the stepper or checkbox beside it.
 *
 * Inputs:
 *   formatter — the field's formatter; nil for none
 *   editable  — YES for a field the user types in, NO for one that is
 *               neither editable nor selectable
 *
 * Output: the field.
 */
static NSTextField *
formatted_field(NSFormatter *formatter, BOOL editable)
{
  NSTextField *field = vault_ui_field([NSTextField textFieldWithString:@""], editable);
  field.selectable = editable;
  /* A number first: the field formats its value as soon as it has a
   * formatter, and a number formatter given the empty string returns nil,
   * which NSTextField refuses with an exception. */
  if(formatter) {
    field.objectValue = @0;
  }
  field.formatter = formatter;
  return field;
}

/*
 * stepper — a continuous stepper (AppKit's hugging keeps it at its natural
 * size).
 *
 * Inputs: none
 * Output: the stepper; its range and increment are set when the sheet is
 *   filled in (-updateView).
 */
static NSStepper *
stepper(void)
{
  NSStepper *stepper = [[NSStepper alloc] init];
  stepper.continuous = YES;
  return stepper;
}

@interface MPDatabaseSettingsWindowController () {
  BOOL _window_loaded;
}

@property (assign) NSInteger argon2dMemory;
@property (assign) NSInteger argon2idMemory;

@property (assign) BOOL enableHistory;
@property (assign) NSInteger maxiumHistoryItems;
@property (assign) NSInteger maxiumHistorySize;

@property (assign) BOOL enforceKeyChange;
@property (assign) BOOL recommendKeyChange;
@property (assign) NSInteger enforceKeyChangeInterval;
@property (assign) NSInteger recommendKeyChangeInterval;

@end

@implementation MPDatabaseSettingsWindowController

/*
 * window — the settings sheet, built the first time it is asked for.
 * NSWindowController loads a window lazily only from an interface file, so
 * vault_ui_load_window does it: -loadWindow, then -windowDidLoad, once.
 * The superclass then refreshes the controls (-updateView).
 *
 * Inputs: none
 * Output: the window.
 */
- (NSWindow *)window {
  vault_ui_load_window(self, &_window_loaded);
  return super.window;
}

/*
 * loadWindow — builds the sheet MacPass's DatabaseSettingsWindow.xib held:
 * a tab view with the General, Security and Advanced tabs above Cancel and
 * OK.
 *
 * Inputs: none
 * Output: none; sets self.window and the outlets.
 */
- (void)loadWindow {
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(196, 240, 546, 395)
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
  window.title = SETTINGS_STRING(@"1.title", @"Window");
  window.releasedWhenClosed = NO;
  NSView *content = window.contentView;

  NSButton *ok_button = [NSButton buttonWithTitle:SETTINGS_STRING(@"289.title", @"OK") target:self action:@selector(save:)];
  ok_button.keyEquivalent = @"\r";
  NSButton *cancel_button = [NSButton buttonWithTitle:SETTINGS_STRING(@"957.title", @"Cancel") target:self action:@selector(close:)];
  cancel_button.keyEquivalent = @"\033";

  NSTabView *tab_view = [[NSTabView alloc] init];
  NSArray<NSArray *> *tabs = @[
    @[SETTINGS_STRING(@"358.label", @"General"), [self general_tab]],
    @[SETTINGS_STRING(@"370.label", @"Security"), [self security_tab]],
    @[SETTINGS_STRING(@"368.label", @"Advanced"), [self advanced_tab]]
  ];
  for(NSArray *tab in tabs) {
    NSTabViewItem *item = [[NSTabViewItem alloc] init];
    item.label = tab[0];
    item.view = tab[1];
    [tab_view addTabViewItem:item];
  }
  tab_view.delegate = self;
  self.sectionTabView = tab_view;

  vault_ui_add_views(content, @[ok_button, cancel_button, tab_view]);
  [NSLayoutConstraint activateConstraints:@[
    [tab_view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [content.trailingAnchor constraintEqualToAnchor:tab_view.trailingAnchor constant:20],
    [tab_view.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
    [cancel_button.topAnchor constraintEqualToAnchor:tab_view.bottomAnchor constant:10],
    [cancel_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:cancel_button.bottomAnchor constant:20],
    [ok_button.leadingAnchor constraintEqualToAnchor:cancel_button.trailingAnchor constant:12],
    [content.trailingAnchor constraintEqualToAnchor:ok_button.trailingAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:ok_button.bottomAnchor constant:20]
  ]];
  self.window = window;
}

/*
 * general_tab — the General tab: database name, description, compression,
 * color and the file's format.
 *
 * Inputs: none
 * Output: the tab's view; sets the General outlets.
 */
- (NSView *)general_tab {
  NSView *view = [[NSView alloc] init];

  NSTextField *name_label = [NSTextField labelWithString:SETTINGS_STRING(@"190.title", @"Database name:")];
  NSTextField *description_label = [NSTextField labelWithString:SETTINGS_STRING(@"257.title", @"Description:")];
  NSTextField *compression_label = [NSTextField labelWithString:SETTINGS_STRING(@"1405.title", @"Compression:")];
  NSTextField *color_label = [NSTextField labelWithString:SETTINGS_STRING(@"1435.title", @"Color:")];
  for(NSTextField *label in @[name_label, description_label, compression_label, color_label]) {
    label.alignment = NSTextAlignmentRight;
  }
  NSTextField *format_label = [NSTextField labelWithString:SETTINGS_STRING(@"bTk-YZ-x0G.title", @"File format:")];
  NSTextField *version_field = [NSTextField labelWithString:SETTINGS_STRING(@"Ush-4r-A1A.title", @"VersionInfo")];
  for(NSTextField *label in @[format_label, version_field]) {
    [label setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }

  NSTextField *name_field = [NSTextField textFieldWithString:@""];

  NSScrollView *description_scroll = [NSTextView scrollableTextView];
  description_scroll.borderType = NSBezelBorder;
  description_scroll.drawsBackground = NO;
  NSTextView *description_view = description_scroll.documentView;
  description_view.importsGraphics = NO;
  description_view.usesFontPanel = YES;
  description_view.usesFindPanel = YES;
  description_view.continuousSpellCheckingEnabled = YES;
  description_view.allowsUndo = YES;
  description_view.usesRuler = YES;
  description_view.layoutManager.allowsNonContiguousLayout = YES;
  description_view.automaticSpellingCorrectionEnabled = YES;
  description_view.smartInsertDeleteEnabled = YES;

  NSPopUpButton *compression_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  [compression_popup addItemWithTitle:SETTINGS_STRING(@"1397.title", @"None")];
  [compression_popup addItemWithTitle:SETTINGS_STRING(@"1398.title", @"GZip")];
  compression_popup.lastItem.tag = 1;

  HNHUIColorWell *color_well = [[HNHUIColorWell alloc] init];

  vault_ui_add_views(view, @[name_label, description_label, compression_label, color_label, format_label, version_field,
                    name_field, description_scroll, compression_popup, color_well]);
  [NSLayoutConstraint activateConstraints:@[
    [name_field.widthAnchor constraintEqualToConstant:280],
    [name_field.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [name_field.lastBaselineAnchor constraintEqualToAnchor:name_label.lastBaselineAnchor constant:1],
    [name_field.leadingAnchor constraintEqualToAnchor:name_label.trailingAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:name_field.trailingAnchor constant:20],
    [description_scroll.widthAnchor constraintEqualToConstant:280],
    [description_scroll.heightAnchor constraintEqualToConstant:100],
    [description_scroll.topAnchor constraintEqualToAnchor:name_field.bottomAnchor constant:8],
    [description_label.topAnchor constraintEqualToAnchor:name_label.bottomAnchor constant:11],
    [compression_popup.leadingAnchor constraintEqualToAnchor:name_field.leadingAnchor],
    [compression_popup.leadingAnchor constraintEqualToAnchor:description_scroll.leadingAnchor],
    [compression_popup.leadingAnchor constraintEqualToAnchor:color_well.leadingAnchor],
    [compression_popup.topAnchor constraintEqualToAnchor:description_scroll.bottomAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:compression_popup.trailingAnchor constant:20],
    [compression_label.centerYAnchor constraintEqualToAnchor:compression_popup.centerYAnchor],
    [color_well.widthAnchor constraintEqualToConstant:44],
    [color_well.heightAnchor constraintEqualToConstant:23],
    [color_well.topAnchor constraintEqualToAnchor:compression_popup.bottomAnchor constant:8],
    [color_well.centerYAnchor constraintEqualToAnchor:color_label.centerYAnchor],
    [description_label.trailingAnchor constraintEqualToAnchor:name_label.trailingAnchor],
    [description_label.trailingAnchor constraintEqualToAnchor:compression_label.trailingAnchor],
    [description_label.trailingAnchor constraintEqualToAnchor:color_label.trailingAnchor],
    [format_label.trailingAnchor constraintEqualToAnchor:color_label.trailingAnchor],
    [version_field.lastBaselineAnchor constraintEqualToAnchor:format_label.lastBaselineAnchor],
    [version_field.leadingAnchor constraintEqualToAnchor:format_label.trailingAnchor constant:8],
    [version_field.topAnchor constraintEqualToAnchor:color_well.bottomAnchor constant:8],
    [view.bottomAnchor constraintEqualToAnchor:version_field.bottomAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:version_field.trailingAnchor constant:20]
  ]];
  for(NSView *label in @[name_label, description_label, compression_label, color_label, format_label]) {
    [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20].active = YES;
  }

  self.databaseNameTextField = name_field;
  self.databaseDescriptionTextView = description_view;
  self.databaseCompressionPopupButton = compression_popup;
  self.databaseColorColorWell = color_well;
  self.fileVersionTextField = version_field;
  return view;
}

/*
 * algorithm_menu — a menu of KeePassKit algorithms (ciphers or key
 * derivations), each item titled with the algorithm's name and carrying
 * its UUID as the represented object, which is how the Security tab finds
 * the item for a database's algorithm.
 *
 * Inputs:
 *   algorithms — KPKCipher or KPKKeyDerivation instances
 *
 * Output: the menu.
 */
static NSMenu *
algorithm_menu(NSArray *algorithms)
{
  NSMenu *menu = [[NSMenu alloc] init];
  for(id algorithm in algorithms) {
    NSMenuItem *item = [menu addItemWithTitle:[algorithm valueForKey:@"name"] action:NULL keyEquivalent:@""];
    item.representedObject = [algorithm valueForKey:@"uuid"];
  }
  return menu;
}

/*
 * security_tab — the Security tab: the cipher, and a "Key derivation" box
 * with the algorithm, a borderless tab view holding each algorithm's
 * parameters (identified by the algorithm's UUID) and Generate Parameters.
 * Menus and identifiers are complete when this returns: HNHUi's -window
 * runs -updateView, which selects by them, as soon as anything asks for
 * the window, even while it is still loading.
 *
 * Inputs: none
 * Output: the tab's view; sets the Security outlets.
 */
- (NSView *)security_tab {
  NSView *view = [[NSView alloc] init];

  NSTextField *cipher_label = [NSTextField labelWithString:SETTINGS_STRING(@"gxY-UL-bEG.title", @"Encryption:")];
  NSPopUpButton *cipher_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  cipher_popup.menu = algorithm_menu([KPKCipher availableCiphers]);

  NSBox *box = [[NSBox alloc] init];
  box.title = SETTINGS_STRING(@"pbl-Mb-r8V.title", @"Key derivation");
  NSView *box_content = box.contentView;

  NSTextField *kdf_label = [NSTextField labelWithString:SETTINGS_STRING(@"GVd-KH-pHc.title", @"Algorithm")];
  [kdf_label setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSPopUpButton *kdf_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  kdf_popup.menu = algorithm_menu([KPKKeyDerivation availableKeyDerivations]);
  kdf_popup.target = self;
  kdf_popup.action = @selector(selectKeyDerivation:);

  NSButton *generate_button = [NSButton buttonWithTitle:SETTINGS_STRING(@"PoI-Er-Y8P.title", @"Generate Parameters")
                                                 target:self
                                                 action:@selector(benchmarkParametersForDelay:)];
  generate_button.bezelStyle = NSBezelStyleToolbar;
  generate_button.lineBreakMode = NSLineBreakByTruncatingTail;

  NSTabView *kdf_tab_view = [[NSTabView alloc] init];
  kdf_tab_view.tabViewType = NSNoTabsNoBorder;
  kdf_tab_view.drawsBackground = NO;
  NSArray<NSArray *> *kdf_tabs = @[
    @[SETTINGS_STRING(@"ft1-pl-lpO.label", @"Aes"), [self aes_view], [KPKAESKeyDerivation uuid]],
    @[SETTINGS_STRING(@"6qB-sH-9FI.label", @"Argon2d"), [self argon2_view:NO], [KPKArgon2DKeyDerivation uuid]],
    @[SETTINGS_STRING(@"xI9-6m-9ju.label", @"Argon2id"), [self argon2_view:YES], [KPKArgon2IDKeyDerivation uuid]]
  ];
  for(NSArray *tab in kdf_tabs) {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:tab[2]];
    item.label = tab[0];
    item.view = tab[1];
    [kdf_tab_view addTabViewItem:item];
  }

  vault_ui_add_views(box_content, @[kdf_label, kdf_popup, generate_button, kdf_tab_view]);
  vault_ui_add_views(view, @[cipher_label, cipher_popup, box]);
  [NSLayoutConstraint activateConstraints:@[
    [cipher_popup.widthAnchor constraintGreaterThanOrEqualToConstant:150],
    [cipher_popup.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [cipher_popup.leadingAnchor constraintEqualToAnchor:cipher_label.trailingAnchor constant:8],
    [cipher_popup.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:cipher_popup.trailingAnchor constant:20],
    [cipher_label.lastBaselineAnchor constraintEqualToAnchor:cipher_popup.lastBaselineAnchor],
    [cipher_label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [box.topAnchor constraintEqualToAnchor:cipher_popup.bottomAnchor constant:8],
    [box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:20],
    [kdf_popup.widthAnchor constraintEqualToAnchor:cipher_popup.widthAnchor],
    [kdf_popup.topAnchor constraintEqualToAnchor:box_content.topAnchor constant:20],
    [box_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:kdf_popup.trailingAnchor constant:20],
    [kdf_popup.leadingAnchor constraintEqualToAnchor:kdf_label.trailingAnchor constant:8],
    [kdf_popup.centerXAnchor constraintEqualToAnchor:box_content.centerXAnchor],
    [kdf_popup.lastBaselineAnchor constraintEqualToAnchor:kdf_label.lastBaselineAnchor],
    [kdf_label.leadingAnchor constraintGreaterThanOrEqualToAnchor:box_content.leadingAnchor constant:20],
    [kdf_tab_view.topAnchor constraintEqualToAnchor:kdf_popup.bottomAnchor constant:8],
    [kdf_tab_view.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],
    [box.trailingAnchor constraintEqualToAnchor:kdf_tab_view.trailingAnchor constant:12],
    [generate_button.topAnchor constraintEqualToAnchor:kdf_tab_view.bottomAnchor constant:8],
    [generate_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:box_content.leadingAnchor constant:20],
    [box_content.trailingAnchor constraintEqualToAnchor:generate_button.trailingAnchor constant:20],
    [box.bottomAnchor constraintEqualToAnchor:generate_button.bottomAnchor constant:18]
  ]];

  self.cipherPopupButton = cipher_popup;
  self.keyDerivationPopupButton = kdf_popup;
  self.keyDerivationSettingsTabView = kdf_tab_view;
  self.createKeyDerivationParametersButton = generate_button;
  return view;
}

/*
 * aes_view — the AES key derivation's parameters: its rounds.
 *
 * Inputs: none
 * Output: the view; sets aesEncryptionRoundsTextField.
 */
- (NSView *)aes_view {
  NSView *view = [[NSView alloc] init];
  NSTextField *rounds_label = [NSTextField labelWithString:SETTINGS_STRING(@"uUQ-9s-M5E.title", @"Rounds")];
  [rounds_label setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSTextField *rounds_field = [NSTextField textFieldWithString:@""];
  rounds_field.formatter = [[MPNumericalInputFormatter alloc] init];

  vault_ui_add_views(view, @[rounds_label, rounds_field]);
  [NSLayoutConstraint activateConstraints:@[
    [rounds_field.widthAnchor constraintEqualToConstant:150],
    [rounds_field.leadingAnchor constraintEqualToAnchor:rounds_label.trailingAnchor constant:8],
    [rounds_label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:rounds_field.bottomAnchor constant:20],
    [rounds_field.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:rounds_field.trailingAnchor constant:20],
    [rounds_field.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [rounds_field.lastBaselineAnchor constraintEqualToAnchor:rounds_label.lastBaselineAnchor]
  ]];
  self.aesEncryptionRoundsTextField = rounds_field;
  return view;
}

/*
 * argon2_view — an Argon2 key derivation's parameters: threads,
 * iterations, and memory with its stepper. Argon2d and Argon2id take the
 * same parameters and get the same view.
 *
 * Inputs:
 *   argon2id — YES for Argon2id's view, NO for Argon2d's
 *
 * Output: the view; sets that variant's threads, iterations and memory
 *   outlets.
 */
- (NSView *)argon2_view:(BOOL)argon2id {
  NSView *view = [[NSView alloc] init];
  NSTextField *threads_label = [NSTextField labelWithString:argon2id ? SETTINGS_STRING(@"9zh-4T-smL.title", @"Threads")
                                                                     : SETTINGS_STRING(@"2QI-ne-N5d.title", @"Threads")];
  NSTextField *iterations_label = [NSTextField labelWithString:argon2id ? SETTINGS_STRING(@"106-gi-Vnb.title", @"Iterations")
                                                                        : SETTINGS_STRING(@"2ZA-Gc-JdZ.title", @"Iterations")];
  NSTextField *memory_label = [NSTextField labelWithString:argon2id ? SETTINGS_STRING(@"mq2-0M-8jv.title", @"Memory")
                                                                    : SETTINGS_STRING(@"iRY-If-Kwn.title", @"Memory")];
  for(NSTextField *label in @[threads_label, iterations_label, memory_label]) {
    [label setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }
  /* Argon2's limits: up to 2^24 - 1 lanes (threads), 2^32 - 1 passes. */
  NSTextField *threads_field = formatted_field(integer_formatter(1, 16777215), YES);
  NSTextField *iterations_field = formatted_field(integer_formatter(1, 4294967295), YES);
  NSTextField *memory_field = formatted_field(byte_count_formatter(), NO);
  NSStepper *memory_stepper = stepper();

  vault_ui_add_views(view, @[threads_label, iterations_label, memory_label, threads_field, iterations_field, memory_field, memory_stepper]);
  [NSLayoutConstraint activateConstraints:@[
    [threads_field.widthAnchor constraintEqualToConstant:150],
    [threads_field.topAnchor constraintEqualToAnchor:view.topAnchor constant:8],
    [threads_field.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
    [threads_field.leadingAnchor constraintEqualToAnchor:threads_label.trailingAnchor constant:8],
    [threads_label.lastBaselineAnchor constraintEqualToAnchor:threads_field.lastBaselineAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:threads_field.trailingAnchor constant:20],
    [iterations_field.topAnchor constraintEqualToAnchor:threads_field.bottomAnchor constant:10],
    [iterations_field.leadingAnchor constraintEqualToAnchor:threads_field.leadingAnchor],
    [iterations_field.widthAnchor constraintEqualToAnchor:threads_field.widthAnchor],
    [iterations_field.leadingAnchor constraintEqualToAnchor:iterations_label.trailingAnchor constant:8],
    [iterations_label.lastBaselineAnchor constraintEqualToAnchor:iterations_field.lastBaselineAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:iterations_field.trailingAnchor constant:20],
    [memory_field.topAnchor constraintEqualToAnchor:iterations_field.bottomAnchor constant:10],
    [memory_field.leadingAnchor constraintEqualToAnchor:iterations_field.leadingAnchor],
    [memory_field.leadingAnchor constraintEqualToAnchor:memory_label.trailingAnchor constant:8],
    [memory_label.lastBaselineAnchor constraintEqualToAnchor:memory_field.lastBaselineAnchor],
    [view.bottomAnchor constraintEqualToAnchor:memory_field.bottomAnchor constant:20],
    [memory_stepper.leadingAnchor constraintEqualToAnchor:memory_field.trailingAnchor constant:8],
    [memory_stepper.trailingAnchor constraintEqualToAnchor:iterations_field.trailingAnchor],
    [memory_stepper.centerYAnchor constraintEqualToAnchor:memory_field.centerYAnchor]
  ]];
  for(NSView *label in @[threads_label, iterations_label, memory_label]) {
    [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20].active = YES;
  }

  if(argon2id) {
    self.argon2idThreadsTextField = threads_field;
    self.argon2idIterationsTextField = iterations_field;
    self.argon2idMemoryTextField = memory_field;
    self.argon2idMemoryStepper = memory_stepper;
  }
  else {
    self.argon2dThreadsTextField = threads_field;
    self.argon2dIterationsTextField = iterations_field;
    self.argon2dMemoryTextField = memory_field;
    self.argon2dMemoryStepper = memory_stepper;
  }
  return view;
}

/*
 * advanced_tab — the Advanced tab: a grid of history limits, the recycle
 * bin, the default username, the template group and the key change
 * policy, labels in the first column, controls in the second, steppers in
 * the third.
 *
 * Inputs: none
 * Output: the tab's view; sets the Advanced outlets.
 */
- (NSView *)advanced_tab {
  NSView *view = [[NSView alloc] init];
  NSView *empty = NSGridCell.emptyContentView;

  NSButton *history_check = [NSButton checkboxWithTitle:SETTINGS_STRING(@"532.title", @"Enable Entry History") target:nil action:NULL];
  [history_check setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *size_label = [NSTextField labelWithString:SETTINGS_STRING(@"1269.title", @"Maximum history size:")];
  size_label.enabled = NO;
  NSTextField *size_field = formatted_field(byte_count_formatter(), NO);
  NSStepper *size_stepper = stepper();

  NSTextField *items_label = [NSTextField labelWithString:SETTINGS_STRING(@"558.title", @"Maximum items in history:")];
  items_label.enabled = NO;
  NSTextField *items_field = formatted_field(nil, NO);
  NSStepper *items_stepper = stepper();

  NSBox *history_separator = [[NSBox alloc] init];
  history_separator.boxType = NSBoxSeparator;

  NSButton *trash_check = [NSButton checkboxWithTitle:SETTINGS_STRING(@"536.title", @"Enable Recycle Bin") target:nil action:NULL];
  NSTextField *trash_label = [NSTextField labelWithString:SETTINGS_STRING(@"kI5-Kp-byE.title", @"Recyclebin Group:")];
  NSPopUpButton *trash_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];

  NSTextField *username_label = [NSTextField labelWithString:SETTINGS_STRING(@"1591.title", @"Default Username:")];
  NSTextField *username_field = [NSTextField textFieldWithString:@""];

  NSTextField *template_label = [NSTextField labelWithString:SETTINGS_STRING(@"1588.title", @"Template Group:")];
  NSPopUpButton *template_popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];

  NSBox *key_separator = [[NSBox alloc] init];
  key_separator.boxType = NSBoxSeparator;

  NSButton *recommend_check = [NSButton checkboxWithTitle:SETTINGS_STRING(@"CtU-Eq-dgy.title", @"Recommend key change") target:nil action:NULL];
  [recommend_check setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *recommend_label = [NSTextField labelWithString:SETTINGS_STRING(@"Xib-Fn-sqx.title", @"Recommend key change")];
  NSTextField *recommend_field = formatted_field([[MPDayCountFormatter alloc] init], NO);
  NSStepper *recommend_stepper = stepper();

  NSButton *enforce_check = [NSButton checkboxWithTitle:SETTINGS_STRING(@"z6u-YT-7LE.title", @"Force key change") target:nil action:NULL];
  NSTextField *enforce_label = [NSTextField labelWithString:SETTINGS_STRING(@"5QH-N1-FHK.title", @"Enforce key change")];
  NSTextField *enforce_field = formatted_field([[MPDayCountFormatter alloc] init], NO);
  NSStepper *enforce_stepper = stepper();

  NSButton *enforce_once_check = [NSButton checkboxWithTitle:SETTINGS_STRING(@"pA1-aL-KjT.title", @"Force key change once after unlocking")
                                                      target:nil
                                                      action:NULL];

  NSTextField *last_change_field = [NSTextField labelWithString:SETTINGS_STRING(@"KL5-Q0-xoF.title", @"Last key change was at: DATE")];
  last_change_field.selectable = YES;
  last_change_field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  last_change_field.textColor = NSColor.secondaryLabelColor;
  [last_change_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  for(NSTextField *label in @[trash_label, recommend_label, enforce_label]) {
    [label setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }

  NSGridView *grid = [NSGridView gridViewWithViews:@[
    @[empty, history_check, empty],
    @[size_label, size_field, size_stepper],
    @[items_label, items_field, items_stepper],
    @[empty, history_separator, empty],
    @[empty, trash_check, empty],
    @[trash_label, trash_popup, empty],
    @[username_label, username_field, empty],
    @[template_label, template_popup, empty],
    @[empty, key_separator, empty],
    @[empty, recommend_check, empty],
    @[recommend_label, recommend_field, recommend_stepper],
    @[empty, enforce_check, empty],
    @[enforce_label, enforce_field, enforce_stepper],
    @[empty, enforce_once_check, empty],
    @[empty, last_change_field, empty]
  ]];
  grid.xPlacement = NSGridCellPlacementLeading;
  grid.yPlacement = NSGridCellPlacementBottom;
  grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
  grid.columnSpacing = 10;
  [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
  [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;

  vault_ui_add_views(view, @[grid]);
  [NSLayoutConstraint activateConstraints:@[
    [items_field.topAnchor constraintEqualToAnchor:size_field.bottomAnchor constant:10],
    [grid.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [grid.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:grid.trailingAnchor constant:20],
    [view.bottomAnchor constraintGreaterThanOrEqualToAnchor:grid.bottomAnchor constant:20]
  ]];

  self.enableHistoryCheckButton = history_check;
  self.historyMaximumSizeTextField = size_field;
  self.historyMaximumSizeStepper = size_stepper;
  self.historyMaximumItemsTextField = items_field;
  self.historyMaximumItemsStepper = items_stepper;
  self.enableTrashCheckButton = trash_check;
  self.selectTrashGoupPopUpButton = trash_popup;
  self.defaultUsernameTextField = username_field;
  self.templateGroupPopUpButton = template_popup;
  self.recommendKeyChangeCheckButton = recommend_check;
  self.recommendKeyChangeIntervalTextField = recommend_field;
  self.recommendKeyChangeIntervalStepper = recommend_stepper;
  self.enforceKeyChangeCheckButton = enforce_check;
  self.enforceKeyChangeIntervalTextField = enforce_field;
  self.enforceKeyChangeIntervalStepper = enforce_stepper;
  self.enforceKeyChangeOnceCheckButton = enforce_once_check;
  self.lastKeyChangeTextField = last_change_field;
  return view;
}

- (void)windowDidLoad {
  [super windowDidLoad];

  NSAssert(self.document != nil, @"Document needs to be present");
}

#pragma mark Actions

- (IBAction)selectKeyDerivation:(id)sender {
  NSUUID *uuid = self.keyDerivationPopupButton.selectedItem.representedObject;
  [self.keyDerivationSettingsTabView selectTabViewItemWithIdentifier:uuid];
}

- (IBAction)save:(id)sender {
  /* General */
  KPKMetaData *metaData = ((MPDocument *)self.document).tree.metaData;
  /* TODO move settingsChanged updates to KeePassKit as it's the models responsibility */
  metaData.databaseDescription = self.databaseDescriptionTextView.string;
  metaData.databaseName = self.databaseNameTextField.stringValue;
  
  NSInteger compressionIndex = self.databaseCompressionPopupButton.indexOfSelectedItem;
  if(compressionIndex >= KPKCompressionNone && compressionIndex < KPKCompressionCount) {
    metaData.compressionAlgorithm = (uint32_t)compressionIndex;
  }
  NSColor *databaseColor = self.databaseColorColorWell.color;
  if([databaseColor isEqual:[NSColor clearColor]]) {
    metaData.color = nil;
  }
  else {
    metaData.color = databaseColor;
  }
  
  /* Advanced */
  metaData.useTrash = HNHUIBoolForState(self.enableTrashCheckButton.state);
  NSMenuItem *trashMenuItem = self.selectTrashGoupPopUpButton.selectedItem;
  KPKGroup *trashGroup = trashMenuItem.representedObject;
  ((MPDocument *)self.document).tree.trash  = trashGroup;
  
  BOOL requiresHistoryMaintainance = NO;
  requiresHistoryMaintainance = (metaData.historyMaxSize > self.historyMaximumSizeTextField.integerValue ||
                                 metaData.historyMaxItems > self.historyMaximumItemsTextField.integerValue);
  
  metaData.historyMaxItems = self.enableHistory ? self.maxiumHistoryItems : -1;
  metaData.historyMaxSize = self.maxiumHistorySize;
  
  /* only maintain history if actually needed */
  if(requiresHistoryMaintainance) {
    KPKTree *tree = ((MPDocument *)self.document).tree;
    [tree maintainHistory];
  }
  
  NSMenuItem *templateMenuItem = self.templateGroupPopUpButton.selectedItem;
  KPKGroup *templateGroup = templateMenuItem.representedObject;
  ((MPDocument *)self.document).templates = templateGroup;
  
  BOOL enforceMasterKeyChange = HNHUIBoolForState(self.enforceKeyChangeCheckButton.state);
  BOOL recommendMasterKeyChange = HNHUIBoolForState(self.recommendKeyChangeCheckButton.state);
  
  enforceMasterKeyChange &= (self.enforceKeyChangeIntervalTextField.stringValue.length != 0);
  recommendMasterKeyChange &= (self.recommendKeyChangeIntervalTextField.stringValue.length != 0);
  
  NSInteger enfoceInterval = self.enforceKeyChangeIntervalTextField.integerValue;
  NSInteger recommendInterval = self.recommendKeyChangeIntervalTextField.integerValue;
  
  metaData.masterKeyChangeEnforcementInterval = enforceMasterKeyChange ? enfoceInterval : -1;
  metaData.masterKeyChangeRecommendationInterval = recommendMasterKeyChange ? recommendInterval : -1;
  metaData.enforceMasterKeyChangeOnce = HNHUIBoolForState(self.enforceKeyChangeOnceCheckButton.state);
  
  metaData.defaultUserName = self.defaultUsernameTextField.stringValue;
  
  /* Security */
  metaData.cipherUUID = self.cipherPopupButton.selectedItem.representedObject;
  
  NSUUID *selectedKdfUUID = self.keyDerivationSettingsTabView.selectedTabViewItem.identifier;
  KPKAESKeyDerivation *aesKdf = [[KPKAESKeyDerivation alloc] initWithParameters:[KPKAESKeyDerivation defaultParameters]];
  KPKArgon2DKeyDerivation *argon2dKdf = [[KPKArgon2DKeyDerivation alloc] initWithParameters:[KPKArgon2DKeyDerivation defaultParameters]];
  KPKArgon2IDKeyDerivation *argon2idKdf = [[KPKArgon2IDKeyDerivation alloc] initWithParameters:[KPKArgon2IDKeyDerivation defaultParameters]];
  
  if([selectedKdfUUID isEqual:aesKdf.uuid]) {
    
    aesKdf.rounds = self.aesEncryptionRoundsTextField.integerValue;
    metaData.keyDerivationParameters = aesKdf.parameters;
  }
  else if([selectedKdfUUID isEqual:argon2dKdf.uuid]) {
    
    argon2dKdf.iterations = self.argon2dIterationsTextField.integerValue;
    argon2dKdf.memory = self.argon2dMemory;
    argon2dKdf.threads = self.argon2dThreadsTextField.intValue;
    metaData.keyDerivationParameters = argon2dKdf.parameters;
  }
  else if([selectedKdfUUID isEqual:argon2idKdf.uuid]) {
    argon2idKdf.iterations = self.argon2idIterationsTextField.integerValue;
    argon2idKdf.memory = self.argon2idMemory;
    argon2idKdf.threads = self.argon2idThreadsTextField.intValue;
    metaData.keyDerivationParameters = argon2idKdf.parameters;
  }
  
  /* Changes to metadata aren't backed by undomanager, thus we need to manually set the document dirty */
  [self.document updateChangeCount:NSChangeDone];
  [self close:nil];
}

- (IBAction)close:(id)sender {
  [self dismissSheet:0];
}

/*
 * benchmarkParametersForDelay: — Generate Parameters: measure this Mac
 * and fill in the shown key derivation's cost for about one second of
 * unlocking. AES gets its rounds. Argon2d and Argon2id keep the memory
 * and threads in their fields and get their iterations, as KeePassXC's
 * benchmark does. The button is disabled while the measurement runs on a
 * background queue; nothing is saved until Save.
 *
 * Inputs:
 *   sender — the Generate Parameters button
 *
 * Output: none
 */
- (IBAction)benchmarkParametersForDelay:(id)sender {
  NSUUID *selectedKdfUUID = self.keyDerivationSettingsTabView.selectedTabViewItem.identifier;
  self.createKeyDerivationParametersButton.enabled = NO;
  if([selectedKdfUUID isEqual:[KPKAESKeyDerivation uuid]]) {
    [KPKAESKeyDerivation parametersForDelay:1 completionHandler:^(NSDictionary * _Nonnull options) {
      self.aesEncryptionRoundsTextField.integerValue = [options[KPKAESRoundsOption] unsignedInteger64Value];
      self.createKeyDerivationParametersButton.enabled = YES;
    }];
    return;
  }
  BOOL argon2id = [selectedKdfUUID isEqual:[KPKArgon2IDKeyDerivation uuid]];
  Class kdf_class = argon2id ? KPKArgon2IDKeyDerivation.class : KPKArgon2DKeyDerivation.class;
  KPKArgon2DKeyDerivation *kdf = [[kdf_class alloc] initWithParameters:[kdf_class defaultParameters]];
  kdf.memory = argon2id ? self.argon2idMemory : self.argon2dMemory;
  kdf.threads = (argon2id ? self.argon2idThreadsTextField : self.argon2dThreadsTextField).intValue;
  NSTextField *iterations_field = argon2id ? self.argon2idIterationsTextField : self.argon2dIterationsTextField;
  [kdf iterationsForDelay:1 completionHandler:^(uint64_t iterations) {
    /* 0: the memory or threads are outside Argon2's limits; leave the field as it was */
    if(iterations > 0) {
      iterations_field.integerValue = (NSInteger)iterations;
    }
    self.createKeyDerivationParametersButton.enabled = YES;
  }];
}

- (void)updateView {
  if(!self.isDirty) {
    return;
  }
  if(!self.document) {
    return; // no document, just leave
  }
  /* Update all stuff that might have changed */
  KPKTree *tree = ((MPDocument *)self.document).tree;
  [self _setupDatabaseTab:tree];
  [self _setupSecurityTab:tree.metaData];
  [self _setupAdvancedTab:tree];
  self.isDirty = NO;
}

- (void)showSettingsTab:(MPDatabaseSettingsTab)tab {
  /*
   We need to make sure the window is loaded
   so we just call the the getter and let the loading commence
   */
  if(![self window]) {
    return;
  }
  [self.sectionTabView selectTabViewItemAtIndex:tab];
}

#pragma mark NSTableViewDelegate
- (BOOL)tabView:(NSTabView *)tabView shouldSelectTabViewItem:(NSTabViewItem *)tabViewItem {
  NSUInteger index = [tabView indexOfTabViewItem:tabViewItem];
  switch ((MPDatabaseSettingsTab)index) {
    case MPDatabaseSettingsTabSecurity:
    case MPDatabaseSettingsTabAdvanced:
    case MPDatabaseSettingsTabGeneral:
      return YES;
      
    default:
      return NO;
  }
}

#pragma mark Private Helper
- (void)_setupDatabaseTab:(KPKTree *)tree {
  self.databaseNameTextField.stringValue = tree.metaData.databaseName ?: @"";
  self.databaseDescriptionTextView.string = tree.metaData.databaseDescription ?: @"";
  [self.databaseCompressionPopupButton selectItemAtIndex:tree.metaData.compressionAlgorithm];
  self.databaseColorColorWell.color = tree.metaData.color ? tree.metaData.color : NSColor.clearColor;
  
  
  NSData *fileData = [NSData dataWithContentsOfURL:((MPDocument *)self.document).fileURL];
  if(!fileData) {
    self.fileVersionTextField.stringValue = NSLocalizedString(@"UNKNOWN_FORMAT_FILE_NOT_SAVED_YET", "Database format is unknown since the file is not saved yet");
  }
  else {
    KPKFileVersion version = [[KPKFormat sharedFormat] fileVersionForData:fileData];
    NSDictionary *nameMappings = @{
                                   @(KPKDatabaseFormatKdb): @"Kdb",
                                   @(KPKDatabaseFormatKdbx): @"Kdbx",
                                   @(KPKDatabaseFormatUnknown): NSLocalizedString(@"UNKNOWN_FORMAT", "Unknown database format.")
                                   };
    
    NSUInteger mayor = (version.version >> 16);
    NSUInteger minor = (version.version & 0xFFFF);
    
    self.fileVersionTextField.stringValue = [NSString stringWithFormat:@"%@ (Version %ld.%ld)", nameMappings[@(version.format)], mayor, minor];
  }
}

- (void)_setupSecurityTab:(KPKMetaData *)metaData {
  /*
   If kdf or cipher is not found, exceptions are thrown.
   This should not happen since we should not be able to load a file with unknown cipher/kdf
   */
  KPKKeyDerivation *keyDerivation = [KPKKeyDerivation keyDerivationWithParameters:metaData.keyDerivationParameters];
  NSUInteger kdfIndex = [self.keyDerivationPopupButton.menu indexOfItemWithRepresentedObject:keyDerivation.uuid];
  [self.keyDerivationPopupButton selectItemAtIndex:kdfIndex];
  [self.keyDerivationSettingsTabView selectTabViewItemWithIdentifier:keyDerivation.uuid];
  
  /* fill defaults for AES */
  KPKAESKeyDerivation *aesKdf = [[KPKAESKeyDerivation alloc] initWithParameters:[KPKAESKeyDerivation defaultParameters]];
  self.aesEncryptionRoundsTextField.integerValue = aesKdf.rounds;
  
  /* fill defaults for Argon2d */
  KPKArgon2DKeyDerivation *argon2dKdf = [[KPKArgon2DKeyDerivation alloc] initWithParameters:[KPKArgon2DKeyDerivation defaultParameters]];
  self.argon2dIterationsTextField.integerValue = argon2dKdf.iterations;
  self.argon2dMemory = argon2dKdf.memory;
  self.argon2dThreadsTextField.integerValue = argon2dKdf.threads;
  
  /* fill defaults for Argon2id */
  KPKArgon2IDKeyDerivation *argon2idKdf = [[KPKArgon2IDKeyDerivation alloc] initWithParameters:[KPKArgon2IDKeyDerivation defaultParameters]];
  self.argon2idIterationsTextField.integerValue = argon2idKdf.iterations;
  self.argon2idMemory = argon2idKdf.memory;
  self.argon2idThreadsTextField.integerValue = argon2idKdf.threads;
  
  if([keyDerivation isMemberOfClass:KPKAESKeyDerivation.class]) {
    /* set to database values */
    KPKAESKeyDerivation *aesKdf = (KPKAESKeyDerivation *)keyDerivation;
    self.aesEncryptionRoundsTextField.integerValue = aesKdf.rounds;
    self.createKeyDerivationParametersButton.enabled = YES;
  }
  else if([keyDerivation isMemberOfClass:KPKArgon2DKeyDerivation.class]) {
    /* set to database value */
    KPKArgon2DKeyDerivation *argon2dKdf = (KPKArgon2DKeyDerivation *)keyDerivation;
    self.argon2dMemory = argon2dKdf.memory;
    self.argon2dThreadsTextField.integerValue = argon2dKdf.threads;
    self.argon2dIterationsTextField.integerValue = argon2dKdf.iterations;
  }
  else if([keyDerivation isMemberOfClass:KPKArgon2IDKeyDerivation.class]) {
    /* set to database value */
    KPKArgon2IDKeyDerivation *argon2idKdf = (KPKArgon2IDKeyDerivation *)keyDerivation;
    self.argon2idMemory = argon2idKdf.memory;
    self.argon2idThreadsTextField.integerValue = argon2idKdf.threads;
    self.argon2idIterationsTextField.integerValue = argon2idKdf.iterations;
  }
  else {
    NSAssert(NO, @"Unkown key derivation");
  }
  
  self.argon2dMemoryStepper.minValue = 8*1024; // 8KB minimum
  self.argon2dMemoryStepper.maxValue = max_stepper_value;
  self.argon2dMemoryStepper.increment = 1024*1024; // 1 megabytes steps
  [self.argon2dMemoryTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(argon2dMemory)) options:nil];
  [self.argon2dMemoryStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(argon2dMemory)) options:nil];

  self.argon2idMemoryStepper.minValue = 8*1024; // 8KB minimum
  self.argon2idMemoryStepper.maxValue = max_stepper_value;
  self.argon2idMemoryStepper.increment = 1024*1024; // 1 megabytes steps
  [self.argon2idMemoryTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(argon2idMemory)) options:nil];
  [self.argon2idMemoryStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(argon2idMemory)) options:nil];
  
  NSUInteger cipherIndex = [self.cipherPopupButton.menu indexOfItemWithRepresentedObject:metaData.cipherUUID];
  [self.cipherPopupButton selectItemAtIndex:cipherIndex];
}

- (void)_setupAdvancedTab:(KPKTree *)tree {
  /* history */
  self.enableHistory = tree.metaData.isHistoryEnabled;
  [self.enableHistoryCheckButton bind:NSValueBinding
                             toObject:self
                          withKeyPath:NSStringFromSelector(@selector(enableHistory))
                              options:nil];
  
  /* history size */
  self.maxiumHistorySize = tree.metaData.historyMaxSize;
  self.historyMaximumSizeStepper.minValue = 0;
  self.historyMaximumSizeStepper.maxValue = max_stepper_value;
  self.historyMaximumSizeStepper.increment = 1024*1024; // 1MB
  [self.historyMaximumSizeStepper bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enableHistory)) options:nil];
  [self.historyMaximumSizeStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(maxiumHistorySize)) options:nil];
  [self.historyMaximumSizeTextField bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enableHistory)) options:nil];
  [self.historyMaximumSizeTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(maxiumHistorySize)) options:nil];
  
  /* history count */
  self.maxiumHistoryItems = MAX(0,tree.metaData.historyMaxItems); // prevent -1 form showing up directly
  self.historyMaximumItemsStepper.minValue = 0;
  self.historyMaximumItemsStepper.maxValue = max_stepper_value;
  self.historyMaximumItemsStepper.increment = 1;
  [self.historyMaximumItemsStepper bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enableHistory)) options:nil];
  [self.historyMaximumItemsStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(maxiumHistoryItems)) options:nil];
  [self.historyMaximumItemsTextField bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enableHistory)) options:nil];
  [self.historyMaximumItemsTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(maxiumHistoryItems)) options:nil];
  
  /* trash */
  HNHUISetStateFromBool(self.enableTrashCheckButton, tree.metaData.useTrash);
  self.selectTrashGoupPopUpButton.enabled = tree.metaData.useTrash;
  [self.enableTrashCheckButton bind:NSValueBinding toObject:self.selectTrashGoupPopUpButton withKeyPath:NSEnabledBinding options:nil];
  [self _updateTrashFolders:tree];
  
  /* default username */
  self.defaultUsernameTextField.stringValue = tree.metaData.defaultUserName ?: @"";
  self.defaultUsernameTextField.editable = YES;
  [self _updateTemplateGroup:tree];
  
  /* key changes */
  self.enforceKeyChange = tree.metaData.enforceMasterKeyChange;
  self.recommendKeyChange = tree.metaData.recommendMasterKeyChange;
  HNHUISetStateFromBool(self.enforceKeyChangeOnceCheckButton, tree.metaData.enforceMasterKeyChangeOnce);
  
  [self.enforceKeyChangeCheckButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enforceKeyChange)) options:nil];
  [self.recommendKeyChangeCheckButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(recommendKeyChange)) options:nil];
  
  /* intervals use -1 to encode disabled, do not show this in text fields! */
  self.enforceKeyChangeInterval = MAX(0,tree.metaData.masterKeyChangeEnforcementInterval);
  self.enforceKeyChangeIntervalStepper.minValue = 0;
  self.enforceKeyChangeIntervalStepper.maxValue = max_stepper_value;
  self.enforceKeyChangeIntervalStepper.increment = 1; // 1 day steps
  [self.enforceKeyChangeIntervalStepper bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enforceKeyChange)) options:nil];
  [self.enforceKeyChangeIntervalStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enforceKeyChangeInterval)) options:nil];
  [self.enforceKeyChangeIntervalTextField bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enforceKeyChange)) options:nil];
  [self.enforceKeyChangeIntervalTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enforceKeyChangeInterval)) options:nil];
  
  NSString *valueFormat = NSLocalizedString(@"EVERY_%ld_DAYS", @"Recommend/Enforce key change intervall format");
  
  ((MPDayCountFormatter *)self.enforceKeyChangeIntervalTextField.formatter).valueFormat = valueFormat;
  
  self.recommendKeyChangeInterval = MAX(0,tree.metaData.masterKeyChangeRecommendationInterval);
  self.recommendKeyChangeIntervalStepper.minValue = 0;
  self.recommendKeyChangeIntervalStepper.maxValue = max_stepper_value;
  self.recommendKeyChangeIntervalStepper.increment = 1; // 1 day steps
  [self.recommendKeyChangeIntervalStepper bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(recommendKeyChange)) options:nil];
  [self.recommendKeyChangeIntervalStepper bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(recommendKeyChangeInterval)) options:nil];
  [self.recommendKeyChangeIntervalTextField bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(recommendKeyChange)) options:nil];
  [self.recommendKeyChangeIntervalTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(recommendKeyChangeInterval)) options:nil];
  ((MPDayCountFormatter *)self.recommendKeyChangeIntervalTextField.formatter).valueFormat = valueFormat;
  
  if(nil != tree.metaData.masterKeyChanged) {
    NSString *keyChangeTextFormat = NSLocalizedString(@"LAST_DATABASE_KEY_CHANGE_DATE_%@", "Information about last key change date");
    NSDateFormatter *changeDateFormatter = [[NSDateFormatter alloc] init];
    changeDateFormatter.timeStyle = NSDateFormatterNoStyle;
    changeDateFormatter.dateStyle = NSDateFormatterLongStyle;
    
    NSString *keyChangeDateString = [changeDateFormatter stringFromDate:tree.metaData.masterKeyChanged];
    
    self.lastKeyChangeTextField.stringValue = [NSString stringWithFormat:keyChangeTextFormat, keyChangeDateString];
  }
  else {
    self.lastKeyChangeTextField.stringValue = NSLocalizedString(@"DATABASE_KEY_NEVER_CHANGED", "Displayed when the databse key was never changed/is not set");
  }
}

- (void)_updateFirstResponder {
  NSTabViewItem *selected = self.sectionTabView.selectedTabViewItem;
  MPDatabaseSettingsTab tab = [self.sectionTabView.tabViewItems indexOfObject:selected];
  
  switch(tab) {
    case MPDatabaseSettingsTabAdvanced:
      [self.window makeFirstResponder:self.defaultUsernameTextField];
      break;
      
    case MPDatabaseSettingsTabSecurity:
      break;
      
    case MPDatabaseSettingsTabGeneral:
      [self.window makeFirstResponder:self.databaseNameTextField];
      break;
  }
}

- (void)_updateTrashFolders:(KPKTree *)tree {
  NSMenu *menu = [self _buildTrashTreeMenu:tree];
  self.selectTrashGoupPopUpButton.menu = menu;
}

- (void)_updateTemplateGroup:(KPKTree *)tree {
  NSMenu *menu = [self _buildTemplateTreeMenu:tree];
  self.templateGroupPopUpButton.menu = menu;
}

- (NSMenu *)_buildTrashTreeMenu:(KPKTree *)tree {
  NSMenu *menu = [self _buildTreeMenu:tree preselect:tree.metaData.trashUuid];
  
  NSMenuItem *selectItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"AUTOCREATE_TRASH_FOLDER", @"Menu item for automatic trash creation")
                                                      action:NULL
                                               keyEquivalent:@""];
  selectItem.enabled = YES;
  [menu insertItem:selectItem atIndex:0];
  
  return menu;
}

- (NSMenu *)_buildTemplateTreeMenu:(KPKTree *)tree {
  NSMenu *menu = [self _buildTreeMenu:tree preselect:tree.metaData.entryTemplatesGroupUuid];
  
  NSMenuItem *selectItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"NO_TEMPLATE_GROUP", @"Menu item to reset the template groups")
                                                      action:NULL
                                               keyEquivalent:@""];
  selectItem.enabled = YES;
  [menu insertItem:selectItem atIndex:0];
  
  return menu;
}


- (NSMenu *)_buildTreeMenu:(KPKTree *)tree preselect:(NSUUID *)uuid {
  NSMenu *menu = [[NSMenu alloc] init];
  menu.autoenablesItems = NO;
  for(KPKGroup *group in tree.root.groups) {
    [self _insertMenuItemsForGroup:group atLevel:0 inMenu:menu preselect:uuid];
  }
  return menu;
}

- (void)_insertMenuItemsForGroup:(KPKGroup *)group atLevel:(NSUInteger)level inMenu:(NSMenu *)menu preselect:(NSUUID *)uuid{
  NSMenuItem *groupItem = [[NSMenuItem alloc] init];
  groupItem.image = group.iconImage;
  groupItem.title = group.title;
  groupItem.representedObject = group;
  groupItem.enabled = YES;
  if(uuid && [group.uuid isEqual:uuid]) {
    groupItem.state = NSControlStateValueOn;
  }
  groupItem.indentationLevel = level;
  [menu addItem:groupItem];
  for(KPKGroup *childGroup in group.groups) {
    [self _insertMenuItemsForGroup:childGroup atLevel:level + 1 inMenu:menu preselect:uuid];
  }
}

@end
