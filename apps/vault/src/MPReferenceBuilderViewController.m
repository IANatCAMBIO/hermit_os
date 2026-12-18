//
//  MPReferenceBuilderViewController.m
//  MacPass
//
//  Created by Michael Starke on 05/12/14.
//  Copyright (c) 2014 HicknHack Software GmbH. All rights reserved.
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

#import "MPReferenceBuilderViewController.h"
#import "vault_ui.h"

#import <HNHUi/HNHUi.h>

#import "KeePassKit/KeePassKit.h"

#define REFERENCE_STRING(key, english) VAULT_UI_STRING(@"ReferenceBuilderView", key, english)

@interface MPReferenceBuilderViewController ()

@property (nonatomic, copy) NSString *searchString;

@end

@implementation MPReferenceBuilderViewController

/*
 * small_caption — a small grey caption above a control, as MacPass's
 * interface files drew them (small system font, disabled text colour).
 *
 * Inputs:
 *   text — the caption
 *
 * Output: the label, laid out by Auto Layout.
 */
static NSTextField *
small_caption(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.controlSize = NSControlSizeSmall;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  label.textColor = NSColor.disabledControlTextColor;
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * attribute_popup — a toolbar-style pop-up button for choosing an entry
 * attribute; its menu is set in -viewDidLoad.
 *
 * Inputs:
 *   target — the object the action goes to
 *   action — sent when the choice changes
 *
 * Output: the pop-up button, laid out by Auto Layout.
 */
static NSPopUpButton *
attribute_popup(id target, SEL action)
{
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 96, 25) pullsDown:NO];
  popup.bezelStyle = NSBezelStyleToolbar;
  popup.font = [NSFont menuFontOfSize:0];
  popup.target = target;
  popup.action = action;
  popup.translatesAutoresizingMaskIntoConstraints = NO;
  [popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return popup;
}

/*
 * loadView — builds what MacPass's ReferenceBuilderView interface file
 * held: under Reference and Key captions, the pop-ups for the value to get
 * and the attribute to search; under Match, the search string field; under
 * Reference String, the built reference; and Use at the bottom right
 * (unconnected, as it was in MacPass).
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 219, 209)];

  NSTextField *reference_caption = small_caption(REFERENCE_STRING(@"r1V-VE-ngy.title", @"Reference"));
  NSTextField *key_caption = small_caption(REFERENCE_STRING(@"K1t-OZ-ACe.title", @"Key"));
  NSTextField *match_caption = small_caption(REFERENCE_STRING(@"9ce-da-syF.title", @"Match"));
  NSTextField *string_caption = small_caption(REFERENCE_STRING(@"gik-Ha-hRd.title", @"Reference String"));

  NSPopUpButton *value_popup = attribute_popup(self, @selector(updateReference:));
  NSPopUpButton *key_popup = attribute_popup(self, @selector(updateKey:));
  [key_popup setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];

  HNHUITextField *search_field = [[HNHUITextField alloc] initWithFrame:NSMakeRect(13, 99, 186, 21)];
  search_field.placeholderString = REFERENCE_STRING(@"fNP-ye-2bD.placeholderString", @"Value");
  search_field.lineBreakMode = NSLineBreakByClipping;
  search_field.cell.scrollable = YES;

  HNHUITextField *reference_field = [[HNHUITextField alloc] initWithFrame:NSMakeRect(13, 48, 186, 21)];
  reference_field.placeholderString = REFERENCE_STRING(@"dr9-x8-kKk.placeholderString", @"Reference");
  reference_field.editable = NO;
  reference_field.selectable = NO;
  reference_field.lineBreakMode = NSLineBreakByClipping;
  reference_field.cell.scrollable = YES;

  NSButton *use_button = [NSButton buttonWithTitle:REFERENCE_STRING(@"Kqx-qm-nMG.title", @"Use") target:nil action:NULL];
  use_button.state = NSControlStateValueOn;

  for(NSView *subview in @[ search_field, reference_field, use_button ]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [subview setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }
  for(NSView *subview in @[ value_popup, search_field, use_button, key_caption, reference_caption, key_popup, match_caption, string_caption, reference_field ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [reference_caption.topAnchor constraintEqualToAnchor:view.topAnchor constant:17],
    [reference_caption.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:13],
    [key_caption.centerYAnchor constraintEqualToAnchor:reference_caption.centerYAnchor],
    [key_caption.leadingAnchor constraintGreaterThanOrEqualToAnchor:reference_caption.trailingAnchor constant:8],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:key_caption.trailingAnchor constant:20],
    [value_popup.topAnchor constraintEqualToAnchor:reference_caption.bottomAnchor constant:8],
    [value_popup.leadingAnchor constraintEqualToAnchor:reference_caption.leadingAnchor],
    [value_popup.widthAnchor constraintEqualToAnchor:key_popup.widthAnchor],
    [key_popup.leadingAnchor constraintEqualToAnchor:value_popup.trailingAnchor constant:8],
    [key_popup.leadingAnchor constraintEqualToAnchor:key_caption.leadingAnchor],
    [key_popup.centerYAnchor constraintEqualToAnchor:value_popup.centerYAnchor],
    [view.trailingAnchor constraintEqualToAnchor:key_popup.trailingAnchor constant:20],
    [match_caption.topAnchor constraintEqualToAnchor:value_popup.bottomAnchor constant:8],
    [match_caption.leadingAnchor constraintEqualToAnchor:value_popup.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:match_caption.trailingAnchor constant:20],
    [search_field.topAnchor constraintEqualToAnchor:match_caption.bottomAnchor constant:8],
    [search_field.leadingAnchor constraintEqualToAnchor:match_caption.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:search_field.trailingAnchor constant:20],
    [search_field.widthAnchor constraintGreaterThanOrEqualToConstant:100],
    [string_caption.topAnchor constraintEqualToAnchor:search_field.bottomAnchor constant:8],
    [string_caption.leadingAnchor constraintEqualToAnchor:search_field.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:string_caption.trailingAnchor constant:20],
    [reference_field.topAnchor constraintEqualToAnchor:string_caption.bottomAnchor constant:8],
    [reference_field.leadingAnchor constraintEqualToAnchor:string_caption.leadingAnchor],
    [reference_field.trailingAnchor constraintEqualToAnchor:search_field.trailingAnchor],
    [use_button.topAnchor constraintEqualToAnchor:reference_field.bottomAnchor constant:8],
    [use_button.trailingAnchor constraintEqualToAnchor:reference_field.trailingAnchor],
    [use_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:use_button.bottomAnchor constant:20],
  ]];

  self.valuePopUpButton = value_popup;
  self.searchKeyPopUpButton = key_popup;
  self.searchStringTextField = search_field;
  self.referenceStringTextField = reference_field;
  self.view = view;
}

- (void)viewDidLoad {
  self.searchKeyPopUpButton.menu = [self _allocateAttributeItemMenu:YES withTitle:NSLocalizedString(@"SEARCH_VALUE", "Search field for references lookup")];
  self.valuePopUpButton.menu = [self _allocateAttributeItemMenu:NO withTitle:NSLocalizedString(@"OUTPUT_VALUE", "Value field for reference lookup")];
  [self.searchStringTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(searchString)) options:nil];
  [self _updateReferenceString];
}

- (NSMenu *)_allocateAttributeItemMenu:(BOOL)allowCustomAttributes withTitle:(NSString *)title {
  NSMenu *menu = [[NSMenu alloc] init];
  /* first item is button label */
  [menu addItemWithTitle:NSLocalizedString(@"UUID","UUID reference item") action:NULL keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"TITLE","Title reference item") action:NULL keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"USERNAME","Username reference item") action:NULL keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"PASSWORD","Password reference item") action:NULL keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"URL","URL reference item") action:NULL keyEquivalent:@""];
  [menu addItemWithTitle:NSLocalizedString(@"NOTES","Notes reference item") action:NULL keyEquivalent:@""];
  if(allowCustomAttributes) {
    [menu addItemWithTitle:NSLocalizedString(@"CUSTOM_ATTRIBUTE","Custom attribute reference item") action:NULL keyEquivalent:@""];
  }
  NSArray *keys = @[ kKPKReferenceUUIDKey, kKPKReferenceTitleKey, kKPKReferenceUsernameKey, kKPKReferencePasswordKey, kKPKReferenceURLKey, kKPKReferenceNotesKey, @"S" ];
  [menu.itemArray enumerateObjectsUsingBlock:^(id obj, NSUInteger idx, BOOL *stop) {
    NSMenuItem *item = (NSMenuItem *)obj;
    NSAssert(keys.count > idx, @"");
    item.representedObject = keys[idx];
  }];
  return menu;
}

- (void)setSearchString:(NSString *)searchString {
  if(![searchString isEqualToString:_searchString]) {
    _searchString = [searchString copy];
    [self _updateReferenceString];
  }
}

- (IBAction)updateReference:(id)sender {
  [self _updateReferenceString];
}

- (IBAction)updateKey:(id)sender {
  [self _updateReferenceString];
}

- (void)_updateReferenceString {
  NSString *key = self.searchKeyPopUpButton.selectedItem.representedObject;
  NSString *value = self.valuePopUpButton.selectedItem.representedObject;
  NSString *newValue = [[NSString alloc] initWithFormat:@"{REF:%@@%@:%@}", value, key, self.searchStringTextField.stringValue];
  self.referenceStringTextField.stringValue = newValue;
}
@end
