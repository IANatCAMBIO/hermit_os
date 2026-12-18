//
//  MPPickfieldViewController.m
//  MacPass
//
//  Created by Michael Starke on 28.11.17.
//  Copyright © 2017 HicknHack Software GmbH. All rights reserved.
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

#import "MPPickfieldViewController.h"
#import "MPPickfieldTableModel.h"
#import "vault_ui.h"

#import <KeePassKit/KeePassKit.h>

typedef NS_ENUM(NSUInteger, MPPickfieldTableColumn) {
  MPPickfieldNameTableColumn,
  MPPIckfieldValueTableColumn
};

#define PICKFIELD_STRING(key, english) VAULT_UI_STRING(@"PickfieldView", key, english)

static NSUserInterfaceItemIdentifier const data_cell_identifier = @"DataCell";
static NSUserInterfaceItemIdentifier const header_cell_identifier = @"HeaderCell";

@interface MPPickfieldViewController () <NSTableViewDelegate, NSTableViewDataSource>

@property (nonatomic, strong, readonly) KPKEntry *representedEntry;
@property (strong) MPPickfieldTableModel *tableModel;
@property (weak) NSTableView *tableView;
@property (copy) NSString *pickedValue;

@end

@implementation MPPickfieldViewController

@dynamic representedEntry;

/*
 * text_cell_view — a table cell view holding one label that fills its
 * width, as the interface files' "Table View Cell" prototypes did.
 *
 * Inputs:
 *   identifier — the identifier the table reuses it by
 *
 * Output: the cell view, its textField set.
 */
static NSTableCellView *
text_cell_view(NSUserInterfaceItemIdentifier identifier)
{
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 123, 17)];
  cell.identifier = identifier;
  NSTextField *label = [NSTextField labelWithString:@""];
  label.frame = cell.bounds;
  label.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  label.lineBreakMode = NSLineBreakByTruncatingTail;
  [cell addSubview:label];
  cell.textField = label;
  return cell;
}

/*
 * field_column — one of the table's two columns.
 *
 * Inputs:
 *   identifier — the column's identifier
 *   title      — the header's title
 *   width      — the column's width
 *
 * Output: the column; user-resizable and resizing with the table.
 */
static NSTableColumn *
field_column(NSUserInterfaceItemIdentifier identifier, NSString *title, CGFloat width)
{
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
  column.title = title;
  column.width = width;
  column.minWidth = 40;
  column.maxWidth = 1000;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  return column;
}

/*
 * loadView — builds what MacPass's PickfieldView interface file held: the
 * prompt at the top, the table of the entry's fields (name and value,
 * grouped into default and custom attributes) and Select at the bottom
 * right.
 *
 * Inputs: none
 * Output: none; sets self.view and self.tableView.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 474, 378)];

  NSTextField *prompt = [NSTextField labelWithString:PICKFIELD_STRING(@"aJS-22-6Va.title", @"Please pick a field value to be inserted")];
  [prompt setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [prompt setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 445, 249)];
  [table addTableColumn:field_column(@"Field", PICKFIELD_STRING(@"0H9-DW-Jyj.headerCell.title", @"Field"), 118)];
  [table addTableColumn:field_column(@"Value", PICKFIELD_STRING(@"rVo-ud-5fs.headerCell.title", @"Value"), 312)];
  table.style = NSTableViewStyleFullWidth;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.allowsColumnReordering = NO;
  table.allowsMultipleSelection = NO;
  table.allowsExpansionToolTips = YES;
  table.intercellSpacing = NSMakeSize(3, 2);
  table.dataSource = self;
  table.delegate = self;

  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 60, 434, 274)];
  scroll.documentView = table;
  scroll.borderType = NSBezelBorder;
  scroll.hasVerticalScroller = YES;
  scroll.hasHorizontalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.usesPredominantAxisScrolling = NO;

  NSButton *select = [NSButton buttonWithTitle:PICKFIELD_STRING(@"6Wi-9i-Tcb.title", @"Select") target:self action:@selector(pickField:)];
  select.keyEquivalent = @"\r";
  [select setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  for(NSView *subview in @[ prompt, select, scroll ]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [prompt.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [prompt.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:prompt.trailingAnchor constant:20],
    [scroll.topAnchor constraintEqualToAnchor:prompt.bottomAnchor constant:8],
    [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:20],
    [select.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:20],
    [select.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:select.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:select.bottomAnchor constant:20],
  ]];

  self.tableView = table;
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableModel = [[MPPickfieldTableModel alloc] initWithEntry:self.representedEntry];
}

- (KPKEntry *)representedEntry {
  if([self.representedObject isKindOfClass:KPKEntry.class]) {
    return self.representedObject;
  }
  return nil;
}

- (void)pickField:(id)sender {
  [NSApp stopModalWithCode:NSModalResponseOK];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return self.tableModel.items.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  NSUserInterfaceItemIdentifier identifier = (tableColumn ? data_cell_identifier : header_cell_identifier);
  NSTableCellView *view = [tableView makeViewWithIdentifier:identifier owner:self];
  if(view == nil) {
    view = text_cell_view(identifier);
  }
  MPPickfieldTableModelRowItem *rowItem = [self.tableModel itemAtIndex:row];
  view.textField.stringValue = @"";

  if(!rowItem) {
    return view;
  }
  
  MPPickfieldTableColumn columnIndex = (tableColumn == nil
                                        ? MPPickfieldNameTableColumn
                                        : [tableView.tableColumns indexOfObjectIdenticalTo:tableColumn]);
  
  /* group view or first column */
  switch (columnIndex) {
    case MPPickfieldNameTableColumn:
      view.textField.stringValue = rowItem.name;
      break;
    case MPPIckfieldValueTableColumn:
      view.textField.stringValue = (rowItem.isProtected
                                    ? NSLocalizedString(@"PROTECTED_PASSWORD_STRING", @"String to show an obfuscated password. Something like three dots.")
                                    : rowItem.value);
      break;
    default:
      break;
  }
  return view;
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
  MPPickfieldTableModelRowItem *rowItem = [self.tableModel itemAtIndex:row];
  return rowItem.isGroup;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
  return ![self tableView:tableView isGroupRow:row];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  NSTableView *tableView = notification.object;
  if(tableView.selectedRow < 0) {
    self.pickedValue = @"";
  }
  else {
    MPPickfieldTableModelRowItem *item = [self.tableModel itemAtIndex:tableView.selectedRow];
    self.pickedValue = item ? item.value : @"";
  }
}

@end
