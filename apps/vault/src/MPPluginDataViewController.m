//
//  MPPluginDataViewController.m
//  MacPass
//
//  Created by Michael Starke on 02/02/2017.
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

#import "MPPluginDataViewController.h"
#import "MPCustomFieldTableCellView.h"

#import "vault_ui.h"

#import <KeePassKit/KeePassKit.h>
#import <HNHUi/HNHUi.h>

#define PLUGIN_DATA_STRING(key, english) VAULT_UI_STRING(@"PluginDataView", key, english)

static NSString *const plugin_cell_identifier = @"PluginCell";

@interface MPPluginDataViewController ()

@property (nonatomic, readonly, assign) KPKNode *representedNode;
@property (strong) NSDictionaryController *pluginDataController;
@property (weak) NSTableView *pluginDataTabelView;

@end

@implementation MPPluginDataViewController

/*
 * init — a controller for a node's plugin data, with the dictionary
 * controller its list shows.
 *
 * Inputs: none
 * Output: the controller.
 */
- (instancetype)init {
  self = [super init];
  if(self) {
    _pluginDataController = [[NSDictionaryController alloc] init];
  }
  return self;
}

/*
 * loadView — builds the plugin data popover (what MacPass's PluginDataView
 * interface file held): a heading, the list of the node's plugin data
 * and a Remove All button. viewDidLoad binds the list.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 287, 472)];

  NSTextField *heading = [NSTextField labelWithString:PLUGIN_DATA_STRING(@"unO-bO-8v0.title", @"Plugin data")];
  heading.translatesAutoresizingMaskIntoConstraints = NO;
  heading.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  [heading setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:plugin_cell_identifier];
  column.width = 241;
  column.minWidth = 40;
  column.maxWidth = 1000;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 253, 380)];
  [table addTableColumn:column];
  table.headerView = nil;
  table.rowHeight = 54;
  table.intercellSpacing = NSMakeSize(3, 2);
  table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.allowsColumnSelection = YES;
  table.allowsColumnResizing = NO;
  table.allowsMultipleSelection = NO;
  table.allowsExpansionToolTips = YES;
  table.delegate = self;
  [table setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  self.pluginDataTabelView = table;

  HNHUIScrollView *scroll = [[HNHUIScrollView alloc] init];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.borderType = NSLineBorder;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.horizontalScrollElasticity = NSScrollElasticityNone;
  scroll.drawsBackground = NO;
  scroll.documentView = table;

  NSButton *remove_all = [NSButton buttonWithTitle:PLUGIN_DATA_STRING(@"6hH-Hc-gf4.title", @"Remove All")
                                            target:self
                                            action:@selector(removeAllPluginData:)];
  remove_all.translatesAutoresizingMaskIntoConstraints = NO;
  remove_all.lineBreakMode = NSLineBreakByTruncatingTail;
  [remove_all setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  [view addSubview:heading];
  [view addSubview:scroll];
  [view addSubview:remove_all];
  [NSLayoutConstraint activateConstraints:@[
    [heading.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [heading.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [scroll.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:8],
    [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
    [view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:16],
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:200],
    [remove_all.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:8],
    [remove_all.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:remove_all.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:remove_all.bottomAnchor constant:20],
  ]];
  self.view = view;
}

- (void)viewDidLoad {
  [self.pluginDataController bind:NSContentDictionaryBinding toObject:self.representedObject withKeyPath:NSStringFromSelector(@selector(customData)) options:nil];
  [self.pluginDataTabelView bind:NSContentBinding toObject:self.pluginDataController withKeyPath:NSStringFromSelector(@selector(arrangedObjects)) options:nil];
  self.pluginDataTabelView.backgroundColor = NSColor.clearColor;
}

- (KPKNode *)representedNode {
  if([self.representedObject isKindOfClass:KPKNode.class]) {
    return self.representedObject;
  }
  return nil;
}

- (IBAction)removePluginData:(id)sender {
  if(![sender isKindOfClass:NSButton.class]) {
    return; // wrong sender
  }
  NSInteger tag = ((NSButton *)sender).tag;
  if(tag >= 0 && (NSUInteger)tag < [self.pluginDataController.arrangedObjects count]) {
    id keyValueStore = ((NSArray *)self.pluginDataController.arrangedObjects)[tag];
    [self.representedNode removeCustomDataForKey:[keyValueStore key]];
  }
}

- (IBAction)removeAllPluginData:(id)sender {
  [self.representedNode clearCustomData];
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  MPCustomFieldTableCellView *view = [tableView makeViewWithIdentifier:plugin_cell_identifier owner:self];
  if(view == nil) {
    view = [[MPCustomFieldTableCellView alloc] init_with_identifier:plugin_cell_identifier
                                                        protectable:NO
                                                           editable:NO
                                                  label_placeholder:PLUGIN_DATA_STRING(@"MaV-TP-92X.placeholderString", @"Title")
                                                  value_placeholder:PLUGIN_DATA_STRING(@"mLw-O5-6D3.placeholderString", @"Value")];
  }
  [view.valueTextField bind:NSValueBinding
                   toObject:view
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(objectValue)), NSStringFromSelector(@selector(value))]
                    options:nil];
  [view.labelTextField bind:NSValueBinding
                   toObject:view
                withKeyPath:[NSString stringWithFormat:@"%@.%@", NSStringFromSelector(@selector(objectValue)), NSStringFromSelector(@selector(key))]
                    options:nil];
  
  view.removeButton.target = self;
  view.removeButton.action = @selector(removePluginData:);
  view.removeButton.tag = row;
  
  view.observer = self.observer;
  
  return view;
}

@end
