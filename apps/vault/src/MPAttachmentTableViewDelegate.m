//
//  MPAttachmentTableViewDelegate.m
//  MacPass
//
//  Created by Michael Starke on 17.07.13.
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

#import "MPAttachmentTableViewDelegate.h"

#import "MPDocument.h"
#import "MPEntryInspectorViewController.h"
#import "MPSelectedAttachmentTableCellView.h"

#import "KeePassKit/KeePassKit.h"

#import "HNHUi/HNHUi.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

/*
 * attachment_cell — a cell view for the attachments table, as MacPass's
 * EntryInspectorView interface file had its two prototypes: the file's
 * 32-point icon and its name and, for the selected row (a
 * MPSelectedAttachmentTableCellView), a pull-down action button whose menu
 * the delegate fills.
 *
 * Inputs:
 *   identifier — @"NormalCell" or @"SelectedCell"
 *
 * Output: the cell view, its identifier set so the table reuses it.
 */
static NSTableCellView *
attachment_cell(NSString *identifier)
{
  BOOL selected = [identifier isEqualToString:@"SelectedCell"];
  NSTableCellView *cell = selected
    ? [[MPSelectedAttachmentTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 199, 36)]
    : [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 199, 36)];
  cell.identifier = identifier;
  cell.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  NSImageView *image_view = [NSImageView imageViewWithImage:[NSImage imageNamed:NSImageNameActionTemplate]];
  image_view.translatesAutoresizingMaskIntoConstraints = NO;
  image_view.refusesFirstResponder = YES;
  image_view.imageAlignment = NSImageAlignLeft;
  image_view.imageScaling = NSImageScaleProportionallyDown;

  NSTextField *text_field = [NSTextField labelWithString:@""];
  text_field.translatesAutoresizingMaskIntoConstraints = NO;
  text_field.lineBreakMode = NSLineBreakByTruncatingTail;
  [text_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [text_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  [cell addSubview:image_view];
  [cell addSubview:text_field];
  cell.imageView = image_view;
  cell.textField = text_field;
  [NSLayoutConstraint activateConstraints:@[
    [image_view.widthAnchor constraintEqualToConstant:32],
    [image_view.heightAnchor constraintEqualToConstant:32],
    [image_view.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:3],
    [image_view.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    [image_view.centerYAnchor constraintEqualToAnchor:text_field.centerYAnchor],
    [text_field.leadingAnchor constraintEqualToAnchor:image_view.trailingAnchor constant:8],
  ]];

  if(!selected) {
    [cell.trailingAnchor constraintEqualToAnchor:text_field.trailingAnchor constant:3].active = YES;
    return cell;
  }

  [text_field setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSPopUpButton *action_button = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(150, 4, 50, 25) pullsDown:YES];
  action_button.translatesAutoresizingMaskIntoConstraints = NO;
  action_button.bezelStyle = NSBezelStyleToolbar;
  action_button.font = [NSFont messageFontOfSize:0];
  ((NSPopUpButtonCell *)action_button.cell).altersStateOfSelectedItem = NO;
  [action_button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [cell addSubview:action_button];
  [NSLayoutConstraint activateConstraints:@[
    [action_button.centerYAnchor constraintEqualToAnchor:text_field.centerYAnchor constant:0.5],
    [action_button.leadingAnchor constraintEqualToAnchor:text_field.trailingAnchor constant:8],
    [cell.trailingAnchor constraintEqualToAnchor:action_button.trailingAnchor constant:3],
  ]];
  ((MPSelectedAttachmentTableCellView *)cell).actionButton = action_button;
  return cell;
}

@implementation MPAttachmentTableViewDelegate

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  NSTableView *tableView = notification.object;
  NSIndexSet *allColumns = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, tableView.numberOfColumns)];
  NSIndexSet *indexSet = [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, tableView.numberOfRows )];
  [tableView reloadDataForRowIndexes:indexSet columnIndexes:allColumns];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  /* Decide what view to use */
  NSIndexSet *selectedIndexes = [tableView selectedRowIndexes];
  NSTableCellView *view;
  if([selectedIndexes containsIndex:row]) {
    MPSelectedAttachmentTableCellView *cellView  = [tableView makeViewWithIdentifier:@"SelectedCell" owner:tableView];
    if(!cellView) {
      cellView = (MPSelectedAttachmentTableCellView *)attachment_cell(@"SelectedCell");
    }
    cellView.actionButton.menu = [self allocateActionMenu];
    view = cellView;
  }
  else {
    view = [tableView makeViewWithIdentifier:@"NormalCell" owner:tableView];
    if(!view) {
      view = attachment_cell(@"NormalCell");
    }
  }
  /* Bind view */
  KPKBinary *binary = view.objectValue;
  NSString *nameKeyPath = [NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(objectValue)), NSStringFromSelector(@selector(name))];
  [view.textField bind:NSValueBinding toObject:view withKeyPath:nameKeyPath options:nil];
  UTType *type = [UTType typeWithFilenameExtension:binary.name.pathExtension];
  view.imageView.image = [NSWorkspace.sharedWorkspace iconForContentType:type ? type : UTTypeData];
  return view;
}

- (NSTableRowView *)tableView:(NSTableView *)tableView rowViewForRow:(NSInteger)row {
  HNHUITableRowView *view = nil;
  view = [[HNHUITableRowView alloc] init];
  view.selectionCornerRadius = 7;
  return view;
}

- (NSMenu *)allocateActionMenu {
  NSMenu *menu = [[NSMenu alloc] init];
  /* Image for Popup button */
  NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
  item.image = [NSImage imageNamed:NSImageNameActionTemplate];
  [menu addItem:item];
  /* Quicklook */
  [menu addItemWithTitle:NSLocalizedString(@"PREVIEW", "Menu item to preview the selected attached file.") action:@selector(toggleQuicklookPreview:) keyEquivalent:@""];
  /* Save */
  item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"SAVE", "Menu item to save the selected attached file.") action:@selector(saveAttachment:) keyEquivalent:@""];
  item.target = self.viewController;
  [menu addItem:item];
  /* Remove */
  [menu addItem:[NSMenuItem separatorItem]];
  item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"DELETE", "Menu item to delete the selected attached file") action:@selector(removeAttachment:) keyEquivalent:@""];
  item.target = self.viewController;
  [menu addItem:item];
  
  return menu;
}

@end
