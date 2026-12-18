//
//  MPPluginRepositoryBrowserViewController.m
//  MacPass
//
//  Created by Michael Starke on 11.10.18.
//  Copyright © 2018 HicknHack Software GmbH. All rights reserved.
//

#import "MPPluginRepositoryBrowserViewController.h"
#import "MPPlugin.h"
#import "MPPluginHost.h"
#import "MPPluginRepository.h"
#import "MPPluginRepositoryItem.h"
#import "MPPluginVersionComparator.h"
#import "MPPluginStatusTableCellView.h"
#import "MPSettingsHelper.h"
#import "vault_ui.h"

#define BROWSER_STRING(key, english) VAULT_UI_STRING(@"PluginRepositoryBrowserView", key, english)


typedef NS_ENUM(NSUInteger, MPPluginTableColumn) {
  MPPluginTableColumnName,
  MPPluginTableColumnCurrentVersion,
  MPPluginTableColumnStatus
};

@interface MPPluginRepositoryBrowserViewController () <NSTableViewDelegate, NSTableViewDataSource>

@property (copy) NSArray<MPPluginRepositoryItem *>* repositoryItems;
@property (strong) NSMutableSet<NSString *> *downloadedItems;
@property (strong) NSTableView *itemTable;
@property (strong) NSTextField *updatedAtTextField;

@end

@implementation MPPluginRepositoryBrowserViewController

/*
 * text_cell_view — a plain text cell for the plugin browser's Plugin and
 * Latest Version columns (the cells MacPass's interface file held as
 * their prototypes).
 *
 * Inputs:
 *   identifier — the column's identifier, so the table reuses the cell
 *   width      — the column's width
 *
 * Output: the cell view.
 */
static NSTableCellView *
text_cell_view(NSUserInterfaceItemIdentifier identifier, CGFloat width)
{
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, width, 17)];
  cell.identifier = identifier;
  NSTextField *text_field = [NSTextField labelWithString:@""];
  text_field.frame = cell.bounds;
  text_field.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
  text_field.lineBreakMode = NSLineBreakByTruncatingTail;
  [cell addSubview:text_field];
  cell.textField = text_field;
  return cell;
}

/*
 * loadView — builds the plugin browser sheet (what MacPass's
 * PluginRepositoryBrowserView interface file held): a table of the
 * available plugins with their latest version and status, when the list
 * was last updated, and Refresh and Done buttons.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 628, 488)];

  NSArray<NSString *> *identifiers = @[ @"PluginName", @"PluginVersion", @"PluginStatus" ];
  NSArray<NSString *> *titles = @[ BROWSER_STRING(@"Nzo-rR-Hfx.headerCell.title", @"Plugin"),
                                   BROWSER_STRING(@"hFg-AD-SqD.headerCell.title", @"Latest Version"),
                                   BROWSER_STRING(@"g1Q-BS-vCR.headerCell.title", @"Status") ];
  NSArray<NSNumber *> *widths = @[ @145, @88, @357 ];
  self.itemTable = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 608, 347)];
  for(NSUInteger index = 0; index < identifiers.count; index++) {
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifiers[index]];
    column.title = titles[index];
    column.headerCell.alignment = NSTextAlignmentLeft;
    column.width = widths[index].doubleValue;
    column.minWidth = 10;
    column.maxWidth = CGFLOAT_MAX;
    column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    [self.itemTable addTableColumn:column];
  }
  self.itemTable.rowHeight = 24;
  self.itemTable.intercellSpacing = NSMakeSize(3, 2);
  self.itemTable.usesAlternatingRowBackgroundColors = YES;
  self.itemTable.columnAutoresizingStyle = NSTableViewSequentialColumnAutoresizingStyle;
  self.itemTable.allowsColumnReordering = NO;
  self.itemTable.allowsColumnResizing = NO;
  self.itemTable.allowsMultipleSelection = NO;
  self.itemTable.allowsEmptySelection = NO;
  self.itemTable.allowsExpansionToolTips = YES;
  self.itemTable.dataSource = self;
  self.itemTable.delegate = self;
  [self.itemTable setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSScrollView *scroll = [[NSScrollView alloc] init];
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  scroll.borderType = NSBezelBorder;
  scroll.hasVerticalScroller = YES;
  scroll.hasHorizontalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.documentView = self.itemTable;

  NSTextField *updated_label = [NSTextField labelWithString:BROWSER_STRING(@"ntD-sJ-NRw.title", @"Last updated:")];
  updated_label.translatesAutoresizingMaskIntoConstraints = NO;
  [updated_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [updated_label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSDateFormatter *date_formatter = [[NSDateFormatter alloc] init];
  date_formatter.dateStyle = NSDateFormatterShortStyle;
  date_formatter.timeStyle = NSDateFormatterMediumStyle;
  date_formatter.doesRelativeDateFormatting = YES;
  self.updatedAtTextField = [NSTextField labelWithString:BROWSER_STRING(@"DhR-ED-6gV.title", @"Updated at")];
  self.updatedAtTextField.translatesAutoresizingMaskIntoConstraints = NO;
  self.updatedAtTextField.formatter = date_formatter;
  [self.updatedAtTextField setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [self.updatedAtTextField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *refresh_button = [NSButton buttonWithTitle:BROWSER_STRING(@"NZw-nO-lZ3.title", @"Refresh") target:self action:@selector(refresh:)];
  refresh_button.translatesAutoresizingMaskIntoConstraints = NO;
  NSButton *done_button = [NSButton buttonWithTitle:BROWSER_STRING(@"j9a-fn-Pye.title", @"Done") target:self action:@selector(dismissController:)];
  done_button.translatesAutoresizingMaskIntoConstraints = NO;
  for(NSButton *button in @[ refresh_button, done_button ]) {
    [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }

  for(NSView *subview in @[ scroll, updated_label, self.updatedAtTextField, refresh_button, done_button ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [scroll.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:20],
    [scroll.widthAnchor constraintGreaterThanOrEqualToConstant:400],
    [updated_label.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:8],
    [updated_label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [self.updatedAtTextField.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:8],
    [self.updatedAtTextField.leadingAnchor constraintEqualToAnchor:updated_label.trailingAnchor constant:8],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.updatedAtTextField.trailingAnchor constant:20],
    [done_button.topAnchor constraintEqualToAnchor:self.updatedAtTextField.bottomAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:done_button.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:done_button.bottomAnchor constant:20],
    [done_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:refresh_button.trailingAnchor constant:12],
    [refresh_button.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [refresh_button.centerYAnchor constraintEqualToAnchor:done_button.centerYAnchor],
    [view.bottomAnchor constraintEqualToAnchor:refresh_button.bottomAnchor constant:20],
  ]];
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.downloadedItems = [[NSMutableSet alloc] init];
  BOOL allowRemoteData = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyAllowRemoteFetchOfPluginRepository];
  if(allowRemoteData) {
    [self.updatedAtTextField bind:NSValueBinding toObject:MPPluginRepository.defaultRepository withKeyPath:NSStringFromSelector(@selector(updatedAt)) options:nil];
  }
  else {
    self.updatedAtTextField.stringValue = NSLocalizedString(@"REPOSITORY_UPDATED_AT_LOCAL", @"Updated at text when the local plugin defintino is used");
  }
  [self _refreshRepository];
}

- (void)refresh:(id)sender {
  [self _refreshRepository];
}

- (void)executePluginAction:(id)sender {
  NSInteger tableRow = [self.itemTable rowForView:sender];
  if(tableRow > -1 && (NSUInteger)tableRow < self.repositoryItems.count) {
    MPPluginRepositoryItem *item = self.repositoryItems[tableRow];
    if([self.downloadedItems containsObject:item.bundleIdentifier]) {
      NSURL *downloadsURL = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
      [NSWorkspace.sharedWorkspace openURL:downloadsURL];
    }
    else {
      [self _downloadPluginForRow:tableRow];
    }
  }
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return self.repositoryItems.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  NSTableCellView *view = [tableView makeViewWithIdentifier:tableColumn.identifier owner:self];
  MPPluginRepositoryItem *item = self.repositoryItems[row];
  
  NSUInteger column = [tableView.tableColumns indexOfObjectIdenticalTo:tableColumn];
  if(view == nil) {
    if(column == MPPluginTableColumnStatus) {
      MPPluginStatusTableCellView *status_view = [[MPPluginStatusTableCellView alloc] initWithFrame:NSMakeRect(0, 0, tableColumn.width, 17)];
      status_view.identifier = tableColumn.identifier;
      status_view.actionButton.target = self;
      status_view.actionButton.action = @selector(executePluginAction:);
      view = status_view;
    }
    else {
      view = text_cell_view(tableColumn.identifier, tableColumn.width);
    }
  }
  
  if(column == MPPluginTableColumnName) {
    view.textField.stringValue = item.name;
  }
  else if(column == MPPluginTableColumnCurrentVersion) {
    view.textField.stringValue = item.currentVersion;
  }
  else if(column == MPPluginTableColumnStatus) {
    
    MPPluginStatusTableCellView *statusView = (MPPluginStatusTableCellView *)view;
    statusView.actionButton.title = NSLocalizedString(@"PLUGIN_BROWSER_DOWNLOAD_PLUGIN_BUTTON", "Button to download the Plugin");
    statusView.actionButton.enabled = YES;
    
    MPPlugin *plugin = [MPPluginHost.sharedHost pluginWithBundleIdentifier:item.bundleIdentifier];
    if(plugin) {
      switch([MPPluginVersionComparator compareVersion:plugin.shortVersionString toVersion:item.currentVersion]) {
        case NSOrderedSame:
          view.textField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_BROWSER_LATEST_VERSION_INSTALLED", "Status for an up-to-date plugin in the plugin browser")];
          break;
        case NSOrderedAscending:
          view.textField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_BROWSER_NEWER_VERSION_%@_AVAILABLE", "Status for an outdated plugin version in the plugin browser"), item.currentVersion];
          break;
        case NSOrderedDescending:
          view.textField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_BROWSER_UNKNOWN_PLUGIN_VERSION_INSTALLED_%@", "Status for an unkonw plugin version in the plugin browser"), plugin.shortVersionString];
          break;
      }
    }
    else {
      view.textField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_BROWSER_PLUGIN_NOT_INSTALLED", "Status for an uninstalled plugin in the plugin browser")];
    }
    
    // update action button
    
  }
  else {
    view.textField.stringValue = @"";
  }
  return view;
}

- (void)_refreshRepository {
  self.repositoryItems = MPPluginRepository.defaultRepository.availablePlugins;
  [self.itemTable reloadData];
}

- (NSButton *)_actionButtonForRow:(NSUInteger)row {
  MPPluginStatusTableCellView *view = [self.itemTable viewAtColumn:MPPluginTableColumnStatus row:row makeIfNecessary:NO];
  return view.actionButton;
}

- (void)_downloadPluginForRow:(NSInteger)row {
  NSButton *actionButton = [self _actionButtonForRow:row];
  actionButton.enabled = NO;
  actionButton.title = NSLocalizedString(@"PLUGIN_BROWSER_ACTION_DOWNLOAD_IN_PROGRESS", "Label for the button when a download is in progress!");
  
  MPPluginRepositoryItem *item = self.repositoryItems[row];
  NSURL *url = item.downloadURL;
  NSURLSessionDownloadTask *task = [NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL * _Nullable location, NSURLResponse * _Nullable response, NSError * _Nullable error) {
    NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse*)response;
    NSString *title = NSLocalizedString(@"PLUGIN_BROWSER_ACTION_RETRY_FAILED_DOWNLOAD", "Label for the button when a download did not succeed");
    if(httpResponse.statusCode == 200 && location != nil) {
      NSURL *downloadFolderURL = [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
      NSURL *fileURL = [downloadFolderURL URLByAppendingPathComponent:httpResponse.suggestedFilename];
      if([fileURL checkResourceIsReachableAndReturnError:&error]) {
        title = NSLocalizedString(@"PLUGIN_BROWSER_ACTION_SHOW_DOWNLOADED_FILE", "Label for the button to show a downloaded file");
        [self.downloadedItems addObject:item.bundleIdentifier];
      }
      else if([NSFileManager.defaultManager moveItemAtURL:location toURL:fileURL error:&error]) {
        title = NSLocalizedString(@"PLUGIN_BROWSER_ACTION_SHOW_DOWNLOADED_FILE", "Label for the button to show a downloaded file");
        [self.downloadedItems addObject:item.bundleIdentifier];
      }
      else {
        // more error handling
      }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      NSButton *actionButton = [self _actionButtonForRow:row];
      actionButton.title = title;
      actionButton.enabled = YES;
    });
  }];
  [task resume];
}
@end
