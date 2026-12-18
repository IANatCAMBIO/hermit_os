//
//  MPFixAutotypeWindowController.m
//  MacPass
//
//  Created by Michael Starke on 26/03/14.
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

#import "MPFixAutotypeWindowController.h"

#import "MPDocument.h"
#import "MPIconHelper.h"
#import "vault_ui.h"

#import "KeePassKit/KeePassKit.h"


NSString *const kMPAutotypeCell = @"AutotypeCell";
NSString *const kMPTitleCell = @"TitleCell";
NSString *const kMPIsDefaultCell = @"IsDefaultCell";
NSString *const kMPIconCell = @"IconCell";


@interface KPKWindowAssociation (MPFixAutotypeWindowControllerQualifedName)

@property (nonatomic, readonly) NSString *qualifedName;

@end


@implementation KPKWindowAssociation (MPFixAutotypeWindowControllerQualifedName)

- (NSString *)qualifedName {
  return [[NSString alloc] initWithFormat:@"%@ (%@)", self.windowTitle, self.autotype.entry.title ];
}

@end

#define FIX_STRING(key, english) VAULT_UI_STRING(@"FixAutotypeWindow", key, english)

@interface MPFixAutotypeWindowController () <NSWindowDelegate> {
  NSArray *_itemsCache;
  BOOL _didRegisterForUndoRedo;
  BOOL _window_loaded;
}
@end


@implementation MPFixAutotypeWindowController

/*
 * window — the window, built the first time it is asked for.
 * NSWindowController loads a window lazily only from an interface file, so
 * without one this does what it did: -loadWindow, then -windowDidLoad.
 *
 * Inputs: none
 * Output: the window.
 */
- (NSWindow *)window {
  if(!_window_loaded) {
    _window_loaded = YES;
    [self loadWindow];
    [self windowDidLoad];
  }
  return super.window;
}

/*
 * table_column — one of the table's columns, with its small left-aligned
 * header.
 *
 * Inputs:
 *   identifier — the column's identifier (kMP...Cell)
 *   title      — the header's title
 *   width      — the column's width
 *   min_width  — its minimum width
 *   max_width  — its maximum width
 *
 * Output: the column; user-resizable and resizing with the table.
 */
static NSTableColumn *
table_column(NSString *identifier, NSString *title, CGFloat width, CGFloat min_width, CGFloat max_width)
{
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
  column.title = title;
  column.headerCell.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  column.headerCell.alignment = NSTextAlignmentLeft;
  column.width = width;
  column.minWidth = min_width;
  column.maxWidth = max_width;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  if(![identifier isEqualToString:kMPIconCell]) {
    NSTextFieldCell *cell = column.dataCell;
    cell.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.selectable = YES;
    cell.editable = YES;
  }
  return column;
}

/*
 * loadWindow — builds what MacPass's FixAutotypeWindow interface file
 * held: the explanation at the top, the table of entries, groups and
 * window associations with suspect sequences (with a Clear Autotype
 * context menu), and Cancel and Clear Autotype at the bottom right.
 *
 * Inputs: none
 * Output: none; sets self.window and self.tableView.
 */
- (void)loadWindow {
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(196, 240, 732, 633)
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
  window.title = FIX_STRING(@"F0z-JX-Cv5.title", @"Fix Autotype");
  window.releasedWhenClosed = NO;
  window.allowsToolTipsWhenApplicationIsInactive = NO;
  window.autorecalculatesKeyViewLoop = NO;
  window.delegate = self;
  NSView *content = window.contentView;

  NSTextField *explanation = [NSTextField wrappingLabelWithString:FIX_STRING(@"quD-MA-fPt.title", @"Below is a list of all entries, groups and window associations for the database. Normally you should see most of the entries marked as default (YES) and with a keystroke sequence {USERNAME}{TAB}{ENTER}. If the sequence however is {TAB}{USERNAME}{TAB}{ENTER} and default is NO it's highly likely that MacPass (0.4 or 0.4.1) did fuck this up.\nTo fix this, you can select entries and clear their sequence. You may also customize any sequence to your liking. Inputs are NOT validated.")];
  explanation.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  explanation.textColor = NSColor.controlTextColor;
  explanation.selectable = NO;
  explanation.allowsEditingTextAttributes = YES;
  explanation.translatesAutoresizingMaskIntoConstraints = NO;
  [explanation setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [explanation setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSMenu *menu = [[NSMenu alloc] init];
  [menu addItemWithTitle:FIX_STRING(@"HF1-F3-B3p.title", @"Clear Autotype") action:@selector(clearAutotype:) keyEquivalent:@""];

  NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 690, 441)];
  NSTableColumn *icon_column = table_column(kMPIconCell, @"", 25, 25, 25);
  NSImageCell *icon_cell = [[NSImageCell alloc] init];
  icon_cell.imageScaling = NSImageScaleProportionallyDown;
  icon_column.dataCell = icon_cell;
  [table addTableColumn:icon_column];
  [table addTableColumn:table_column(kMPTitleCell, FIX_STRING(@"Khy-1d-ouB.headerCell.title", @"Title"), 213.56640625, 40, 1000)];
  [table addTableColumn:table_column(kMPAutotypeCell, FIX_STRING(@"zVR-Xo-8oY.headerCell.title", @"Keystroke Sequence"), 246.828125, 40, 1000)];
  [table addTableColumn:table_column(kMPIsDefaultCell, FIX_STRING(@"0uz-Re-mk3.headerCell.title", @"Is default"), 191.5, 10, CGFLOAT_MAX)];
  table.style = NSTableViewStyleFullWidth;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.usesAlternatingRowBackgroundColors = YES;
  table.allowsColumnReordering = NO;
  table.allowsTypeSelect = NO;
  table.allowsExpansionToolTips = YES;
  table.intercellSpacing = NSMakeSize(3, 2);
  table.dataSource = self;
  table.delegate = self;
  table.menu = menu;

  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 61, 692, 459)];
  scroll.documentView = table;
  scroll.borderType = NSBezelBorder;
  scroll.hasVerticalScroller = YES;
  scroll.hasHorizontalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.usesPredominantAxisScrolling = NO;
  scroll.translatesAutoresizingMaskIntoConstraints = NO;

  NSButton *clear = [NSButton buttonWithTitle:FIX_STRING(@"sGh-Ec-oIL.title", @"Clear Autotype") target:self action:@selector(clearAutotype:)];
  clear.keyEquivalent = @"\r";
  NSButton *cancel = [NSButton buttonWithTitle:FIX_STRING(@"KhL-Mg-BJ7.title", @"Cancel") target:nil action:@selector(orderOut:)];
  cancel.keyEquivalent = @"\e";
  for(NSButton *button in @[ clear, cancel ]) {
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }

  for(NSView *subview in @[ scroll, clear, cancel, explanation ]) {
    [content addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [explanation.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
    [explanation.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [content.trailingAnchor constraintEqualToAnchor:explanation.trailingAnchor constant:20],
    [scroll.topAnchor constraintEqualToAnchor:explanation.bottomAnchor constant:23],
    [scroll.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [content.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:20],
    [clear.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:20],
    [content.trailingAnchor constraintEqualToAnchor:clear.trailingAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:clear.bottomAnchor constant:20],
    [clear.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
    [cancel.centerYAnchor constraintEqualToAnchor:clear.centerYAnchor],
  ]];

  [window center];
  self.tableView = table;
  self.window = window;
}

- (void)dealloc {
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [self.window performClose:self];
}


#pragma mark -
#pragma mark Properties
- (void)setDocument:(id)document {
  [super setDocument:document];
  if(!_didRegisterForUndoRedo) {
    NSUndoManager *manager = [document undoManager];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_didChangeDocument:) name:NSUndoManagerDidRedoChangeNotification object:manager];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_didChangeDocument:) name:NSUndoManagerDidUndoChangeNotification object:manager];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_didChangeDocument:) name:NSUndoManagerDidCloseUndoGroupNotification object:manager];
  }
  _itemsCache = nil;
  [self.tableView reloadData];
}

#pragma mark -
#pragma mark Actions

- (void)clearAutotype:(id)sender {
  [[self.document undoManager] beginUndoGrouping];
  NSIndexSet *indexes = [self.tableView selectedRowIndexes];
  MPFixAutotypeWindowController __weak *weakSelf = self;
  [indexes enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL *stop) {
    id item = [weakSelf entriesAndGroups][idx];
    if([item isKindOfClass:[KPKEntry class]]){
      [item autotype].defaultKeystrokeSequence = nil;
    }
    else if([item isKindOfClass:[KPKGroup class]]) {
      [item setDefaultAutoTypeSequence:nil];
    }
    else {
      [item setKeystrokeSequence:nil];
    }
  }];
  [[self.document undoManager] endUndoGrouping];
  [[self.document undoManager] setActionName:NSLocalizedString(@"CLEAR_AUTOTYPE", @"Clear Autotype Button")];
  [self.tableView reloadDataForRowIndexes:indexes columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0,2)]];
}

#pragma mark -
#pragma mark NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return [[self entriesAndGroups] count];
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  id item = [self entriesAndGroups][row];
  KPKGroup *group;
  KPKEntry *entry;
  KPKWindowAssociation *association;
  if([item isKindOfClass:[KPKEntry class]]) {
    entry = item;
  }
  else if([item isKindOfClass:[KPKGroup class]]) {
    group = item;
  }
  else if([item isKindOfClass:[KPKWindowAssociation class]]) {
    association = item;
  }
  
  if(nil == entry && nil == group && nil == association) {
    return nil;
  }
  
  if([[tableColumn identifier] isEqualToString:kMPTitleCell]) {
    if(entry) {
      return entry.title;
    }
    if(group) {
      return [group breadcrumbWithSeparator:@" > "];
    }
    return [association qualifedName];
  }
  else if ([[tableColumn identifier] isEqualToString:kMPAutotypeCell]) {
    if(entry) {
      return entry.autotype.defaultKeystrokeSequence;
    }
    if(group) {
      return group.defaultAutoTypeSequence;
    }
    return association.keystrokeSequence;
  }
  else {
    BOOL isMalformed = [MPDocument isCandidateForMalformedAutotype:item];
    BOOL isDefault = entry.autotype.hasDefaultKeystrokeSequence || group.hasDefaultAutotypeSequence || association.hasDefaultKeystrokeSequence;
    if([[tableColumn identifier] isEqualToString:kMPIsDefaultCell]) {
      return isDefault ? @"Yes" : @"No";
    }
    else if( [[tableColumn identifier] isEqualToString:kMPIconCell]) {
      return isMalformed ? [MPIconHelper icon:MPIconWarning] : nil;
    }
  }
  return nil;
}


- (void)tableView:(NSTableView *)tableView setObjectValue:(id)object forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  id item = [self entriesAndGroups][row];
  
  if([item isKindOfClass:[KPKEntry class]]) {
    ((KPKEntry *)item).autotype.defaultKeystrokeSequence = object;
  }
  else if([item isKindOfClass:[KPKGroup class]]) {
    ((KPKGroup *)item).defaultAutoTypeSequence = object;
  }
  else if([item isKindOfClass:[KPKWindowAssociation class]]) {
    ((KPKWindowAssociation *)item).keystrokeSequence = object;
  }
}

#pragma mark -
#pragma mark NSTableViewDelegate

- (BOOL)tableView:(NSTableView *)tableView shouldEditTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  return [tableColumn.identifier isEqualToString:kMPAutotypeCell];
}

- (BOOL)tableView:(NSTableView *)tableView isGroupRow:(NSInteger)row {
  id item = [self entriesAndGroups][row];
  return [item isKindOfClass:[KPKGroup class]];
}

#pragma mark -
#pragma mark MenuItem Validation

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
  if(!(menuItem.action == @selector(clearAutotype:))) {
    return NO;
  }
  return (self.tableView.selectedRowIndexes.count > 0);
}

#pragma mark -
#pragma mark Data accessors

- (NSArray *)entriesAndGroups {
  if(nil == _itemsCache) {
    _itemsCache = [self.document malformedAutotypeItems];
  }
  return _itemsCache;
}


- (void)flattenGroup:(KPKGroup *)group toArray:(NSMutableArray *)array {
  [array addObject:group];
  for(KPKEntry *entry in group.entries) {
    [array addObject:entry];
    [array addObjectsFromArray:entry.autotype.associations];
  }
  for(KPKGroup *childGroup in group.groups) {
    [self flattenGroup:childGroup toArray:array];
  }
}

#pragma mark NSUndoManagerNotifications
- (void)_didChangeDocument:(NSNotification *)notification {
  _itemsCache = nil;
  [self.tableView reloadData];
}

@end
