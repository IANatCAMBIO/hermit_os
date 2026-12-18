//
//  MPPluginSettingsController.m
//  MacPass
//
//  Created by Michael Starke on 09/11/15.
//  Copyright © 2015 HicknHack Software GmbH. All rights reserved.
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

#import "MPPluginPreferencesController.h"
#import "MPExtendedTableCellView.h"
#import "MPPluginHost.h"
#import "MPPlugin.h"
#import "MPPlugin_Private.h"
#import "MPPluginConstants.h"
#import "MPPluginRepositoryBrowserViewController.h"

#import "MPConstants.h"
#import "MPSettingsHelper.h"

#import "NSApplication+MPAdditions.h"
#import "MPPreferencesWindowController.h"
#import "vault_ui.h"

#import <Foundation/Foundation.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#define PLUGIN_STRING(key, english) VAULT_UI_STRING(@"PluginPreferences", key, english)

static NSString *const plugin_column_identifier = @"PluginColumn";

typedef NS_ENUM(NSUInteger, MPPluginSegmentType) {
  MPAddPluginSegment = 0,
  MPRemovePluginSegment = 1
};

@interface MPPluginPreferencesController () <NSTableViewDataSource, NSTableViewDelegate>

@property (strong) NSButton *allowRemoteConnectionCheckButton;
@property (strong) NSTableView *pluginTableView;
@property (strong) NSView *settingsView;
@property (strong) NSView *fallbackSettingsView;
@property (strong) NSTextField *fallbackDescriptionTextField;
@property (strong) NSButton *loadInsecurePlugsinCheckButton;
@property (strong) NSSegmentedControl *addRemovePluginsControl;
@property (strong) NSButton *forceIncompatiblePluginsCheckButton;

@end

@implementation MPPluginPreferencesController

/*
 * loadView — builds the Plugins tab (what MacPass's PluginPreferences
 * interface file held): the remote plugin information, unsecure and
 * incompatible plugin checkboxes on top; the list of plugins beside a box
 * that shows the selected plugin's settings; add and remove buttons below
 * the list and the button to browse available plugins. The fallback view
 * with a plugin's description or error is built here too, but only goes
 * into the settings box when a plugin without settings is selected.
 * viewDidLoad binds the controls.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 607, 542)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  self.allowRemoteConnectionCheckButton = preferences_checkbox(PLUGIN_STRING(@"uHR-uL-Ddm.title", @"Download current Plugin information"));
  [self.allowRemoteConnectionCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *remote_note = preferences_note(PLUGIN_STRING(@"i3S-9b-Bpf.title", @"If enabled, a remote connection is established to macpass.app"), 328);
  remote_note.selectable = YES;

  self.loadInsecurePlugsinCheckButton = preferences_checkbox(PLUGIN_STRING(@"C4B-6z-ZqX.title", @"Load unsecure Plugins"));
  NSTextField *insecure_note = preferences_note(PLUGIN_STRING(@"2bX-8S-9XM.title", @"If enabled, Plugins without proper signatures will be allowed to load. Keep in mind, that Plugins have full access to your data! Changes take affect on restart."), 567);
  [insecure_note setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];

  self.forceIncompatiblePluginsCheckButton = preferences_checkbox(PLUGIN_STRING(@"yak-fS-jtA.title", @"Force loading of incompatible Plugins"));
  [self.forceIncompatiblePluginsCheckButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  /* The plugin list */
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:plugin_column_identifier];
  column.width = 107;
  column.minWidth = 40;
  column.maxWidth = 1000;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  self.pluginTableView = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 148, 322)];
  [self.pluginTableView addTableColumn:column];
  self.pluginTableView.headerView = nil;
  self.pluginTableView.rowHeight = 35;
  self.pluginTableView.usesAutomaticRowHeights = YES;
  self.pluginTableView.intercellSpacing = NSMakeSize(3, 2);
  self.pluginTableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  self.pluginTableView.allowsColumnReordering = NO;
  self.pluginTableView.allowsColumnResizing = NO;
  self.pluginTableView.allowsColumnSelection = YES;
  self.pluginTableView.allowsMultipleSelection = NO;
  self.pluginTableView.allowsExpansionToolTips = YES;
  [self.pluginTableView setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSScrollView *table_scroll = [[NSScrollView alloc] init];
  table_scroll.translatesAutoresizingMaskIntoConstraints = NO;
  table_scroll.borderType = NSBezelBorder;
  table_scroll.hasVerticalScroller = YES;
  table_scroll.autohidesScrollers = YES;
  table_scroll.documentView = self.pluginTableView;

  /* The selected plugin's settings */
  NSBox *settings_box = preferences_box(nil);
  self.settingsView = settings_box.contentView;

  self.fallbackSettingsView = [[NSView alloc] init];
  self.fallbackSettingsView.translatesAutoresizingMaskIntoConstraints = NO;
  self.fallbackDescriptionTextField = [NSTextField wrappingLabelWithString:@""];
  self.fallbackDescriptionTextField.translatesAutoresizingMaskIntoConstraints = NO;
  self.fallbackDescriptionTextField.selectable = NO;
  self.fallbackDescriptionTextField.preferredMaxLayoutWidth = 327;
  [self.fallbackDescriptionTextField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [self.fallbackDescriptionTextField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [self.fallbackSettingsView addSubview:self.fallbackDescriptionTextField];
  [NSLayoutConstraint activateConstraints:@[
    [self.fallbackDescriptionTextField.topAnchor constraintEqualToAnchor:self.fallbackSettingsView.topAnchor constant:20],
    [self.fallbackDescriptionTextField.leadingAnchor constraintEqualToAnchor:self.fallbackSettingsView.leadingAnchor constant:20],
    [self.fallbackSettingsView.trailingAnchor constraintEqualToAnchor:self.fallbackDescriptionTextField.trailingAnchor constant:20],
    [self.fallbackSettingsView.bottomAnchor constraintGreaterThanOrEqualToAnchor:self.fallbackDescriptionTextField.bottomAnchor constant:20],
  ]];

  self.addRemovePluginsControl = [NSSegmentedControl segmentedControlWithImages:@[ [NSImage imageNamed:NSImageNameAddTemplate],
                                                                                   [NSImage imageNamed:NSImageNameRemoveTemplate] ]
                                                                   trackingMode:NSSegmentSwitchTrackingMomentary
                                                                         target:self
                                                                         action:@selector(addOrRemovePlugin:)];
  self.addRemovePluginsControl.translatesAutoresizingMaskIntoConstraints = NO;
  self.addRemovePluginsControl.segmentStyle = NSSegmentStyleRounded;
  [self.addRemovePluginsControl setWidth:24 forSegment:MPAddPluginSegment];
  [self.addRemovePluginsControl setWidth:32 forSegment:MPRemovePluginSegment];
  [self.addRemovePluginsControl setTag:MPRemovePluginSegment forSegment:MPRemovePluginSegment];
  [self.addRemovePluginsControl setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *browse_button = [NSButton buttonWithTitle:PLUGIN_STRING(@"sqO-8H-n1y.title", @"Browse Available Plugins…")
                                               target:self
                                               action:@selector(browsePlugins:)];
  browse_button.translatesAutoresizingMaskIntoConstraints = NO;
  browse_button.lineBreakMode = NSLineBreakByTruncatingTail;
  [browse_button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  for(NSView *subview in @[ self.allowRemoteConnectionCheckButton, remote_note, self.loadInsecurePlugsinCheckButton, insecure_note,
                            self.forceIncompatiblePluginsCheckButton, table_scroll, settings_box, self.addRemovePluginsControl, browse_button ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [self.allowRemoteConnectionCheckButton.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [self.allowRemoteConnectionCheckButton.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.allowRemoteConnectionCheckButton.trailingAnchor constant:20],
    [remote_note.topAnchor constraintEqualToAnchor:self.allowRemoteConnectionCheckButton.bottomAnchor constant:8],
    [remote_note.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:remote_note.trailingAnchor constant:20],
    [self.loadInsecurePlugsinCheckButton.topAnchor constraintEqualToAnchor:remote_note.bottomAnchor constant:8],
    [self.loadInsecurePlugsinCheckButton.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.loadInsecurePlugsinCheckButton.trailingAnchor constant:20],
    [insecure_note.topAnchor constraintEqualToAnchor:self.loadInsecurePlugsinCheckButton.bottomAnchor constant:8],
    [insecure_note.leadingAnchor constraintEqualToAnchor:self.loadInsecurePlugsinCheckButton.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:insecure_note.trailingAnchor constant:20],
    [self.forceIncompatiblePluginsCheckButton.topAnchor constraintEqualToAnchor:insecure_note.bottomAnchor constant:16],
    [self.forceIncompatiblePluginsCheckButton.leadingAnchor constraintEqualToAnchor:self.loadInsecurePlugsinCheckButton.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.forceIncompatiblePluginsCheckButton.trailingAnchor constant:20],
    [table_scroll.topAnchor constraintEqualToAnchor:self.forceIncompatiblePluginsCheckButton.bottomAnchor constant:8],
    [table_scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [table_scroll.widthAnchor constraintEqualToConstant:150],
    [table_scroll.heightAnchor constraintGreaterThanOrEqualToConstant:150],
    [settings_box.topAnchor constraintEqualToAnchor:table_scroll.topAnchor],
    [settings_box.bottomAnchor constraintEqualToAnchor:table_scroll.bottomAnchor],
    [settings_box.leadingAnchor constraintEqualToAnchor:table_scroll.trailingAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:settings_box.trailingAnchor constant:20],
    [self.addRemovePluginsControl.topAnchor constraintEqualToAnchor:table_scroll.bottomAnchor constant:8],
    [self.addRemovePluginsControl.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:self.addRemovePluginsControl.bottomAnchor constant:20],
    [browse_button.topAnchor constraintEqualToAnchor:settings_box.bottomAnchor constant:20],
    [browse_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.addRemovePluginsControl.trailingAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:browse_button.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:browse_button.bottomAnchor constant:20],
  ]];
  self.view = view;
}

/*
 * plugin_cell_view — a cell for the plugin list: the plugin's name over
 * its version in the small font (the cell MacPass's interface file held
 * as the list's prototype).
 *
 * Inputs: none
 * Output: the cell view, identified as the list's column so the table
 * reuses it.
 */
- (MPExtendedTableCellView *)plugin_cell_view {
  MPExtendedTableCellView *cell = [[MPExtendedTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 116, 35)];
  cell.identifier = plugin_column_identifier;

  NSTextField *name_field = [NSTextField wrappingLabelWithString:@""];
  name_field.translatesAutoresizingMaskIntoConstraints = NO;
  name_field.selectable = NO;
  name_field.preferredMaxLayoutWidth = 112;
  [name_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [name_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSTextField *version_field = [NSTextField wrappingLabelWithString:@""];
  version_field.translatesAutoresizingMaskIntoConstraints = NO;
  version_field.selectable = NO;
  version_field.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  version_field.preferredMaxLayoutWidth = 112;
  [version_field setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [version_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  [cell addSubview:name_field];
  [cell addSubview:version_field];
  cell.textField = name_field;
  cell.addionalTextField = version_field;
  [NSLayoutConstraint activateConstraints:@[
    [name_field.topAnchor constraintEqualToAnchor:cell.topAnchor],
    [name_field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
    [cell.trailingAnchor constraintEqualToAnchor:name_field.trailingAnchor constant:2],
    [version_field.topAnchor constraintEqualToAnchor:name_field.bottomAnchor constant:2],
    [version_field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
    [cell.trailingAnchor constraintEqualToAnchor:version_field.trailingAnchor constant:2],
    [cell.bottomAnchor constraintEqualToAnchor:version_field.bottomAnchor constant:2],
  ]];
  return cell;
}

- (NSString *)identifier {
  return @"Plugins";
}

- (NSImage *)image {
  return [NSWorkspace.sharedWorkspace iconForContentType:UTTypeBundle];
}

- (NSString *)label {
  return NSLocalizedString(@"PLUGIN_SETTINGS", "Label for plugin settings tab");
}

- (void)viewDidLoad {
  self.pluginTableView.delegate = self;
  self.pluginTableView.dataSource = self;
  [self.addRemovePluginsControl setEnabled:NO forSegment:MPRemovePluginSegment];
  [self.loadInsecurePlugsinCheckButton bind:NSValueBinding
                                   toObject:NSUserDefaultsController.sharedUserDefaultsController
                                withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyLoadUnsecurePlugins]
                                    options:nil];
  [self.forceIncompatiblePluginsCheckButton bind:NSValueBinding
                                        toObject:NSUserDefaultsController.sharedUserDefaultsController
                                     withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyLoadIncompatiblePlugins]
                                         options:nil];
  [self.allowRemoteConnectionCheckButton bind:NSValueBinding
                                     toObject:NSUserDefaultsController.sharedUserDefaultsController
                                  withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyAllowRemoteFetchOfPluginRepository]
                                      options:nil];
  [self.pluginTableView registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
}

# pragma mark - TableView
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return [MPPluginHost sharedHost].plugins.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  MPPlugin *plugin = [self pluginForRow:row];
  MPExtendedTableCellView *view = [tableView makeViewWithIdentifier:tableColumn.identifier owner:nil];
  if(view == nil) {
    view = [self plugin_cell_view];
  }
  if(plugin.enabled) {
    view.textField.stringValue = plugin.name;
  }
  else {
    view.textField.stringValue = (plugin.errorMessage.length > 0
                                  ? [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_NAME_ERROR_%@", "Name for unloaded plugin with errors"), plugin.name]
                                  : [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_NAME_DISABLED_%@", "name for disabled unloaded plugin"), plugin.name]);
  }
  view.addionalTextField.stringValue = [NSString stringWithFormat:NSLocalizedString(@"PLUGIN_VERSION_%@", "Plugin version. Include a %@ placeholder for version string"), plugin.versionString];
  return view;
}

- (void)showSettingsForPlugin:(MPPlugin *)plugin {
  /* move old one regardless */
  [self.settingsView.subviews.firstObject removeFromSuperview];
  if(plugin.enabled) {
    if([plugin conformsToProtocol:@protocol(MPPluginSettings)]) {
      NSAssert([plugin respondsToSelector:@selector(settingsViewController)], @"Required getter for settings on plugins");
      NSViewController *viewController = ((id<MPPluginSettings>)plugin).settingsViewController;
      [self.settingsView addSubview:viewController.view];
      NSDictionary *dict = @{ @"view" : viewController.view,
                              @"table" : self.pluginTableView.enclosingScrollView };
      [self.view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[view]|" options:0 metrics:nil views:dict]];
      [self.view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[view]|" options:0 metrics:nil views:dict]];
    }
    else {
      [self _showInfoMessageForPlugin:plugin.localizedDescription];
    }
  }
  else if(nil != plugin) {
    if(plugin.errorMessage.length > 0) {
      [self _showInfoMessageForPlugin:plugin.errorMessage];
    }
    else {
      [self _showInfoMessageForPlugin:NSLocalizedString(@"PLUGIN_SETTINGS_GENERIC_ERROR_MESSAGE", "Generic message displayed if no details are know why a plugin was not loaded.")];
    }
  }
}

- (void)_showInfoMessageForPlugin:(NSString *)message {
  [self.settingsView addSubview:self.fallbackSettingsView];
  NSDictionary *dict = @{ @"view" : self.fallbackSettingsView,
                          @"table" : self.pluginTableView.enclosingScrollView };
  [self.view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[view]|" options:0 metrics:nil views:dict]];
  [self.view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|[view]|" options:0 metrics:nil views:dict]];
  self.fallbackDescriptionTextField.stringValue = message.length > 0 ? message : @"";
}

- (MPPlugin *)pluginForRow:(NSInteger)row {
  NSArray<MPPlugin __kindof *> *plugins = [MPPluginHost sharedHost].plugins;
  if(0 > row || (NSUInteger)row >= plugins.count) {
    return nil;
  }
  return plugins[row];
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  NSTableView *table = notification.object;
  if(table != self.pluginTableView) {
    return; // wrong tableview
  }
  MPPlugin *plugin = [self pluginForRow:table.selectedRow];
  [self.addRemovePluginsControl setEnabled:(nil != plugin) forSegment:MPRemovePluginSegment];
  [self showSettingsForPlugin:plugin];
}

- (NSDragOperation)tableView:(NSTableView *)tableView validateDrop:(id <NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)dropOperation {
  NSArray *arrayOfURLs = [[info draggingPasteboard] readObjectsForClasses:@[NSURL.class] options:nil];
  if(arrayOfURLs.count != 1) {
    return NO;
  }
  NSURL *pluginURL = arrayOfURLs.firstObject;
  if(!pluginURL.isFileURL) {
    return NO;
  }
  if(![pluginURL.lastPathComponent.pathExtension isEqualToString:MPPluginFileExtension]) {
    return NO;
  }
  [tableView setDropRow:-1 dropOperation:NSTableViewDropOn];
  return YES;
}

- (BOOL)tableView:(NSTableView *)tableView acceptDrop:(nonnull id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation {
  /* dispatch installation since we do not want to wait for the result */
  if(dropOperation != NSTableViewDropOn) {
    return NO;
  }
  NSPasteboard *draggingPasteboard = [info draggingPasteboard];
  NSArray *arrayOfURLs = [draggingPasteboard readObjectsForClasses:@[NSURL.class] options:nil];
  if(arrayOfURLs.count != 1) {
    return NO;
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [self _addPlugin:arrayOfURLs.firstObject];
  });
  return YES;
}

#pragma mark - Actions

- (IBAction)browsePlugins:(id)sender {
  [self presentViewControllerAsSheet:[[MPPluginRepositoryBrowserViewController alloc] init]];
}

- (IBAction)addOrRemovePlugin:(id)sender {
  if(sender != self.addRemovePluginsControl) {
    return;
  }
  switch(self.addRemovePluginsControl.selectedSegment) {
    case MPAddPluginSegment:
      [self showAddPluginPanel];
      break;
    case MPRemovePluginSegment:
      [self showRemovePluginAlert];
      break;
    default:
      break;
  }
}

- (void)showAddPluginPanel {
  NSOpenPanel *openPanel = [NSOpenPanel openPanel];
  openPanel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:MPPluginFileExtension] ];
  openPanel.allowsMultipleSelection = NO;
  openPanel.canChooseFiles = YES;
  openPanel.canChooseDirectories = NO;
  openPanel.prompt = NSLocalizedString(@"OPEN_BUTTON_ADD_PLUGIN_OPEN_PANEL", "Open button in the add plugin open panel");
  openPanel.message = NSLocalizedString(@"MESSAGE_ADD_PLUGIN_OPEN_PANEL", "Message in the add plugin open panel");
  [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse result) {
    if(result == NSModalResponseOK) {
      if(openPanel.URLs.count == 1) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 *  NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
          [self _addPlugin:openPanel.URLs.firstObject];
        });
      }
    }
  }];
}

- (void)_addPlugin:(NSURL *)bundleURL {
  NSError *error;
  if(![MPPluginHost.sharedHost installPluginAtURL:bundleURL error:&error]) {
    [NSApp presentError:error modalForWindow:self.view.window delegate:nil didPresentSelector:NULL contextInfo:NULL];
  }
  else {
    [self _showRestartAlert];
  }
}

- (void)showRemovePluginAlert {
  MPPlugin *plugin = [self pluginForRow:self.pluginTableView.selectedRow];
  if(!plugin) {
    return;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  alert.alertStyle = NSAlertStyleWarning;
  alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"ALERT_MESSAGE_TEXT_REALLY_UNINSTALL_PLUGIN_%@", "Alert message text to ask the user if he really want to uninstall the plugin. Include %@ placeholder for plugin name"), plugin.name];
  alert.informativeText = NSLocalizedString(@"ALERT_INFORMATIVE_TEXT_REALLY_UNINSTALL_PLUGIN", "Alert informative text to ask the user if he really want to uninstall the plugin");
  [alert addButtonWithTitle:NSLocalizedString(@"UNINSTALL", @"Uninstall plugin")];
  [alert addButtonWithTitle:NSLocalizedString(@"KEEP_PLUGIN", @"Do not install the plugin")];
  [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse returnCode) {
    if(returnCode == NSAlertFirstButtonReturn) {
      [self _removePlugin:plugin];
    }
  }];
}

- (void)_removePlugin:(MPPlugin *)plugin {
  NSError *error;
  if(![MPPluginHost.sharedHost uninstallPlugin:plugin error:&error]) {
    [NSApp presentError:error modalForWindow:self.view.window delegate:nil didPresentSelector:NULL contextInfo:NULL];
  }
  else {
    [self _showRestartAlert];
  }
}

- (void)_showRestartAlert {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.alertStyle = NSAlertStyleInformational;
  alert.messageText = NSLocalizedString(@"ALERT_MESSAGE_PLUGINS_CHANGED_SUGGEST_RESTART", "Alert message text when plugins or their settings change and require a restart");
  alert.informativeText = NSLocalizedString(@"ALERT_INFORMATIVE_TEXT_PLUGINS_CHANGED_SUGGEST_RESTART", "Alert informative text when plugins or their settings change and require a restart");
  [alert addButtonWithTitle:NSLocalizedString(@"RESTART", @"Restart")];
  [alert addButtonWithTitle:NSLocalizedString(@"KEEP_RUNNING", @"Do not restart MacPass")];
  [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse returnCode) {
    if(returnCode == NSAlertFirstButtonReturn) {
      [NSApp relaunchAfterDelay:3];
    }
  }];
}

@end
