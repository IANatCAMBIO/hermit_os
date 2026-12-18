//
//  MPSavePanelAccessoryViewController.m
//  MacPass
//
//  Created by Michael Starke on 10.08.13.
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

#import "MPSavePanelAccessoryViewController.h"
#import "MPDocument.h"
#import "MPConstants.h"
#import "vault_ui.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "KeePassKit/KeePassKit.h"

@interface MPSavePanelAccessoryViewController ()
@property (readwrite, assign) KPKDatabaseFormat selectedVersion;
@end

@implementation MPSavePanelAccessoryViewController

/*
 * loadView — builds the save panel's accessory view (what MacPass's
 * SavePanelAccessoryView interface file held): "Format:" and the file type
 * popup centred on one row, and below it a small note, shown only when the
 * chosen format would lose information. -viewDidLoad fills the popup.
 *
 * Inputs: none
 * Output: none; sets self.view, fileTypePopupButton and infoTextField.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 506, 95)];
  view.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

  NSTextField *format_label = [NSTextField labelWithString:VAULT_UI_STRING(@"SavePanelAccessoryView", @"12.title", @"Format:")];
  [format_label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  [popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *info = [NSTextField wrappingLabelWithString:VAULT_UI_STRING(@"SavePanelAccessoryView", @"52.title", @"Not all Information inside your current database can be stored with this format.")];
  info.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  info.selectable = NO;
  info.preferredMaxLayoutWidth = 358;
  [info setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [info setContentCompressionResistancePriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];

  for(NSView *subview in @[popup, format_label, info]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [view.trailingAnchor constraintEqualToAnchor:info.trailingAnchor constant:20],
    [format_label.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:popup.trailingAnchor constant:20],
    [format_label.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [popup.centerYAnchor constraintEqualToAnchor:format_label.centerYAnchor],
    [view.centerXAnchor constraintEqualToAnchor:popup.centerXAnchor],
    [popup.leadingAnchor constraintEqualToAnchor:format_label.trailingAnchor constant:8],
    [info.leadingAnchor constraintEqualToAnchor:format_label.leadingAnchor],
    [info.topAnchor constraintEqualToAnchor:popup.bottomAnchor constant:8],
    [view.bottomAnchor constraintGreaterThanOrEqualToAnchor:info.bottomAnchor constant:20],
  ]];

  self.view = view;
  self.fileTypePopupButton = popup;
  self.infoTextField = info;
}

- (void)viewDidLoad {
  NSArray *types = [self.document writableTypesForSaveOperation:NSSaveOperation];
  NSMenu *menu = [[NSMenu alloc] init];
  for (NSString *uti in types ) {
    NSString *description = [UTType typeWithIdentifier:uti].localizedDescription;
    NSString *extension = [self.document fileNameExtensionForType:uti saveOperation:NSSaveOperation];
    NSString *title = [NSString stringWithFormat:@"%@ (%@)", description, extension];
    [menu addItemWithTitle:title action:@selector(setFileType:) keyEquivalent:@""];
    NSMenuItem *item = menu.itemArray.lastObject;
    item.target =  self;
    item.representedObject = uti;
  }
  self.fileTypePopupButton.menu = menu;
  self.infoTextField.hidden = YES;
  [self updateView];
}

- (IBAction)setFileType:(id)sender {
  NSString *uti = self.fileTypePopupButton.selectedItem.representedObject;
  if([uti isEqualToString:MPKdbDocumentUTI]) {
    self.selectedVersion = KPKDatabaseFormatKdb;
  }
  else if([uti isEqualToString:MPKdbxDocumentUTI]) {
    self.selectedVersion = KPKDatabaseFormatKdbx;
  }
  NSAssert(uti != nil, @"UTI cannot be nil");
  [self _updateNote];
  UTType *type = [UTType typeWithIdentifier:uti];
  self.savePanel.allowedContentTypes = type != nil ? @[type] : @[];
}

- (void)setDocument:(MPDocument *)document {
  if(_document != document) {
    _document = document;
    [self updateView];
  }
}

- (void)updateView {
  /*
   Access view at least once to make sure it is properly loaded
   */
  NSView *view = self.view;
  NSAssert(view != nil, @"View has to be loaded at this point");
  switch(self.document.formatForFileType) {
    case KPKDatabaseFormatKdb:
      [self.fileTypePopupButton selectItemAtIndex:1];
      break;
    case KPKDatabaseFormatKdbx:
      [self.fileTypePopupButton selectItemAtIndex:0];
      break;
    default:
      NSAssert(NO, @"Minimum Version should always be valid");
      break;
  }
  [self setFileType:self.fileTypePopupButton];
  [self _updateNote];
}

- (void)_updateNote {
  NSString *uti = self.fileTypePopupButton.selectedItem.representedObject;
  BOOL showInfoText = ([uti isEqualToString:MPKdbDocumentUTI] &&
                       (self.document.tree.minimumVersion.format == KPKDatabaseFormatKdbx) &&
                       [self.document.fileType isEqualToString:MPKdbxDocumentUTI]);
  self.infoTextField.hidden = !showInfoText;
}

@end
