//
//  MPEntryInspectorViewController.m
//  MacPass
//
//  Created by Michael Starke on 27.07.13.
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

#import "MPEntryInspectorViewController.h"
#import "MPAttachmentTableDataSource.h"
#import "MPAttachmentTableViewDelegate.h"
#import "MPAutotypeBuilderViewController.h"
#import "MPCustomFieldTableViewDelegate.h"
#import "MPInspectorViewController.h"
#import "MPPasswordCreatorViewController.h"
#import "MPTOTPSetupViewController.h"
#import "MPTOTPViewController.h"
#import "MPTagsTokenFieldDelegate.h"
#import "MPWindowAssociationsTableViewDelegate.h"
#import "MPWindowTitleComboBoxDelegate.h"

#import "MPPrettyPasswordTransformer.h"
#import "NSString+MPPasswordCreation.h"

#import "MPActionHelper.h"
#import "MPAddCustomFieldContextMenuDelegate.h"
#import "MPContextButton.h"
#import "MPDocument.h"
#import "MPIconHelper.h"
#import "MPPasteBoardController.h"
#import "MPSettingsHelper.h"
#import "MPTemporaryFileStorage.h"
#import "MPTemporaryFileStorageCenter.h"
#import "MPValueTransformerHelper.h"

#import "MPArrayController.h"

#import "HNHUi/HNHUi.h"
#import "KeePassKit/KeePassKit.h"

#import "shared_ui.h"
#import "vault_ui.h"

#define ENTRY_STRING(key, english) VAULT_UI_STRING(@"EntryInspectorView", key, english)

typedef NS_ENUM(NSUInteger, MPEntryTab) {
  MPEntryTabGeneral,
  MPEntryTabFiles,
  MPEntryTabAutotype
};

@interface NSObject (MPAppKitPrivateAPI)
- (void)_searchWithGoogleFromMenu:(id)obj;
@end

@interface MPEntryInspectorViewController () {
@private
  NSArrayController *_attachmentsController;
  NSArrayController *_customFieldsController;
  MPArrayController *_windowAssociationsController;
  MPAttachmentTableViewDelegate *_attachmentTableDelegate;
  MPCustomFieldTableViewDelegate *_customFieldTableDelegate;
  MPAttachmentTableDataSource *_attachmentDataSource;
  MPWindowAssociationsTableViewDelegate *_windowAssociationsTableDelegate;
  MPWindowTitleComboBoxDelegate *_windowTitleMenuDelegate;
  MPTagsTokenFieldDelegate *_tagTokenFieldDelegate;
  MPAddCustomFieldContextMenuDelegate *_addCustomFieldContextMenuDelegate;
}

@property (nonatomic, assign) BOOL showPassword;
@property (nonatomic, assign) MPEntryTab activeTab;
@property (nonatomic, readonly) KPKEntry *representedEntry;
@property (strong) MPTOTPViewController *totpViewController;

@property (strong) MPTemporaryFileStorage *quicklookStorage;

@end

@implementation MPEntryInspectorViewController

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
  self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
  if(self) {
    _showPassword = NO;
    _attachmentsController = [[NSArrayController alloc] init];
    _customFieldsController = [[NSArrayController alloc] init];
    _windowAssociationsController = [[MPArrayController alloc] init];
    _attachmentTableDelegate = [[MPAttachmentTableViewDelegate alloc] init];
    _customFieldTableDelegate = [[MPCustomFieldTableViewDelegate alloc] init];
    _attachmentDataSource = [[MPAttachmentTableDataSource alloc] init];
    _windowAssociationsTableDelegate = [[MPWindowAssociationsTableViewDelegate alloc] init];
    _windowTitleMenuDelegate = [[MPWindowTitleComboBoxDelegate alloc] init];
    _tagTokenFieldDelegate = [[MPTagsTokenFieldDelegate alloc] init];
    _addCustomFieldContextMenuDelegate = [[MPAddCustomFieldContextMenuDelegate alloc] init];
    _tagTokenFieldDelegate.viewController = self;
    _attachmentTableDelegate.viewController = self;
    _customFieldTableDelegate.viewController = self;
    _addCustomFieldContextMenuDelegate.viewController = self;

    _activeTab = MPEntryTabGeneral;
  }
  return self;
}

- (KPKEntry *)representedEntry {
  if([self.representedObject isKindOfClass:KPKEntry.class]) {
    return self.representedObject;
  }
  return nil;
}

- (void)setRepresentedObject:(id)representedObject {
  if(self.representedObject) {
    [NSNotificationCenter.defaultCenter removeObserver:self name:KPKWillChangeEntryNotification object:self.representedEntry];
    [NSNotificationCenter.defaultCenter removeObserver:self name:KPKDidChangeEntryNotification object:self.representedEntry];
  }
  super.representedObject = representedObject;

  [self _updateEditors];

  /* only register for a single entry! */
  if(self.representedEntry) {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_willChangeEntry:) name:KPKWillChangeEntryNotification object:self.representedEntry];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didChangeEntry:) name:KPKDidChangeEntryNotification object:self.representedEntry];
  }
}

/*
 * loadView — builds the entry inspector (what MacPass's EntryInspectorView
 * interface file held): a General / Files / Autotype segmented control
 * over a tab view without tabs. The Files tab is built here; the General
 * and Autotype tabs get their scrolling content views (generalView,
 * autotypView) in viewDidLoad.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 273, 493)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  NSSegmentedControl *tab_control = [NSSegmentedControl segmentedControlWithLabels:@[ ENTRY_STRING(@"238.ibShadowedLabels[0]", @"General"),
                                                                                      ENTRY_STRING(@"238.ibShadowedLabels[1]", @"Files"),
                                                                                      ENTRY_STRING(@"238.ibShadowedLabels[2]", @"Autotype") ]
                                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                            target:nil
                                                                            action:NULL];
  tab_control.translatesAutoresizingMaskIntoConstraints = NO;
  tab_control.controlSize = NSControlSizeSmall;
  tab_control.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  tab_control.segmentStyle = NSSegmentStyleRounded;
  [tab_control setTag:1 forSegment:1];
  tab_control.selectedSegment = 0;
  [tab_control setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTabView *tab_view = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 273, 467)];
  tab_view.translatesAutoresizingMaskIntoConstraints = NO;
  tab_view.tabViewType = NSNoTabsNoBorder;
  tab_view.drawsBackground = NO;
  NSArray<NSArray<NSString *> *> *tabs = @[ @[ @"1", ENTRY_STRING(@"110.label", @"General") ],
                                            @[ @"", ENTRY_STRING(@"109.label", @"Attachments") ],
                                            @[ @"", ENTRY_STRING(@"hK7-Dx-yjH.label", @"Autotype") ] ];
  for(NSArray<NSString *> *tab in tabs) {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:tab[0]];
    item.label = tab[1];
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 273, 467)];
    item.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [tab_view addTabViewItem:item];
  }
  [self _build_attachments_tab:[tab_view tabViewItemAtIndex:MPEntryTabFiles].view];

  [view addSubview:tab_control];
  [view addSubview:tab_view];
  [NSLayoutConstraint activateConstraints:@[
    [tab_view.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
    [tab_view.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
    [tab_control.topAnchor constraintEqualToAnchor:view.topAnchor constant:5],
    [view.centerXAnchor constraintEqualToAnchor:tab_control.centerXAnchor],
    [tab_view.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
    [tab_view.topAnchor constraintEqualToAnchor:view.topAnchor constant:26],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:tab_control.trailingAnchor constant:20],
    [tab_control.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
  ]];

  self.view = view;
  self.infoTabControl = tab_control;
  self.tabView = tab_view;
  [self _build_general_view];
  [self _build_autotype_view];
}

/*
 * _build_attachments_tab: — the Files tab: an "Attachments" caption with
 * an add button, over the attachments table (one column, 36-point rows,
 * no header). Its cells are built by MPAttachmentTableViewDelegate.
 *
 * Inputs:
 *   tab_view — the Files tab item's view
 *
 * Output: none; sets attachmentTableView and addAttachmentButton.
 */
- (void)_build_attachments_tab:(NSView *)tab_view {
  NSButton *add_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameAddTemplate], self, @selector(addAttachment:), NSBezelStylePush, NO);
  add_button.focusRingType = NSFocusRingTypeNone;
  [add_button.widthAnchor constraintEqualToConstant:32].active = YES;

  NSTextField *caption = vault_ui_caption(ENTRY_STRING(@"135.title", @"Attachments"));
  [caption setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 231, 394)];
  table.headerView = nil;
  table.allowsExpansionToolTips = YES;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.allowsMultipleSelection = NO;
  table.rowSizeStyle = NSTableViewRowSizeStyleCustom;
  table.rowHeight = 36;
  table.intercellSpacing = NSMakeSize(3, 2);
  NSTableColumn *column = vault_ui_column(@"attachment", nil, 190, 40, 1000);
  [table addTableColumn:column];

  HNHUIScrollView *scroll_view = [[HNHUIScrollView alloc] initWithFrame:NSMakeRect(20, 26, 233, 396)];
  scroll_view.translatesAutoresizingMaskIntoConstraints = NO;
  scroll_view.borderType = NSBezelBorder;
  scroll_view.hasVerticalScroller = YES;
  scroll_view.autohidesScrollers = YES;
  scroll_view.usesPredominantAxisScrolling = NO;
  scroll_view.verticalLineScroll = 38;
  scroll_view.horizontalLineScroll = 38;
  scroll_view.contentView.drawsBackground = NO;
  scroll_view.documentView = table;

  [tab_view addSubview:add_button];
  [tab_view addSubview:caption];
  [tab_view addSubview:scroll_view];
  [NSLayoutConstraint activateConstraints:@[
    [scroll_view.heightAnchor constraintGreaterThanOrEqualToConstant:100],
    [caption.topAnchor constraintEqualToAnchor:tab_view.topAnchor constant:20],
    [caption.leadingAnchor constraintEqualToAnchor:tab_view.leadingAnchor constant:20],
    [scroll_view.leadingAnchor constraintEqualToAnchor:tab_view.leadingAnchor constant:20],
    [tab_view.trailingAnchor constraintEqualToAnchor:scroll_view.trailingAnchor constant:20],
    [scroll_view.topAnchor constraintEqualToAnchor:tab_view.topAnchor constant:45],
    [tab_view.trailingAnchor constraintEqualToAnchor:add_button.trailingAnchor constant:20],
    [add_button.firstBaselineAnchor constraintEqualToAnchor:caption.firstBaselineAnchor],
    [tab_view.bottomAnchor constraintEqualToAnchor:scroll_view.bottomAnchor constant:26],
    [add_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:caption.trailingAnchor constant:8],
  ]];

  self.attachmentTableView = table;
  self.addAttachmentButton = add_button.cell;
}

/*
 * _build_general_view — the General tab's content (generalView): a column
 * of the title, username, password (with show and Generate buttons), URL,
 * expiry and tags; the custom fields table under it, an add-field button,
 * the UUID, and Show Plugin Data. Each custom field row is built by
 * MPCustomFieldTableViewDelegate.
 *
 * Inputs: none
 * Output: none; sets generalView, fieldsStackView, customFieldsTableView
 *         and the general tab's controls.
 */
- (void)_build_general_view {
  HNHUIScrollDocumentViewAdapter *general_view = [[HNHUIScrollDocumentViewAdapter alloc] initWithFrame:NSMakeRect(0, 0, 291, 484)];

  NSTextField *title_caption = vault_ui_caption(ENTRY_STRING(@"71.title", @"Title"));
  HNHUITextField *title_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  title_field.cell.truncatesLastVisibleLine = YES;
  title_field.delegate = self;
  [title_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *username_caption = vault_ui_caption(ENTRY_STRING(@"69.title", @"Username"));
  HNHUITextField *username_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  username_field.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  username_field.cell.truncatesLastVisibleLine = YES;
  username_field.delegate = self;
  [username_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *password_caption = vault_ui_caption(ENTRY_STRING(@"65.title", @"Password"));
  HNHUISecureTextField *password_field = (HNHUISecureTextField *)vault_ui_field([[HNHUISecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  password_field.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  password_field.cell.truncatesLastVisibleLine = YES;
  password_field.contentType = NSTextContentTypeOneTimeCode;
  ((NSTextFieldCell *)password_field.cell).allowedInputSourceLocales = @[ NSAllRomanInputSourcesLocaleIdentifier ];
  password_field.delegate = self;
  [password_field setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [password_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSButton *toggle_password = vault_ui_button(nil, [NSImage imageNamed:NSImageNameQuickLookTemplate], nil, NULL, NSBezelStylePush, YES);
  NSButton *generate_button = [NSButton buttonWithTitle:ENTRY_STRING(@"64.title", @"Generate") target:self action:@selector(showPasswordGenerator:)];
  generate_button.translatesAutoresizingMaskIntoConstraints = NO;
  NSStackView *password_row = [NSStackView stackViewWithViews:@[ password_field, toggle_password, generate_button ]];
  password_row.translatesAutoresizingMaskIntoConstraints = NO;
  password_row.alignment = NSLayoutAttributeCenterY;
  [password_row setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *url_caption = vault_ui_caption(ENTRY_STRING(@"66.title", @"URL"));
  HNHUITextField *url_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  url_field.cell.truncatesLastVisibleLine = YES;
  url_field.delegate = self;

  NSButton *expires_button = [NSButton checkboxWithTitle:ENTRY_STRING(@"78.title", @"Expires") target:self action:@selector(toggleExpire:)];
  expires_button.translatesAutoresizingMaskIntoConstraints = NO;
  expires_button.lineBreakMode = NSLineBreakByTruncatingMiddle;
  expires_button.state = NSControlStateValueOn;
  [expires_button setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [expires_button setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSButton *expire_date_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameActionTemplate], nil, @selector(pickExpiryDate:), NSBezelStylePush, NO);
  NSStackView *expires_row = [NSStackView stackViewWithViews:@[ expires_button, expire_date_button ]];
  expires_row.translatesAutoresizingMaskIntoConstraints = NO;
  expires_row.alignment = NSLayoutAttributeCenterY;
  [expires_row setContentHuggingPriority:NSLayoutPriorityDefaultLow - 2 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *tags_caption = vault_ui_caption(ENTRY_STRING(@"79.title", @"Tags"));
  NSTokenField *tags_field = inspector_tags_field();

  for(NSView *stretching in @[ title_caption, title_field, username_caption, username_field, password_caption, url_caption, tags_caption ]) {
    [stretching setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }
  NSStackView *fields_stack = shared_ui_vstack(@[ title_caption, title_field, username_caption, username_field,
                                                  password_caption, password_row, url_caption, url_field,
                                                  expires_row, tags_caption, tags_field ], 8);

  NSTableView *custom_fields_table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 288, 266)];
  custom_fields_table.translatesAutoresizingMaskIntoConstraints = NO;
  custom_fields_table.headerView = nil;
  custom_fields_table.focusRingType = NSFocusRingTypeNone;
  custom_fields_table.allowsExpansionToolTips = YES;
  custom_fields_table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  custom_fields_table.style = NSTableViewStyleFullWidth;
  custom_fields_table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  custom_fields_table.allowsColumnSelection = YES;
  custom_fields_table.allowsColumnResizing = NO;
  custom_fields_table.allowsMultipleSelection = NO;
  custom_fields_table.rowHeight = 54;
  custom_fields_table.intercellSpacing = NSMakeSize(3, 2);
  NSTableColumn *custom_fields_column = [[NSTableColumn alloc] initWithIdentifier:@"custom_field"];
  custom_fields_column.width = 218;
  custom_fields_column.minWidth = 40;
  custom_fields_column.maxWidth = 1000000;
  custom_fields_column.resizingMask = NSTableColumnAutoresizingMask;
  [custom_fields_table addTableColumn:custom_fields_column];

  MPContextButton *add_custom_field_button = [[MPContextButton alloc] initWithFrame:NSMakeRect(219, 97, 55, 24)];
  add_custom_field_button.translatesAutoresizingMaskIntoConstraints = NO;
  add_custom_field_button.target = self;
  add_custom_field_button.action = @selector(addCustomField:);
  [add_custom_field_button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *uuid_caption = vault_ui_caption(ENTRY_STRING(@"vTq-N1-5oa.title", @"UUID"));
  uuid_caption.selectable = YES;
  uuid_caption.cell.allowsUndo = NO;
  [uuid_caption setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [uuid_caption setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [uuid_caption setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  HNHUITextField *uuid_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  uuid_field.delegate = self;
  [uuid_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSButton *plugin_data_button = [NSButton buttonWithTitle:ENTRY_STRING(@"X9y-K7-lix.title", @"Show Plugin Data") target:nil action:@selector(showPluginData:)];
  plugin_data_button.translatesAutoresizingMaskIntoConstraints = NO;
  plugin_data_button.lineBreakMode = NSLineBreakByTruncatingTail;

  for(NSView *subview in @[ uuid_caption, uuid_field, plugin_data_button, add_custom_field_button, fields_stack, custom_fields_table ]) {
    [general_view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [plugin_data_button.leadingAnchor constraintEqualToAnchor:general_view.leadingAnchor constant:20],
    [uuid_field.leadingAnchor constraintEqualToAnchor:general_view.leadingAnchor constant:20],
    [general_view.trailingAnchor constraintEqualToAnchor:uuid_field.trailingAnchor constant:20],
    [general_view.bottomAnchor constraintEqualToAnchor:plugin_data_button.bottomAnchor constant:20],
    [uuid_field.topAnchor constraintEqualToAnchor:uuid_caption.bottomAnchor constant:8],
    [plugin_data_button.topAnchor constraintEqualToAnchor:uuid_field.bottomAnchor constant:8],
    [general_view.trailingAnchor constraintGreaterThanOrEqualToAnchor:uuid_caption.trailingAnchor constant:20],
    [uuid_caption.topAnchor constraintEqualToAnchor:add_custom_field_button.bottomAnchor constant:8],
    [general_view.trailingAnchor constraintEqualToAnchor:fields_stack.trailingAnchor constant:20],
    [general_view.trailingAnchor constraintEqualToAnchor:add_custom_field_button.trailingAnchor constant:20],
    [general_view.trailingAnchor constraintEqualToAnchor:plugin_data_button.trailingAnchor constant:20],
    [fields_stack.topAnchor constraintEqualToAnchor:general_view.topAnchor constant:20],
    [uuid_caption.leadingAnchor constraintEqualToAnchor:general_view.leadingAnchor constant:20],
    [fields_stack.leadingAnchor constraintEqualToAnchor:general_view.leadingAnchor constant:20],
    [add_custom_field_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:general_view.leadingAnchor constant:20],
    [custom_fields_table.leadingAnchor constraintEqualToAnchor:general_view.leadingAnchor constant:16],
    [general_view.trailingAnchor constraintEqualToAnchor:custom_fields_table.trailingAnchor constant:16],
    [custom_fields_table.topAnchor constraintEqualToAnchor:fields_stack.bottomAnchor constant:8],
    [add_custom_field_button.topAnchor constraintEqualToAnchor:custom_fields_table.bottomAnchor constant:8],
  ]];

  title_field.nextKeyView = username_field;
  username_field.nextKeyView = password_field;
  password_field.nextKeyView = toggle_password;
  toggle_password.nextKeyView = generate_button;
  generate_button.nextKeyView = url_field;
  url_field.nextKeyView = expires_button;
  expires_button.nextKeyView = expire_date_button;
  expire_date_button.nextKeyView = tags_field;
  tags_field.nextKeyView = custom_fields_table;
  custom_fields_table.nextKeyView = add_custom_field_button;
  add_custom_field_button.nextKeyView = plugin_data_button;
  plugin_data_button.nextKeyView = title_field;

  self.generalView = general_view;
  self.fieldsStackView = fields_stack;
  self.titleTextField = title_field;
  self.usernameTextField = username_field;
  self.passwordTextField = password_field;
  self.togglePassword = toggle_password;
  self.generatePasswordButton = generate_button;
  self.URLTextField = url_field;
  self.expiresCheckButton = expires_button;
  self.pickExpireDateButton = expire_date_button;
  self.tagsTokenField = tags_field;
  self.customFieldsTableView = custom_fields_table;
  self.addCustomFieldButton = add_custom_field_button;
  self.uuidTextField = uuid_field;
  self.showCustomDataButton = plugin_data_button;
}

/*
 * _build_autotype_view — the Autotype tab's content (autotypView): the
 * enable and obfuscate checkboxes, the entry's sequence with its builder
 * button, the window associations table with add and remove buttons, and
 * the selected association's window title and sequence.
 *
 * Inputs: none
 * Output: none; sets autotypView and the autotype tab's controls.
 */
- (void)_build_autotype_view {
  HNHUIScrollDocumentViewAdapter *autotype_view = [[HNHUIScrollDocumentViewAdapter alloc] initWithFrame:NSMakeRect(0, 0, 301, 424)];

  NSButton *enable_button = [NSButton checkboxWithTitle:ENTRY_STRING(@"9Nx-mE-DK3.title", @"Enable Autotype") target:nil action:NULL];
  NSButton *obfuscate_button = [NSButton checkboxWithTitle:ENTRY_STRING(@"oNq-kB-3eb.title", @"Obfuscate Autotype") target:nil action:NULL];
  for(NSButton *button in @[ enable_button, obfuscate_button ]) {
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.state = NSControlStateValueOn;
    [button.heightAnchor constraintEqualToConstant:14].active = YES;
  }

  NSTextField *sequence_caption = vault_ui_caption(ENTRY_STRING(@"bQ5-0E-h3O.title", @"Autotype Sequence"));
  HNHUITextField *sequence_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  sequence_field.placeholderString = ENTRY_STRING(@"R2X-Ex-c6q.placeholderString", @"Custom Entry Sequence");
  NSButton *sequence_builder_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameActionTemplate], self, @selector(showAutotypeBuilder:), NSBezelStylePush, NO);

  NSTextField *associations_caption = vault_ui_caption(ENTRY_STRING(@"ned-1Q-FXA.title", @"Window Associations"));

  NSTableView *associations_table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 259, 160)];
  associations_table.headerView = nil;
  associations_table.allowsExpansionToolTips = YES;
  associations_table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  associations_table.usesAlternatingRowBackgroundColors = YES;
  associations_table.allowsColumnReordering = NO;
  associations_table.allowsColumnSelection = YES;
  associations_table.allowsColumnResizing = NO;
  associations_table.allowsMultipleSelection = NO;
  associations_table.rowSizeStyle = NSTableViewRowSizeStyleDefault;
  associations_table.intercellSpacing = NSMakeSize(3, 2);
  [associations_table addTableColumn:vault_ui_column(@"window_association", nil, 218, 40, 1000)];

  NSScrollView *associations_scroll_view = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 137, 261, 162)];
  associations_scroll_view.translatesAutoresizingMaskIntoConstraints = NO;
  associations_scroll_view.borderType = NSBezelBorder;
  associations_scroll_view.hasVerticalScroller = YES;
  associations_scroll_view.autohidesScrollers = YES;
  associations_scroll_view.usesPredominantAxisScrolling = NO;
  associations_scroll_view.verticalLineScroll = 19;
  associations_scroll_view.horizontalLineScroll = 19;
  associations_scroll_view.documentView = associations_table;

  NSButton *add_association_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameAddTemplate], self, @selector(addWindowAssociation:), NSBezelStylePush, NO);
  NSButton *remove_association_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameRemoveTemplate], self, @selector(removeWindowAssociation:), NSBezelStylePush, NO);
  add_association_button.bezelStyle = NSBezelStyleToolbar;
  remove_association_button.bezelStyle = NSBezelStyleToolbar;

  NSTextField *window_title_caption = vault_ui_caption(ENTRY_STRING(@"bkO-Bk-AuX.title", @"Window Title"));
  NSComboBox *window_title_box = [[NSComboBox alloc] initWithFrame:NSMakeRect(19, 59, 265, 23)];
  window_title_box.translatesAutoresizingMaskIntoConstraints = NO;
  window_title_box.completes = NO;
  window_title_box.cell.scrollable = YES;
  window_title_box.cell.sendsActionOnEndEditing = YES;
  [window_title_box setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *window_sequence_caption = vault_ui_caption(ENTRY_STRING(@"RQB-bR-MC0.title", @"Window Sequence"));
  HNHUITextField *window_sequence_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  window_sequence_field.placeholderString = ENTRY_STRING(@"fW9-9p-wwR.placeholderString", @"Custom Window Sequence");
  NSButton *window_sequence_builder_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameActionTemplate], self, @selector(showAutotypeBuilder:), NSBezelStylePush, NO);

  for(NSTextField *caption in @[ sequence_caption, associations_caption, window_title_caption, window_sequence_caption ]) {
    [caption setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }
  for(NSTextField *caption in @[ associations_caption, window_title_caption, window_sequence_caption ]) {
    [caption.heightAnchor constraintEqualToConstant:14].active = YES;
  }

  for(NSView *subview in @[ enable_button, obfuscate_button, sequence_caption, sequence_field, associations_caption,
                            associations_scroll_view, add_association_button, remove_association_button,
                            window_title_caption, window_title_box, window_sequence_caption, window_sequence_field,
                            window_sequence_builder_button, sequence_builder_button ]) {
    [autotype_view addSubview:subview];
  }
  [associations_scroll_view.heightAnchor constraintGreaterThanOrEqualToConstant:160].active = YES;
  [NSLayoutConstraint activateConstraints:@[
    [add_association_button.topAnchor constraintEqualToAnchor:associations_scroll_view.bottomAnchor constant:8],
    [obfuscate_button.topAnchor constraintEqualToAnchor:enable_button.bottomAnchor constant:6],
    [associations_caption.topAnchor constraintEqualToAnchor:sequence_field.bottomAnchor constant:8],
    [sequence_builder_button.centerYAnchor constraintEqualToAnchor:sequence_field.centerYAnchor constant:1],
    [autotype_view.trailingAnchor constraintEqualToAnchor:associations_caption.trailingAnchor constant:20],
    [window_title_box.topAnchor constraintEqualToAnchor:window_title_caption.bottomAnchor constant:8],
    [autotype_view.bottomAnchor constraintEqualToAnchor:window_sequence_field.bottomAnchor constant:10],
    [autotype_view.trailingAnchor constraintEqualToAnchor:add_association_button.trailingAnchor constant:20],
    [associations_scroll_view.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [window_title_caption.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [window_sequence_field.topAnchor constraintEqualToAnchor:window_sequence_caption.bottomAnchor constant:8],
    [sequence_caption.topAnchor constraintEqualToAnchor:obfuscate_button.bottomAnchor constant:8],
    [autotype_view.trailingAnchor constraintEqualToAnchor:obfuscate_button.trailingAnchor constant:20],
    [associations_scroll_view.topAnchor constraintEqualToAnchor:associations_caption.bottomAnchor constant:8],
    [sequence_caption.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [add_association_button.leadingAnchor constraintEqualToAnchor:remove_association_button.trailingAnchor constant:8],
    [obfuscate_button.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [sequence_field.topAnchor constraintEqualToAnchor:sequence_caption.bottomAnchor constant:8],
    [window_sequence_caption.topAnchor constraintEqualToAnchor:window_title_box.bottomAnchor constant:8],
    [remove_association_button.topAnchor constraintEqualToAnchor:associations_scroll_view.bottomAnchor constant:8],
    [window_sequence_caption.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:window_sequence_builder_button.trailingAnchor constant:20],
    [sequence_field.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [window_sequence_builder_button.leadingAnchor constraintEqualToAnchor:window_sequence_field.trailingAnchor constant:8],
    [enable_button.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [window_title_box.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:sequence_builder_button.trailingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:enable_button.trailingAnchor constant:20],
    [enable_button.topAnchor constraintEqualToAnchor:autotype_view.topAnchor constant:10],
    [sequence_builder_button.leadingAnchor constraintEqualToAnchor:sequence_field.trailingAnchor constant:8],
    [autotype_view.trailingAnchor constraintEqualToAnchor:window_title_caption.trailingAnchor constant:20],
    [window_title_caption.topAnchor constraintEqualToAnchor:associations_scroll_view.bottomAnchor constant:34],
    [window_sequence_builder_button.centerYAnchor constraintEqualToAnchor:window_sequence_field.centerYAnchor],
    [autotype_view.trailingAnchor constraintEqualToAnchor:window_title_box.trailingAnchor constant:20],
    [associations_caption.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [window_sequence_field.leadingAnchor constraintEqualToAnchor:autotype_view.leadingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:associations_scroll_view.trailingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:sequence_caption.trailingAnchor constant:20],
    [autotype_view.trailingAnchor constraintEqualToAnchor:window_sequence_caption.trailingAnchor constant:20],
  ]];

  self.autotypView = autotype_view;
  self.enableAutotypeCheckButton = enable_button;
  self.obfuscateAutotypeCheckButton = obfuscate_button;
  self.customEntrySequenceTextField = sequence_field;
  self.showCustomEntrySequenceAutotypeBuilderButton = sequence_builder_button;
  self.windowAssociationsTableView = associations_table;
  self.addWindowAssociationButton = add_association_button;
  self.removeWindowAssociationButton = remove_association_button;
  self.windowTitleComboBox = window_title_box;
  self.associationSequenceTextField = window_sequence_field;
  self.showCustomAssociationSequenceAutotypeBuilderButton = window_sequence_builder_button;
}

- (void)viewDidLoad {

  [self _addScrollViewWithView:self.generalView atTab:MPEntryTabGeneral];
  [self _addScrollViewWithView:self.autotypView atTab:MPEntryTabAutotype];

  [self.infoTabControl bind:NSSelectedIndexBinding toObject:self withKeyPath:NSStringFromSelector(@selector(activeTab)) options:nil];
  [self.tabView bind:NSSelectedIndexBinding toObject:self withKeyPath:NSStringFromSelector(@selector(activeTab)) options:nil];

  self.attachmentTableView.backgroundColor = NSColor.clearColor;
  [self.attachmentTableView bind:NSContentBinding toObject:_attachmentsController withKeyPath:NSStringFromSelector(@selector(arrangedObjects)) options:nil];
  self.attachmentTableView.delegate = _attachmentTableDelegate;
  self.attachmentTableView.dataSource = _attachmentDataSource;
  [self.attachmentTableView registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
  [self.attachmentTableView setDraggingSourceOperationMask:NSDragOperationCopy forLocal:NO];

  self.customFieldsTableView.backgroundColor = NSColor.clearColor;
  self.customFieldsTableView.usesAutomaticRowHeights = YES;
  self.customFieldsTableView.additionalSafeAreaInsets = NSEdgeInsetsZero;
  [self.customFieldsTableView bind:NSContentBinding toObject:_customFieldsController withKeyPath:NSStringFromSelector(@selector(arrangedObjects)) options:nil];
  self.customFieldsTableView.delegate = _customFieldTableDelegate;

  [self.customFieldsTableView sizeLastColumnToFit];

  self.windowAssociationsTableView.backgroundColor = NSColor.clearColor;
  self.windowAssociationsTableView.delegate = _windowAssociationsTableDelegate;
  [self.windowAssociationsTableView bind:NSContentBinding toObject:_windowAssociationsController withKeyPath:NSStringFromSelector(@selector(arrangedObjects)) options:nil];
  [self.windowAssociationsTableView bind:NSSelectionIndexesBinding toObject:_windowAssociationsController withKeyPath:NSSelectionIndexesBinding options:nil];

  self.windowTitleComboBox.delegate = _windowTitleMenuDelegate;

  [self.passwordTextField bind:NSStringFromSelector(@selector(showPassword)) toObject:self withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];
  [self.togglePassword bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];

  self.tagsTokenField.delegate = _tagTokenFieldDelegate;

  [self _setupAttributeEditors];
  [self _updateEditors];

  [self _setupCustomFieldsButton];
  [self _setupViewBindings];
}

- (void)registerNotificationsForDocument:(MPDocument *)document {
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(_didAddEntry:)
                                               name:MPDocumentDidAddEntryNotification
                                             object:document];
  _windowAssociationsController.observer = document;
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(_didChangeCurrentItem:)
                                             name:MPDocumentCurrentItemChangedNotification
                                           object:document];
}

#pragma mark -
#pragma mark Actions

- (void)addCustomField:(id)sender {
  [self.observer willChangeModelProperty];
  [self.windowController.document createCustomAttribute:self.representedObject];
  [self.observer didChangeModelProperty];
}
- (void)removeCustomField:(id)sender {
  NSInteger rowIndex = [self.customFieldsTableView rowForView:sender];
  NSAssert(rowIndex >= 0 && (NSUInteger)rowIndex < self.representedEntry.customAttributes.count, @"Invalid custom attribute index.");
  KPKAttribute *attribute = self.representedEntry.customAttributes[rowIndex];
  [self.observer willChangeModelProperty];
  [self.representedEntry removeCustomAttribute:attribute];
  [self.observer didChangeModelProperty];
}

- (void)saveAttachment:(id)sender {
  NSInteger row = self.attachmentTableView.selectedRow;
  if(row < 0) {
    return; // No selection
  }
  KPKBinary *binary = self.representedEntry.binaries[row];
  NSSavePanel *savePanel = [NSSavePanel savePanel];
  savePanel.canCreateDirectories = YES;
  savePanel.nameFieldStringValue = binary.name;

  [savePanel beginSheetModalForWindow:self.windowController.window
                    completionHandler:^(NSInteger result) {
                      if(result == NSModalResponseOK) {
                        NSError *error;
                        BOOL sucess = [binary saveToLocation:savePanel.URL error:&error];
                        if(!sucess && error) {
                          [NSApp presentError:error];
                        }
                      }
                    }];
}

- (void)addAttachment:(id)sender {
  NSOpenPanel *openPanel = [NSOpenPanel openPanel];
  openPanel.canChooseDirectories = NO;
  openPanel.canChooseFiles = YES;
  openPanel.allowsMultipleSelection = YES;
  openPanel.prompt = NSLocalizedString(@"OPEN_BUTTON_ADD_ATTACHMENT_OPEN_PANEL", "Open button in the open panel to add attachments to an entry");
  openPanel.message = NSLocalizedString(@"MESSAGE_ADD_ATTACHMENT_OPEN_PANEL", "Message in the open panel to add attachments to an entry");
  [openPanel beginSheetModalForWindow:self.windowController.window
                    completionHandler:^(NSInteger result) {
                      if(result == NSModalResponseOK) {
                        for(NSURL *attachmentURL in openPanel.URLs) {
                          KPKBinary *binary = [[KPKBinary alloc] initWithContentsOfURL:attachmentURL];
                          [self.observer willChangeModelProperty];
                          [self.representedEntry addBinary:binary];
                          [self.observer didChangeModelProperty];
                        }
                      }
                    }];
}

- (void)removeAttachment:(id)sender {
  NSInteger row = self.attachmentTableView.selectedRow;
  if(row < 0) {
    return; // no selection
  }
  KPKBinary *binary = self.representedEntry.binaries[row];
  [self.observer willChangeModelProperty];
  [self.representedEntry removeBinary:binary];
  [self.observer didChangeModelProperty];
}

- (void)addWindowAssociation:(id)sender {
  KPKWindowAssociation *associtation = [[KPKWindowAssociation alloc] initWithWindowTitle:NSLocalizedString(@"DEFAULT_WINDOW_TITLE", "Default window title for a new window association") keystrokeSequence:nil];
  [self.observer willChangeModelProperty];
  [self.representedEntry.autotype addAssociation:associtation];
  [self.observer didChangeModelProperty];
}

- (void)removeWindowAssociation:(id)sender {
  NSInteger row = self.windowAssociationsTableView.selectedRow;
  if(row > -1 && (NSUInteger)row < self.representedEntry.autotype.associations.count) {
    [self.observer willChangeModelProperty];
    KPKWindowAssociation *association = self.representedEntry.autotype.associations[row];
    if(association) {
      [self.representedEntry.autotype removeAssociation:association];
    }
    [self.observer didChangeModelProperty];
  }
}

- (void)toggleQuicklookPreview:(id)sender {
  if([QLPreviewPanel sharedPreviewPanelExists] && [[QLPreviewPanel sharedPreviewPanel] isVisible]) {
    QLPreviewPanel *panel = [QLPreviewPanel sharedPreviewPanel];
    if([self acceptsPreviewPanelControl:nil]) {
      [self _updatePreviewItemForPanel:panel];
      [panel reloadData];
    } else {
      [panel orderOut:sender];
    }
  } else {
    [[QLPreviewPanel sharedPreviewPanel] makeKeyAndOrderFront:sender];
  }
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
  switch([MPActionHelper typeForAction:menuItem.action]) {
    case MPActionToggleQuicklook: {
      BOOL enabled = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyEnableQuicklookPreview];
      return enabled ? [self acceptsPreviewPanelControl:nil] : NO;
      case MPActionRemoveAttachment:
        return !self.representedEntry.isHistory;
    }
    default:
      return YES;
  }
}
#pragma mark -
#pragma mark QLPreviewPanelDelegate

- (BOOL)acceptsPreviewPanelControl:(QLPreviewPanel *)panel {
  if(self.activeTab == MPEntryTabFiles) {
    return (self.attachmentTableView.selectedRow != -1);
  }
  return NO;
}

- (void)beginPreviewPanelControl:(QLPreviewPanel *)panel {
  [self _updatePreviewItemForPanel:panel];
}

- (void)endPreviewPanelControl:(QLPreviewPanel *)panel {
  MPTemporaryFileStorage *storage = (MPTemporaryFileStorage *)panel.dataSource;
  [MPTemporaryFileStorageCenter.defaultCenter unregisterStorage:storage];
}

- (void)_updatePreviewItemForPanel:(QLPreviewPanel *)panel {
  NSInteger row = self.attachmentTableView.selectedRow;
  NSAssert(row > -1, @"Row needs to be selected");
  KPKBinary *binary = self.representedEntry.binaries[row];
  MPTemporaryFileStorage *oldStorage = (MPTemporaryFileStorage *)panel.dataSource;
  [MPTemporaryFileStorageCenter.defaultCenter unregisterStorage:oldStorage];
  panel.dataSource = [MPTemporaryFileStorageCenter.defaultCenter storageForBinary:binary];
}

#pragma mark -
#pragma mark Popovers

/*
 * showAutotypeBuilder: — show the Autotype builder in a popover for the
 * sequence field beside the clicked builder button: the window
 * association's sequence for that button, the entry's otherwise. The
 * button is disabled while the builder is open (-dismissViewController:
 * enables it again).
 *
 * Inputs:
 *   sender — the builder button, or a menu item whose representedObject is
 *            the view to show the popover at
 *
 * Output: none
 */
- (IBAction)showAutotypeBuilder:(id)sender {
  NSView *location;
  if([sender isKindOfClass:NSButton.class]) {
    location = sender;
    [sender setEnabled:NO];
  }
  if([sender isKindOfClass:NSMenuItem.class]) {
    location = [sender representedObject];
  }
  MPAutotypeBuilderViewController *autotypeBuilder = [[MPAutotypeBuilderViewController alloc] init];
  autotypeBuilder.representedObject = self.representedObject;
  autotypeBuilder.sequenceField = (location == self.showCustomAssociationSequenceAutotypeBuilderButton)
    ? self.associationSequenceTextField
    : self.customEntrySequenceTextField;
  [self _showPopopver:autotypeBuilder atView:location onEdge:NSMinYEdge];
}

- (IBAction)showPasswordGenerator:(id)sender {
  self.generatePasswordButton.enabled = NO;
  MPPasswordCreatorViewController *viewController = [[MPPasswordCreatorViewController alloc] init];
  viewController.allowsEntryDefaults = YES;
  viewController.representedObject = self.representedObject;
  viewController.observer = self.windowController.document;
  [self _showPopopver:viewController atView:sender onEdge:NSMinYEdge];
}

- (IBAction)showOTPSetup:(id)sender {
  NSView *location;
  if([sender isKindOfClass:NSView.class]) {
    location = sender;
  }
  if([sender isKindOfClass:NSMenuItem.class]) {
    if([[sender representedObject] isKindOfClass:NSView.class]) {
      location = [sender representedObject];
    }
  }
  MPTOTPSetupViewController *vc = [[MPTOTPSetupViewController alloc] init];
  vc.representedObject = self.representedObject;

  [self _showPopopver:vc atView:location onEdge:NSMinYEdge];
}

- (void)dismissViewController:(NSViewController *)viewController {
  if([viewController isKindOfClass:MPAutotypeBuilderViewController.class]) {
    self.showCustomAssociationSequenceAutotypeBuilderButton.enabled = YES;
    self.showCustomEntrySequenceAutotypeBuilderButton.enabled = YES;
  } else if([viewController isKindOfClass:MPPasswordCreatorViewController.class]) {
    self.generatePasswordButton.enabled = YES;
  }
  [super dismissViewController:viewController];
}

- (void)_showPopopver:(NSViewController *)viewController atView:(NSView *)view onEdge:(NSRectEdge)edge {
  if([self.presentedViewControllers containsObject:viewController]) {
    return;
  }
  [self presentViewController:viewController asPopoverRelativeToRect:NSZeroRect ofView:view preferredEdge:edge behavior:NSPopoverBehaviorSemitransient];
}

#pragma mark -
#pragma mark UI Setup
- (void)_addScrollViewWithView:(NSView *)view atTab:(MPEntryTab)tab {
  /* ScrollView setup for the General Tab */

  HNHUIScrollView *scrollView = [[HNHUIScrollView alloc] init];
  scrollView.actAsFlipped = NO;
  scrollView.showBottomShadow = NO;
  scrollView.hasVerticalScroller = YES;
  scrollView.drawsBackground = NO;
  scrollView.translatesAutoresizingMaskIntoConstraints = NO;
  NSView *clipView = scrollView.contentView;

  NSTabViewItem *tabViewItem = [self.tabView tabViewItemAtIndex:tab];
  NSView *tabView = tabViewItem.view;
  /* Never turn translatesAutoresizingMaskIntoConstraints off on a tab view
     item's view: the tab view sizes it by its autoresizing mask. */
  scrollView.documentView = view;
  [tabView addSubview:scrollView];
  tabViewItem.initialFirstResponder = scrollView;

  NSDictionary *views = NSDictionaryOfVariableBindings(view, scrollView);
  [scrollView.superview addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[scrollView]|"
                                                                               options:0
                                                                               metrics:nil
                                                                                 views:views]];
  [scrollView.superview addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[scrollView]|"
                                                                               options:0
                                                                               metrics:nil
                                                                                 views:views]];
  [clipView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[view]|"
                                                                   options:0
                                                                   metrics:nil
                                                                     views:views]];
  [clipView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[view]"
                                                                   options:0
                                                                   metrics:nil
                                                                     views:views]];

  [self.view layoutSubtreeIfNeeded];
}

#pragma mark -
#pragma mark Entry Selection
- (void)_updateEntryValues {
  // TODO implement binding less model update
}

- (void)_setupViewBindings {
  /* Disable for history view */
  NSArray *inputs = @[ self.titleTextField,
                       self.passwordTextField,
                       self.usernameTextField,
                       self.URLTextField,
                       self.expiresCheckButton,
                       self.tagsTokenField,
                       self.generatePasswordButton,
                       self.addAttachmentButton,
                       self.addCustomFieldButton,
                       self.addWindowAssociationButton,
                       self.removeWindowAssociationButton,
                       self.enableAutotypeCheckButton,
                       self.obfuscateAutotypeCheckButton,
                       self.customEntrySequenceTextField,
                       self.windowTitleComboBox,
                       self.associationSequenceTextField ];

  for(NSControl *control in inputs) {
    [control bind:NSEnabledBinding
           toObject:self
        withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(isHistory))]
            options:@{NSConditionallySetsEditableBindingOption : @NO, NSValueTransformerNameBindingOption : NSNegateBooleanTransformerName}];
  }

  /* general */
  NSDictionary *nullPlaceholderBindingOptionsDict = @{NSNullPlaceholderBindingOption : NSLocalizedString(@"NONE", "Placeholder text for input fields if no entry or group is selected")};
  NSDictionary *prettyPasswordBindingOptionsDict = @{NSNullPlaceholderBindingOption : nullPlaceholderBindingOptionsDict[NSNullPlaceholderBindingOption], NSValueTransformerNameBindingOption : MPPrettyPasswordTransformerName};

  [self.titleTextField bind:NSValueBinding
                   toObject:self
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(title))]
                    options:nullPlaceholderBindingOptionsDict];
  [self.passwordTextField bind:NSValueBinding
                      toObject:self
                   withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(password))]
                       options:prettyPasswordBindingOptionsDict];

  [self.usernameTextField bind:NSValueBinding
                      toObject:self
                   withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(username))]
                       options:nullPlaceholderBindingOptionsDict];

  [self.URLTextField bind:NSValueBinding
                 toObject:self
              withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(url))]
                  options:nullPlaceholderBindingOptionsDict];

  [self.expiresCheckButton bind:NSTitleBinding
                       toObject:self
                    withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(timeInfo)), NSStringFromSelector(@selector(expirationDate))]
                        options:@{NSValueTransformerNameBindingOption : MPExpiryDateValueTransformerName}];

  [self.expiresCheckButton bind:NSValueBinding
                       toObject:self
                    withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(timeInfo)), NSStringFromSelector(@selector(expires))]
                        options:nil];

  [self.tagsTokenField bind:NSValueBinding
                   toObject:self
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(tags))]
                    options:nullPlaceholderBindingOptionsDict];

  [self.uuidTextField bind:NSValueBinding
                  toObject:self
               withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(uuid)), NSStringFromSelector(@selector(UUIDString))]
                   options:@{NSConditionallySetsEditableBindingOption : @NO}];
  self.uuidTextField.editable = NO;

  /* Attachments */
  [_attachmentsController bind:NSContentArrayBinding
                      toObject:self
                   withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(binaries))]
                       options:nil];

  /* CustomField */
  [_customFieldsController bind:NSContentArrayBinding
                       toObject:self
                    withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(customAttributes))]
                        options:nil];

  /* Autotype */
  [self.enableAutotypeCheckButton bind:NSValueBinding
                              toObject:self
                           withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(autotype)), NSStringFromSelector(@selector(enabled))]
                               options:nil];
  [self.obfuscateAutotypeCheckButton bind:NSValueBinding
                                 toObject:self
                              withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(autotype)), NSStringFromSelector(@selector(obfuscateDataTransfer))]
                                  options:nil];

  /* Use enabled2 since NSEnabledBinding is already bound! */
  [self.customEntrySequenceTextField bind:@"enabled2"
                                 toObject:self
                              withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(autotype)), NSStringFromSelector(@selector(enabled))]
                                  options:nil];

  [self.customEntrySequenceTextField bind:NSValueBinding
                                 toObject:self
                              withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(autotype)), NSStringFromSelector(@selector(defaultKeystrokeSequence))]
                                  options:@{NSValidatesImmediatelyBindingOption : @YES}];
  [_windowAssociationsController bind:NSContentArrayBinding
                             toObject:self
                          withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(autotype)), NSStringFromSelector(@selector(associations))]
                              options:@{NSSelectsAllWhenSettingContentBindingOption : @NO}];
  [self.windowTitleComboBox setStringValue:@""];
  [self.windowTitleComboBox bind:NSValueBinding
                        toObject:_windowAssociationsController
                     withKeyPath:[NSString stringWithFormat:@"selection.%@", NSStringFromSelector(@selector(windowTitle))]
                         options:nil];

  [self.associationSequenceTextField bind:NSValueBinding
                                 toObject:_windowAssociationsController
                              withKeyPath:[NSString stringWithFormat:@"selection.%@", NSStringFromSelector(@selector(keystrokeSequence))]
                                  options:nil];
}

- (void)_setupCustomFieldsButton {
  /* FIXME: this is a bug in MPContextButton preventing the image set in IB to be used */
  [self.addCustomFieldButton setImage:[NSImage imageNamed:NSImageNameAddTemplate]];
  NSMenu *customFieldMenu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"ADD_CUSTOM_FIELD_CONTEXT_MENU", @"Menu displayed for adding special custom keys")];
  customFieldMenu.delegate = _addCustomFieldContextMenuDelegate;
  self.addCustomFieldButton.contextMenu = customFieldMenu;
}

- (void)_setupAttributeEditors {
  self.totpViewController = [[MPTOTPViewController alloc] init];

  NSInteger urlindex = [self.fieldsStackView.arrangedSubviews indexOfObject:self.URLTextField];
  NSAssert(urlindex != NSNotFound, @"Missing reference view. This should not happen!");
  [self addChildViewController:self.totpViewController];
  [self.fieldsStackView insertArrangedSubview:self.totpViewController.view atIndex:urlindex - 1];
}

- (void)_updateEditors {
  self.totpViewController.representedObject = self.representedObject;
}

#pragma mark -
#pragma mark HNHUITextFieldDelegate
- (BOOL)textField:(NSTextField *)textField allowServicesForTextView:(NSTextView *)textView {
  /* disallow servies for password fields */
  if(textField == self.passwordTextField) {
    return NO;
  }
  NSInteger index = MPCustomFieldIndexFromTag(textField.tag);
  if(index > -1) {
    KPKAttribute *attribute = _customFieldsController.arrangedObjects[index];
    return !attribute.protect;
  }
  return YES;
}

- (NSMenu *)textField:(NSTextField *)textField textView:(NSTextView *)view menu:(NSMenu *)menu {
  for(NSMenuItem *item in menu.itemArray) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
    if(item.action == @selector(_searchWithGoogleFromMenu:) || item.action == @selector(submenuAction:)) {
      [menu removeItem:item];
    }
#pragma clang diagnostic pop
  }
  return menu;
}

- (BOOL)textField:(NSTextField *)textField textView:(NSTextView *)textView performAction:(SEL)action {
  if(action == @selector(copy:)) {
    MPPasteboardOverlayInfoType info = MPPasteboardOverlayInfoCustom;
    NSMutableString *selectedValue = [[NSMutableString alloc] init];
    for(NSValue *rangeValue in textView.selectedRanges) {
      [selectedValue appendString:[textView.string substringWithRange:rangeValue.rangeValue]];
    }
    NSString *name = @"";
    if(selectedValue.length == 0) {
      return YES;
    }
    if(textField == self.usernameTextField) {
      info = MPPasteboardOverlayInfoUsername;
    } else if(textField == self.passwordTextField) {
      info = MPPasteboardOverlayInfoPassword;
    } else if(textField == self.URLTextField) {
      info = MPPasteboardOverlayInfoURL;
    } else if(textField == self.uuidTextField) {
      name = NSLocalizedString(@"UUID", "Displayed name when uuid field was copied");
    } else if(textField == self.titleTextField) {
      name = NSLocalizedString(@"TITLE", "Displayed name when title field was copied");
    } else {
      NSInteger index = MPCustomFieldIndexFromTag(textField.tag);
      if(index > -1) {
        name = [_customFieldsController.arrangedObjects[index] key];
      }
    }
    [MPPasteBoardController.defaultController copyObject:selectedValue overlayInfo:info name:name atView:self.view];
    return NO;
  }
  return YES;
}

- (IBAction)toggleExpire:(NSButton *)sender {
  if([sender state] == NSControlStateValueOn && [self.representedEntry.timeInfo.expirationDate isEqualToDate:NSDate.distantFuture]) {
    [NSApp sendAction:self.pickExpireDateButton.action to:nil from:self.pickExpireDateButton];
  }
}

#pragma mark -
#pragma mark MPDocument Notifications

- (void)_didAddEntry:(NSNotification *)notification {
  [self.tabView selectTabViewItemAtIndex:MPEntryTabGeneral];
  [self.titleTextField becomeFirstResponder];
}

- (void)_didChangeCurrentItem:(NSNotification *)notificiation {
  self.showPassword = NO;
}

#pragma mark -
#pragma mark KPKEntry Notifications

- (void)_willChangeEntry:(NSNotification *)notification {
  NSLog(@"willChangeEntry");
}

- (void)_didChangeEntry:(NSNotification *)notification {
  if(notification.object != self.representedObject) {
    NSLog(@"Skipping: didChangeEntry:%@, we do not need this change!", notification.object);
    return;
  }
  NSLog(@"didChangeEntry:%@", notification.object);
  [self _updateEntryValues];
}

- (void)_didChangeAttribute:(NSNotification *)notification {
}

@end
