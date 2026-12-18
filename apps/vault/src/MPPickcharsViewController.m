//
//  MPPickcharViewController.m
//  MacPass
//
//  Created by Michael Starke on 23.11.17.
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

#import "MPPickcharsViewController.h"
#import "NSString+MPComposedCharacterAdditions.h"
#import "vault_ui.h"

#import <HNHUi/HNHUi.h>

#define PICKCHARS_STRING(key, english) VAULT_UI_STRING(@"PickcharsView", key, english)

static NSUserInterfaceItemIdentifier const character_cell_identifier = @"Cell";

@interface MPPickcharsViewController () <NSTableViewDelegate, NSTableViewDataSource>

@property (weak) NSTableView *characterTableView;
@property (weak) NSTextField *pickedValueTextField;
@property (weak) NSButton *togglePasswordDisplayButton;
@property (weak) NSTextField *messageTextField;
@property (weak) NSTextField *pickedStatusTextField;
@property (weak) NSButton *submitButton;

@property (nonatomic, readonly) NSInteger availableCountToPick;

@end

@implementation MPPickcharsViewController

+ (NSSet<NSString *> *)keyPathsForValuesAffectingAvailableCountToPick {
  return [NSSet setWithArray:@[NSStringFromSelector(@selector(minimumCharacterCount)), NSStringFromSelector(@selector(pickedValue))]];
}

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
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 365, 17)];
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
 * loadView — builds what MacPass's PickcharsView interface file held: the
 * message at the top, the one-row table whose column headers are the
 * character positions (columns are added in -viewDidLoad), the field
 * showing what has been picked with Reset and show/hide beside it, the
 * status line and Submit.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 410, 214)];

  NSTextField *message = [NSTextField labelWithString:PICKCHARS_STRING(@"sHz-kg-YJQ.title", @"MessageLabel")];
  NSTextField *status = [NSTextField labelWithString:PICKCHARS_STRING(@"M3h-q8-FLO.title", @"StatusLabel")];
  for(NSTextField *label in @[ message, status ]) {
    [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }

  NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 368, 39)];
  table.style = NSTableViewStyleFullWidth;
  table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.allowsColumnReordering = NO;
  table.allowsColumnResizing = NO;
  table.allowsMultipleSelection = NO;
  table.allowsEmptySelection = NO;
  table.allowsTypeSelect = NO;
  table.allowsExpansionToolTips = YES;
  table.rowHeight = 24;
  table.intercellSpacing = NSMakeSize(3, 2);
  table.dataSource = self;
  table.delegate = self;

  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 100, 370, 64)];
  scroll.documentView = table;
  scroll.borderType = NSBezelBorder;
  scroll.hasHorizontalScroller = YES;
  scroll.hasVerticalScroller = NO;
  scroll.usesPredominantAxisScrolling = NO;
  scroll.verticalScrollElasticity = NSScrollElasticityNone;
  scroll.contentView.drawsBackground = NO;

  HNHUISecureTextField *picked = [[HNHUISecureTextField alloc] initWithFrame:NSMakeRect(20, 72, 262, 20)];
  picked.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  picked.enabled = NO;
  picked.editable = NO;
  picked.selectable = NO;
  picked.bezeled = YES;
  picked.drawsBackground = YES;
  picked.lineBreakMode = NSLineBreakByClipping;
  picked.cell.scrollable = YES;
  [picked setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [picked setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *reset = [NSButton buttonWithTitle:PICKCHARS_STRING(@"Emo-pg-Mfe.title", @"Reset") target:self action:@selector(reset:)];
  reset.state = NSControlStateValueOn;

  NSButton *toggle = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameQuickLookTemplate] target:nil action:NULL];
  [toggle setButtonType:NSButtonTypePushOnPushOff];
  toggle.imagePosition = NSImageOnly;

  NSButton *submit = [NSButton buttonWithTitle:PICKCHARS_STRING(@"8vP-Ka-vsA.title", @"Submit") target:self action:@selector(submitValue:)];

  for(NSButton *button in @[ reset, toggle, submit ]) {
    [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }
  for(NSView *subview in @[ picked, toggle, scroll, submit, reset, status, message ]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [message.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [message.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:message.trailingAnchor constant:20],
    [scroll.topAnchor constraintEqualToAnchor:view.topAnchor constant:50],
    [scroll.topAnchor constraintEqualToAnchor:message.bottomAnchor constant:8],
    [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:20],
    [scroll.heightAnchor constraintEqualToConstant:64],
    [picked.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:8],
    [picked.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [reset.leadingAnchor constraintEqualToAnchor:picked.trailingAnchor constant:8],
    [reset.centerYAnchor constraintEqualToAnchor:picked.centerYAnchor],
    [toggle.leadingAnchor constraintEqualToAnchor:reset.trailingAnchor constant:8],
    [toggle.centerYAnchor constraintEqualToAnchor:picked.centerYAnchor],
    [view.trailingAnchor constraintEqualToAnchor:toggle.trailingAnchor constant:20],
    [status.topAnchor constraintEqualToAnchor:picked.bottomAnchor constant:8],
    [status.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
    [status.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:status.trailingAnchor constant:20],
    [submit.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:8],
    [submit.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:319],
    [view.trailingAnchor constraintEqualToAnchor:submit.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:submit.bottomAnchor constant:20],
  ]];

  self.messageTextField = message;
  self.characterTableView = table;
  self.pickedValueTextField = picked;
  self.togglePasswordDisplayButton = toggle;
  self.pickedStatusTextField = status;
  self.submitButton = submit;
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  for(NSUInteger count = 0; count < self.sourceValue.composedCharacterLength; count++) {
    
    NSString *columnTitle = [NSString stringWithFormat:@"%ld", count+1];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:columnTitle];
    column.maxWidth = 32.0;
    column.minWidth = column.maxWidth;
    column.headerCell.stringValue = columnTitle;
    [self.characterTableView addTableColumn:column];
  }
  self.characterTableView.enclosingScrollView.horizontalScroller.scrollerStyle = NSScrollerStyleLegacy;
  [self.pickedValueTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(pickedValue)) options:nil];
  [self.togglePasswordDisplayButton bind:NSValueBinding toObject:self.pickedValueTextField withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];
  
  [self reset:self];
}

- (void)setHidePickedCharacters:(BOOL)hide {
  if(_hidePickedCharacters != hide) {
    _hidePickedCharacters = hide;
    [self.characterTableView reloadData];
  }
}

- (void)setPickedValue:(NSString *)pickedValue {
  _pickedValue = [pickedValue copy];
  [self _updateContent];
}

- (NSInteger)availableCountToPick {
  return (self.minimumCharacterCount - self.pickedValue.composedCharacterLength);
}

- (void)_updateContent {
  self.messageTextField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PICKCHAR_INFO_MESSAGE_PICK_CHARACTERS_%ld", "Info about how many character has to pick in pickchar dialog"), self.minimumCharacterCount];
  if(self.minimumCharacterCount == 0) {
    self.pickedStatusTextField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PICKED_%ld_CHARACTERS", @"Count of picked characters in pickchars dialog if no limit is set"), self.pickedValue.composedCharacterLength];
  }
  else {
    self.pickedStatusTextField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"%ld_CHARACTERS_TO_PICK_REMAINING", @"Count of characters remaining in pickchars dialog"), self.availableCountToPick];
  }
  self.submitButton.enabled = (self.availableCountToPick == 0 || self.minimumCharacterCount == 0);
  if(self.availableCountToPick == 0 && self.minimumCharacterCount > 0) {
    [self submitValue:self];
  }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  if(tableView != self.characterTableView) {
    return 0;
  }
  return 1;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  NSTableCellView *view = [tableView makeViewWithIdentifier:character_cell_identifier owner:self];
  if(view == nil) {
    view = text_cell_view(character_cell_identifier);
  }
  NSInteger index = [tableView.tableColumns indexOfObjectIdenticalTo:tableColumn];
  if(index == NSNotFound) {
    view.textField.stringValue = @"?";
  }
  view.textField.stringValue = self.hidePickedCharacters ? @"•" : [self.sourceValue composedCharacterAtIndex:index];
  return view;
}

- (void)tableView:(NSTableView *)tableView didClickTableColumn:(NSTableColumn *)tableColumn {
  if(self.minimumCharacterCount != 0 && self.availableCountToPick <= 0) {
    return;
  }
  NSInteger index = [tableView.tableColumns indexOfObjectIdenticalTo:tableColumn];
  if(index == NSNotFound) {
    return;
  }
  if(self.pickedValue) {
    self.pickedValue = [self.pickedValue stringByAppendingString:[self.sourceValue composedCharacterAtIndex:index]];
  }
  else {
    self.pickedValue = [self.sourceValue composedCharacterAtIndex:index];
  }
}

- (void)submitValue:(id)sender {
  [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)reset:(id)sender {
  self.pickedValue = @"";
}


@end
