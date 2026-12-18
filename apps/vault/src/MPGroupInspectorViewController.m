//
//  MPGroupInspectorViewController.m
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

#import "MPGroupInspectorViewController.h"
#import "MPDocument.h"
#import "MPInspectorViewController.h"
#import "MPPasteBoardController.h"
#import "MPValueTransformerHelper.h"

#import "KeePassKit/KeePassKit.h"

#import "HNHUi/HNHUi.h"

#import "shared_ui.h"
#import "vault_ui.h"

#define GROUP_STRING(key, english) VAULT_UI_STRING(@"GroupInspectorView", key, english)

@interface MPGroupInspectorViewController ()
@property (strong) NSPopover *popover;
@property BOOL focusTitleOnceViewAppears;
@end

@implementation MPGroupInspectorViewController

- (void)registerNotificationsForDocument:(MPDocument *)document {
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(_didAddGroup:)
                                             name:MPDocumentDidAddGroupNotification
                                           object:document];
}

- (void)viewDidAppear {
  if(self.focusTitleOnceViewAppears) {
    self.focusTitleOnceViewAppears = false;
    [self.titleTextField becomeFirstResponder];
  }
}

/*
 * loadView — builds the group inspector (what MacPass's GroupInspectorView
 * interface file held): a scroll view whose document is a column of the
 * group's name, expiry, search and autotype settings, autotype sequence,
 * tags and a Show Plugin Data button. The popup menus and the bindings to
 * the group follow.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  HNHUIScrollView *scroll_view = [[HNHUIScrollView alloc] initWithFrame:NSMakeRect(0, 0, 291, 462)];
  scroll_view.translatesAutoresizingMaskIntoConstraints = NO;
  scroll_view.borderType = NSNoBorder;
  scroll_view.hasHorizontalScroller = NO;
  scroll_view.hasVerticalScroller = NO;
  scroll_view.usesPredominantAxisScrolling = NO;
  scroll_view.verticalLineScroll = 10;
  scroll_view.verticalPageScroll = 10;
  scroll_view.horizontalLineScroll = 10;
  scroll_view.horizontalPageScroll = 10;

  HNHUIScrollDocumentViewAdapter *content_view = [[HNHUIScrollDocumentViewAdapter alloc] initWithFrame:NSMakeRect(0, 65, 291, 397)];

  NSTextField *name_caption = vault_ui_caption(GROUP_STRING(@"25.title", @"Name"));
  HNHUITextField *title_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  title_field.lineBreakMode = NSLineBreakByTruncatingTail;
  title_field.cell.scrollable = NO;
  title_field.cell.truncatesLastVisibleLine = YES;

  NSButton *expires_button = [NSButton checkboxWithTitle:GROUP_STRING(@"32.title", @"Expires") target:self action:@selector(toggleExpire:)];
  expires_button.translatesAutoresizingMaskIntoConstraints = NO;
  expires_button.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [expires_button setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [expires_button setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSButton *expire_date_button = vault_ui_button(nil, [NSImage imageNamed:NSImageNameActionTemplate], nil, @selector(pickExpiryDate:), NSBezelStylePush, NO);
  expire_date_button.bezelStyle = NSBezelStyleToolbar;
  expire_date_button.focusRingType = NSFocusRingTypeExterior;
  [expire_date_button.widthAnchor constraintEqualToConstant:32].active = YES;

  NSStackView *expires_row = [NSStackView stackViewWithViews:@[ expires_button, expire_date_button ]];
  expires_row.translatesAutoresizingMaskIntoConstraints = NO;
  expires_row.alignment = NSLayoutAttributeTop;

  NSTextField *search_caption = vault_ui_caption(GROUP_STRING(@"265.title", @"Search"));
  NSPopUpButton *search_popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 258, 25) pullsDown:NO];
  NSTextField *autotype_caption = vault_ui_caption(GROUP_STRING(@"277.title", @"Autotype"));
  NSPopUpButton *autotype_popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 258, 25) pullsDown:NO];
  for(NSPopUpButton *popup in @[ search_popup, autotype_popup ]) {
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    popup.font = [NSFont menuFontOfSize:0];
    [popup setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [popup setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }

  NSTextField *sequence_caption = vault_ui_caption(GROUP_STRING(@"6FG-UZ-Adh.title", @"Autotype Sequence"));
  HNHUITextField *sequence_field = (HNHUITextField *)vault_ui_field([[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)], YES);
  NSTextField *tags_caption = vault_ui_caption(GROUP_STRING(@"Rbf-K0-kWx.title", @"Tags"));
  NSTokenField *tags_field = inspector_tags_field();

  NSButton *plugin_data_button = [NSButton buttonWithTitle:GROUP_STRING(@"qGr-oT-WjP.title", @"Show Plugin Data") target:nil action:@selector(showPluginData:)];
  plugin_data_button.translatesAutoresizingMaskIntoConstraints = NO;
  plugin_data_button.lineBreakMode = NSLineBreakByTruncatingTail;

  for(NSView *stretching in @[ name_caption, title_field, search_caption, autotype_caption, sequence_caption, sequence_field, tags_caption, plugin_data_button ]) {
    [stretching setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  }
  [title_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSStackView *stack = shared_ui_vstack(@[ name_caption, title_field, expires_row, search_caption, search_popup,
                                           autotype_caption, autotype_popup, sequence_caption, sequence_field,
                                           tags_caption, tags_field, plugin_data_button ], 8);
  [content_view addSubview:stack];
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:content_view.topAnchor constant:20],
    [content_view.bottomAnchor constraintEqualToAnchor:stack.bottomAnchor constant:20],
    [content_view.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:20],
    [stack.leadingAnchor constraintEqualToAnchor:content_view.leadingAnchor constant:20],
  ]];

  NSClipView *clip_view = scroll_view.contentView;
  scroll_view.documentView = content_view;
  [NSLayoutConstraint activateConstraints:@[
    [content_view.topAnchor constraintEqualToAnchor:clip_view.topAnchor],
    [clip_view.trailingAnchor constraintEqualToAnchor:content_view.trailingAnchor],
    [content_view.leadingAnchor constraintEqualToAnchor:clip_view.leadingAnchor],
  ]];

  title_field.nextKeyView = expires_button;
  expires_button.nextKeyView = expire_date_button;
  expire_date_button.nextKeyView = search_popup;
  search_popup.nextKeyView = autotype_popup;
  autotype_popup.nextKeyView = sequence_field;
  sequence_field.nextKeyView = plugin_data_button;
  plugin_data_button.nextKeyView = title_field;

  self.view = scroll_view;
  self.contentView = content_view;
  self.titleTextField = title_field;
  self.expiresCheckButton = expires_button;
  self.expireDateSelectButton = expire_date_button;
  self.searchPopupButton = search_popup;
  self.autotypePopupButton = autotype_popup;
  self.autotypeSequenceTextField = sequence_field;
  self.tagsTokenField = tags_field;

  scroll_view.actAsFlipped = NO;
  scroll_view.showBottomShadow = NO;
  scroll_view.hasVerticalRuler = YES;
  scroll_view.drawsBackground = NO;

  NSMenu *autotypeMenu = self.autotypePopupButton.menu;
  NSMenuItem *inheritAutotype = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"AUTOTYPE_INHERIT", "Inherit autotype settings menu item") action:NULL keyEquivalent:@""];
  inheritAutotype.tag = KPKInherit;
  NSMenuItem *enableAutotype = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"AUTOTYPE_YES", "Enable autotype menu item") action:NULL keyEquivalent:@""];
  enableAutotype.tag = KPKInheritYES;
  NSMenuItem *disableAutotype = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"AUTOTYPE_NO", "Disable autotype menu item") action:NULL keyEquivalent:@""];
  disableAutotype.tag = KPKInheritNO;
  
  [autotypeMenu addItem:inheritAutotype];
  [autotypeMenu addItem:enableAutotype];
  [autotypeMenu addItem:disableAutotype];
  
  NSMenu *searchMenu = self.searchPopupButton.menu;
  NSMenuItem *inheritSearch = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"SEARCH_INHERIT", "Inherit search settings menu item") action:NULL keyEquivalent:@""];
  inheritSearch.tag = KPKInherit;
  NSMenuItem *includeInSearch = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"SEARCH_YES", "Enable search menu item") action:NULL keyEquivalent:@""];
  includeInSearch.tag = KPKInheritYES;
  NSMenuItem *excludeFromSearch = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"SEARCH_NO", "Disable search menu item") action:NULL keyEquivalent:@""];
  excludeFromSearch.tag = KPKInheritNO;
  
  [searchMenu addItem:inheritSearch];
  [searchMenu addItem:includeInSearch];
  [searchMenu addItem:excludeFromSearch];
  
  [self _establishBindings];
}

- (void)_establishBindings {
  NSDictionary *nullPlaceholderOptionsDict = @ {NSNullPlaceholderBindingOption: NSLocalizedString(@"NONE", @"Null placeholder for item input field") };
  [self.titleTextField bind:NSValueBinding
                   toObject:self
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(title))]
                    options:nullPlaceholderOptionsDict];
  [self.expiresCheckButton bind:NSValueBinding
                       toObject:self
                    withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(timeInfo)), NSStringFromSelector(@selector(expires))]
                        options:nil];
  [self.expiresCheckButton bind:NSTitleBinding
                       toObject:self
                    withKeyPath:[NSString stringWithFormat:@"%@.%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(timeInfo)), NSStringFromSelector(@selector(expirationDate))]
                        options:@{ NSValueTransformerNameBindingOption:MPExpiryDateValueTransformerName }];
  [self.autotypePopupButton bind:NSSelectedTagBinding
                        toObject:self
                     withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(isAutoTypeEnabled))]
                         options:nil];
  [self.autotypeSequenceTextField bind:NSValueBinding
                              toObject:self
                           withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(defaultAutoTypeSequence))]
                               options:nullPlaceholderOptionsDict];
  [self.searchPopupButton bind:NSSelectedTagBinding
                      toObject:self
                   withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(isSearchEnabled))]
                       options:nil];
  [self.tagsTokenField bind:NSValueBinding
                   toObject:self
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(representedObject)), NSStringFromSelector(@selector(tags))]
                    options:nullPlaceholderOptionsDict];
}
- (IBAction)toggleExpire:(NSButton*)sender {
  KPKGroup *group = self.representedObject;
  if(sender.state == NSControlStateValueOn && [group.timeInfo.expirationDate isEqualToDate:NSDate.distantFuture]) {
    [NSApp sendAction:self.expireDateSelectButton.action to:nil from:self.expireDateSelectButton];
  }
}

#pragma mark - MPDocument Notifications
- (void)_didAddGroup:(NSNotification *)notification {
  if(!self.titleTextField.window) {
    self.focusTitleOnceViewAppears = true;
  }
  else {
    [self.titleTextField becomeFirstResponder];
  }
}

@end
