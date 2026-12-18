//
//  MPWorkflowSettingsController.m
//  MacPass
//
//  Created by Michael Starke on 30.07.13.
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

#import "MPWorkflowPreferencesController.h"

#import "MPSettingsHelper.h"
#import "MPPreferencesWindowController.h"
#import "vault_ui.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#define WORKFLOW_STRING(key, english) VAULT_UI_STRING(@"WorkflowPreferences", key, english)

@interface MPWorkflowPreferencesController ()

@property (strong) NSPopUpButton *browserPopup;
@property (strong) NSPopUpButton *doubleClickURLPopup;
@property (strong) NSPopUpButton *doubleClickTitlePopup;
@property (strong) NSButton *updatePasswordOnTemplateEntriesCheckButton;
@property (strong) NSButton *generatePasswordOnEntriesCheckButton;
@property (strong) NSButton *hideAfterCopyToClipboardCheckButton;
@property (strong) NSButton *focusSearchAfterUnlockCheckButton;

- (IBAction)_showCustomBrowserSelection:(id)sender;

@end

@implementation MPWorkflowPreferencesController

/*
 * box_with_checkbox — a titled box holding a single checkbox, 20 points
 * in from each side.
 *
 * Inputs:
 *   title    — the box's title
 *   checkbox — the checkbox
 *
 * Output: the box.
 */
static NSBox *
box_with_checkbox(NSString *title, NSButton *checkbox)
{
  NSBox *box = preferences_box(title);
  NSView *content = box.contentView;
  [checkbox setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [content addSubview:checkbox];
  [NSLayoutConstraint activateConstraints:@[
    [checkbox.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
    [checkbox.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:checkbox.trailingAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:checkbox.bottomAnchor constant:20],
  ]];
  return box;
}

/*
 * row_label — the label in front of one of the tab's pop-up menus.
 *
 * Inputs:
 *   text — the label's text
 *
 * Output: the label, set up for Auto Layout.
 */
static NSTextField *
row_label(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * popup — a pop-up menu of the given choices, chosen by index.
 *
 * Inputs:
 *   titles — the choices' titles, in menu order
 *
 * Output: the pop-up button, set up for Auto Layout.
 */
static NSPopUpButton *
popup(NSArray<NSString *> *titles)
{
  NSPopUpButton *button = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [button addItemsWithTitles:titles];
  return button;
}

/*
 * loadView — builds the Workflow tab (what MacPass's WorkflowPreferences
 * interface file held): boxes for the browser that opens URLs, what a
 * double-click in the entry table does, password generation for new
 * entries, hiding after copying, and focusing search after unlocking.
 * viewDidLoad binds the controls and fills the browser menu.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 449, 486)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  /* URLs */
  NSBox *url_box = preferences_box(WORKFLOW_STRING(@"8Z8-mS-hfg.title", @"URLs"));
  NSView *url_content = url_box.contentView;
  NSTextField *browser_label = row_label(WORKFLOW_STRING(@"soD-wI-YOH.title", @"Open URLs in:"));
  browser_label.enabled = NO;
  [browser_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.browserPopup = popup(@[]);
  [url_content addSubview:browser_label];
  [url_content addSubview:self.browserPopup];
  [NSLayoutConstraint activateConstraints:@[
    [browser_label.leadingAnchor constraintEqualToAnchor:url_content.leadingAnchor constant:20],
    [browser_label.firstBaselineAnchor constraintEqualToAnchor:self.browserPopup.firstBaselineAnchor],
    [self.browserPopup.leadingAnchor constraintEqualToAnchor:browser_label.trailingAnchor constant:8],
    [self.browserPopup.topAnchor constraintEqualToAnchor:url_content.topAnchor constant:20],
    [url_content.bottomAnchor constraintEqualToAnchor:self.browserPopup.bottomAnchor constant:20],
    [url_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.browserPopup.trailingAnchor constant:20],
  ]];

  /* Entry Table */
  NSBox *table_box = preferences_box(WORKFLOW_STRING(@"2.title", @"Entry Table"));
  [table_box setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [table_box setContentHuggingPriority:500 forOrientation:NSLayoutConstraintOrientationVertical];
  NSView *table_content = table_box.contentView;
  NSTextField *url_label = row_label(WORKFLOW_STRING(@"10.title", @"Double-click on URL:"));
  NSTextField *title_label = row_label(WORKFLOW_STRING(@"37.title", @"Double-click on Title:"));
  title_label.enabled = NO;
  self.doubleClickURLPopup = popup(@[ WORKFLOW_STRING(@"16.title", @"Copies URL"),
                                      WORKFLOW_STRING(@"17.title", @"Opens URL") ]);
  [self.doubleClickURLPopup setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationVertical];
  self.doubleClickTitlePopup = popup(@[ WORKFLOW_STRING(@"44.title", @"Opens Inspector"),
                                        WORKFLOW_STRING(@"43.title", @"Is Ignored") ]);
  for(NSView *subview in @[ url_label, title_label, self.doubleClickURLPopup, self.doubleClickTitlePopup ]) {
    [table_content addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [self.doubleClickURLPopup.topAnchor constraintEqualToAnchor:table_content.topAnchor constant:20],
    [self.doubleClickURLPopup.leadingAnchor constraintEqualToAnchor:url_label.trailingAnchor constant:8],
    [table_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.doubleClickURLPopup.trailingAnchor constant:20],
    [url_label.leadingAnchor constraintEqualToAnchor:table_content.leadingAnchor constant:20],
    [url_label.firstBaselineAnchor constraintEqualToAnchor:self.doubleClickURLPopup.firstBaselineAnchor],
    [self.doubleClickTitlePopup.topAnchor constraintEqualToAnchor:self.doubleClickURLPopup.bottomAnchor constant:10],
    [self.doubleClickTitlePopup.leadingAnchor constraintEqualToAnchor:self.doubleClickURLPopup.leadingAnchor],
    [self.doubleClickTitlePopup.leadingAnchor constraintEqualToAnchor:title_label.trailingAnchor constant:8],
    [table_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.doubleClickTitlePopup.trailingAnchor constant:20],
    [table_content.bottomAnchor constraintEqualToAnchor:self.doubleClickTitlePopup.bottomAnchor constant:20],
    [title_label.leadingAnchor constraintEqualToAnchor:table_content.leadingAnchor constant:20],
    [title_label.firstBaselineAnchor constraintEqualToAnchor:self.doubleClickTitlePopup.firstBaselineAnchor],
  ]];

  /* New Entries */
  NSBox *entries_box = preferences_box(WORKFLOW_STRING(@"Xvt-tP-TbR.title", @"New Entries"));
  [entries_box setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSView *entries_content = entries_box.contentView;
  self.updatePasswordOnTemplateEntriesCheckButton = preferences_checkbox(WORKFLOW_STRING(@"RaM-t2-DVR.title", @"Generate password for entries created from templates"));
  self.generatePasswordOnEntriesCheckButton = preferences_checkbox(WORKFLOW_STRING(@"iCq-mG-p81.title", @"Generate password for new entries"));
  for(NSButton *check_box in @[ self.updatePasswordOnTemplateEntriesCheckButton, self.generatePasswordOnEntriesCheckButton ]) {
    [check_box setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [entries_content addSubview:check_box];
  }
  [NSLayoutConstraint activateConstraints:@[
    [self.updatePasswordOnTemplateEntriesCheckButton.topAnchor constraintEqualToAnchor:entries_content.topAnchor constant:20],
    [self.updatePasswordOnTemplateEntriesCheckButton.leadingAnchor constraintEqualToAnchor:entries_content.leadingAnchor constant:20],
    [entries_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.updatePasswordOnTemplateEntriesCheckButton.trailingAnchor constant:20],
    [self.generatePasswordOnEntriesCheckButton.topAnchor constraintEqualToAnchor:self.updatePasswordOnTemplateEntriesCheckButton.bottomAnchor constant:6],
    [self.generatePasswordOnEntriesCheckButton.leadingAnchor constraintEqualToAnchor:self.updatePasswordOnTemplateEntriesCheckButton.leadingAnchor],
    [entries_content.trailingAnchor constraintGreaterThanOrEqualToAnchor:self.generatePasswordOnEntriesCheckButton.trailingAnchor constant:20],
    [entries_content.bottomAnchor constraintEqualToAnchor:self.generatePasswordOnEntriesCheckButton.bottomAnchor constant:20],
  ]];

  /* Clipboard and Search */
  self.hideAfterCopyToClipboardCheckButton = preferences_checkbox(WORKFLOW_STRING(@"1Vr-nY-Ogv.title", @"Hide application after copying to clipboard"));
  NSBox *clipboard_box = box_with_checkbox(WORKFLOW_STRING(@"Kff-Xp-hAT.title", @"Clipboard"), self.hideAfterCopyToClipboardCheckButton);
  [clipboard_box setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  self.focusSearchAfterUnlockCheckButton = preferences_checkbox(WORKFLOW_STRING(@"I0s-iS-0Sc.title", @"Focus search after unlocking database"));
  NSBox *search_box = box_with_checkbox(WORKFLOW_STRING(@"CLc-Vg-aWg.title", @"Search"), self.focusSearchAfterUnlockCheckButton);

  NSArray<NSBox *> *boxes = @[ url_box, table_box, entries_box, clipboard_box, search_box ];
  NSMutableArray<NSLayoutConstraint *> *constraints = [[NSMutableArray alloc] init];
  NSLayoutYAxisAnchor *above = view.topAnchor;
  CGFloat gap = 20;
  for(NSBox *box in boxes) {
    [view addSubview:box];
    [constraints addObjectsFromArray:@[
      [box.topAnchor constraintEqualToAnchor:above constant:gap],
      [box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
      [view.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:20],
    ]];
    above = box.bottomAnchor;
    gap = 8;
  }
  [constraints addObject:[view.bottomAnchor constraintEqualToAnchor:above constant:20]];
  [NSLayoutConstraint activateConstraints:constraints];
  self.view = view;
}

- (void)viewDidLoad {
  NSUserDefaultsController *defaultsController = NSUserDefaultsController.sharedUserDefaultsController;
  
  [self.doubleClickURLPopup bind:NSSelectedIndexBinding
                        toObject:defaultsController
                     withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyDoubleClickURLAction]
                         options:nil];
  [self.doubleClickTitlePopup bind:NSSelectedIndexBinding
                          toObject:defaultsController
                       withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyDoubleClickTitleAction]
                           options:nil];
  [self.updatePasswordOnTemplateEntriesCheckButton bind:NSValueBinding
                                               toObject:defaultsController
                                            withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyUpdatePasswordOnTemplateEntries]
                                                options:nil];
  [self.generatePasswordOnEntriesCheckButton bind:NSValueBinding
                                         toObject:defaultsController
                                      withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyGeneratePasswordForNewEntires]
                                          options:nil];
  [self.hideAfterCopyToClipboardCheckButton bind:NSValueBinding
                                        toObject:defaultsController
                                     withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyHideAfterCopyToClipboard]
                                         options:nil];
  [self.focusSearchAfterUnlockCheckButton bind:NSValueBinding
                                      toObject:defaultsController
                                   withKeyPath:[MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyFocusSearchAfterUnlock]
                                       options:nil];
  [self _updateBrowserSelection];
}

#pragma mark MPSettingsTab Protocol
- (NSString *)identifier {
  return @"WorkflowSettings";
}

- (NSImage *)image {
  return [NSImage imageNamed:NSImageNameAdvanced];
}

- (NSString *)label {
  return NSLocalizedString(@"WORKFLOW_SETTINGS", "Label for the workflow settings tab");
}

- (void)willShowTab {
  [self _updateBrowserSelection];
}

#pragma mark Actions
- (void)_selectBrowser:(id)sender {
  NSString *browserBundleId = [sender representedObject];
  if(nil == browserBundleId) {
    [NSUserDefaults.standardUserDefaults removeObjectForKey:kMPSettingsKeyBrowserBundleId];
  }
  else {
    [NSUserDefaults.standardUserDefaults setObject:browserBundleId forKey:kMPSettingsKeyBrowserBundleId];
  }
  [self _updateBrowserSelection];
}

- (void)_showCustomBrowserSelection:(id)sender {
  NSOpenPanel *openPanel = [NSOpenPanel openPanel];
  NSURL *applicationURL = [NSFileManager.defaultManager URLsForDirectory:NSApplicationDirectory inDomains:NSLocalDomainMask].firstObject;
  openPanel.directoryURL = applicationURL;
  openPanel.allowsMultipleSelection = NO;
  openPanel.canChooseDirectories = NO;
  openPanel.canChooseFiles = YES;
  openPanel.prompt = NSLocalizedString(@"SELECT_DEFAULT_BROWSER_OPEN_PANEL_SELECT_BUTTON", "Label for the select browser button on the open panel for selecting which browser to use for opening URLs");
  openPanel.message = NSLocalizedString(@"SELECT_DEFAULT_BROWSER_OPEN_PANEL_MESSAGE", "Message on the open panel for selecting which browser to use for opening URLs");
  openPanel.allowedContentTypes = @[ UTTypeApplicationBundle ];
  
  [openPanel beginSheetModalForWindow:self.view.window completionHandler:^(NSInteger result) {
    if(result == NSModalResponseOK) {
      // TODO: Autorelease pool?
      NSMenuItem *customBrowser = [[NSMenuItem alloc] init];
      customBrowser.representedObject = [NSBundle bundleWithPath:openPanel.URL.path].bundleIdentifier;
      [self _selectBrowser:customBrowser];
    }
    else {
      /* Reset the selection if the user cancels */
      [self _updateBrowserSelection];
    }
  }];
}

#pragma mark Helper
- (void)_updateBrowserSelection {
  /* Use a delegate ? */
  NSMenu *browserMenu = [[NSMenu alloc] init];
  self.browserPopup.menu = browserMenu;
  
  NSMenuItem *defaultItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"DEFAULT_BROWSER", "Default Browser")
                                                       action:@selector(_selectBrowser:)
                                                keyEquivalent:@""];
  defaultItem.target = self;
  [browserMenu addItem:defaultItem];
  
  NSString *currentDefaultBrowser = [NSUserDefaults.standardUserDefaults objectForKey:kMPSettingsKeyBrowserBundleId];
  NSMenuItem *selectedItem = defaultItem;
  
  [browserMenu addItem:[NSMenuItem separatorItem]];
  
  for(NSString *bundleIdentifier in [self _bundleIdentifierForHTTPS]) {
    NSString *bundlePath = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundleIdentifier].path;
    NSString *browserName = [NSFileManager.defaultManager displayNameAtPath:bundlePath];
    if(nil == bundlePath || nil == browserName) {
      continue; // Skip missing Applications
    }
    NSMenuItem *browserItem = [[NSMenuItem alloc] initWithTitle:browserName
                                                         action:@selector(_selectBrowser:)
                                                  keyEquivalent:@""];
    browserItem.representedObject = bundleIdentifier;
    browserItem.target = self;
    [browserMenu addItem:browserItem];
    
    if ([bundleIdentifier isEqualToString:currentDefaultBrowser]) {
      selectedItem = browserItem;
    }
  }
  
  if(browserMenu.itemArray.count > 2) {
    [browserMenu addItem:[NSMenuItem separatorItem]];
  }
  
  if(currentDefaultBrowser != nil && selectedItem == defaultItem) {
    NSString *bundlePath = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:currentDefaultBrowser].path;
    if(bundlePath != nil) {
      NSString *browserName = [NSFileManager.defaultManager displayNameAtPath:bundlePath];
      NSMenuItem *browserItem = [[NSMenuItem alloc] initWithTitle:browserName
                                                           action:@selector(_selectBrowser:)
                                                    keyEquivalent:@""];
      browserItem.representedObject = currentDefaultBrowser;
      browserItem.target = self;
      [browserMenu addItem:browserItem];
      
      selectedItem = browserItem;
    }
  }
  
  NSMenuItem *selectOtherBrowserItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"OTHER_BROWSER", "Select Browser")
                                                                  action:@selector(_showCustomBrowserSelection:)
                                                           keyEquivalent:@""];
  selectOtherBrowserItem.target = self;
  [browserMenu addItem:selectOtherBrowserItem];
  [self.browserPopup selectItem:selectedItem];
}

/*
 * _bundleIdentifierForHTTPS — the bundle identifiers of the apps that can
 * open https URLs, each once.
 *
 * Inputs: none
 * Output: the bundle identifiers, in Launch Services' order.
 */
- (NSArray *)_bundleIdentifierForHTTPS {
  NSArray<NSURL *> *appURLs = [NSWorkspace.sharedWorkspace URLsForApplicationsToOpenURL:[NSURL URLWithString:@"https:"]];
  NSMutableOrderedSet<NSString *> *browserBundles = [[NSMutableOrderedSet alloc] init];
  for(NSURL *appURL in appURLs) {
    NSString *bundleIdentifier = [NSBundle bundleWithURL:appURL].bundleIdentifier;
    if(bundleIdentifier != nil) {
      [browserBundles addObject:bundleIdentifier];
    }
  }
  return browserBundles.array;
}

@end
