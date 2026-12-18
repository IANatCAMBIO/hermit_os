//
//  MPContextBarViewController.m
//  MacPass
//
//  Created by Michael Starke on 16/12/13.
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

#import "MPContextBarViewController.h"

#import "KeePassKit/KeePassKit.h"

#import "MPDocument.h"
#import "MPFlagsHelper.h"
#import "MPEntrySearchContext.h"

#import "HNHUi/HNHUi.h"
#import "vault_ui.h"

#define BAR_STRING(key, english) VAULT_UI_STRING(@"ContextBar", key, english)

NSUInteger const MPContextBarViewControllerActiveFilterMenuItemTag = 1000;

typedef NS_ENUM(NSUInteger, MPContextTab) {
  MPContextTabFilter,
  MPContextTabTrash,
  MPContextTabHistory
};


@interface MPContextBarViewController ()

@property (strong) NSString *selectMenuItemTitle;
@property (strong) NSString *multipleMenuItemTitle;

@property (nonatomic, assign) MPContextTab activeTab;

/* History */
@property (weak) NSButton *exitHistoryButton;
/* Trash*/
@property (weak) NSButton *emptyTrashButton;

@end

/*
 * bar_label — the bold, dimmed caption at the start of a context bar
 * ("Search:", "Trash", "History").
 *
 * Inputs:
 *   title — the caption
 *
 * Output: the label, laid out by constraints.
 */
static NSTextField *
bar_label(NSString *title)
{
  NSTextField *label = [NSTextField labelWithString:title];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  label.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
  label.textColor = NSColor.disabledControlTextColor;
  label.lineBreakMode = NSLineBreakByClipping;
  label.automaticTextCompletionEnabled = NO;
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * filter_button — one of the search bar's toggles (Title, Username, ...):
 * a small, bold, recessed on/off button. Its action and tag are set by
 * -setup_controls.
 *
 * Inputs:
 *   title — the button's title
 *
 * Output: the button, on.
 */
static NSButton *
filter_button(NSString *title)
{
  NSButton *button = [NSButton buttonWithTitle:title target:nil action:NULL];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  [button setButtonType:NSButtonTypePushOnPushOff];
  button.bezelStyle = NSBezelStyleAccessoryBar;
  button.controlSize = NSControlSizeSmall;
  button.font = [NSFont boldSystemFontOfSize:12];
  button.state = NSControlStateValueOn;
  [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return button;
}

/*
 * bar_push_button — a small push button at the end of the trash or
 * history bar (Empty Trash, Restore Entry, Exit History), sent up the
 * responder chain.
 *
 * Inputs:
 *   title  — the button's title
 *   action — its action
 *
 * Output: the button, laid out by constraints.
 */
static NSButton *
bar_push_button(NSString *title, SEL action)
{
  NSButton *button = [NSButton buttonWithTitle:title target:nil action:action];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  button.controlSize = NSControlSizeSmall;
  button.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return button;
}

/*
 * bar_tab — a tab of the context bar: an item of a borderless tab view,
 * whose view is the bar's content.
 *
 * Inputs:
 *   identifier — the item's identifier
 *   label      — its label
 *
 * Output: the item; add the bar's controls to its view.
 */
static NSTabViewItem *
bar_tab(NSString *identifier, NSString *label)
{
  NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:identifier];
  item.label = label;
  item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 838, 30)];
  item.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  return item;
}

@implementation MPContextBarViewController

/*
 * loadView — builds the bar above the entry list that MacPass's
 * ContextBar interface file held: a tab view without tabs, one tab per
 * context — Filter (the search toggles and the special filter pop-up),
 * Trash (Empty Trash) and History (Restore Entry, Exit History). The
 * activeTab property picks the tab.
 *
 * Inputs: none
 * Output: none; sets self.view and the controls' properties.
 */
- (void)loadView {
  NSTabView *tabView = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 838, 30)];
  tabView.translatesAutoresizingMaskIntoConstraints = NO;
  tabView.tabViewType = NSNoTabsNoBorder;
  tabView.font = [NSFont systemFontOfSize:NSFont.systemFontSize];

  /* Filter */
  NSTabViewItem *filterTab = bar_tab(@"1", BAR_STRING(@"Ud6-Nz-6PS.label", @"Filter"));
  NSTextField *searchLabel = bar_label(BAR_STRING(@"7.title", @"Search:"));
  NSButton *titleButton = filter_button(BAR_STRING(@"53D-ne-nv6.title", @"Title"));
  NSButton *usernameButton = filter_button(BAR_STRING(@"jfQ-Jh-2gl.title", @"Username"));
  NSButton *passwordButton = filter_button(BAR_STRING(@"rvQ-4V-SsS.title", @"Password"));
  NSButton *urlButton = filter_button(BAR_STRING(@"92o-gN-Psj.title", @"URL"));
  NSButton *notesButton = filter_button(BAR_STRING(@"iDN-2E-hwt.title", @"Notes"));
  NSButton *everywhereButton = filter_button(BAR_STRING(@"WMK-bb-ESj.title", @"Everywhere"));
  NSPopUpButton *specialFilterPopUpButton = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(765, 5, 65, 19) pullsDown:NO];
  specialFilterPopUpButton.translatesAutoresizingMaskIntoConstraints = NO;
  specialFilterPopUpButton.bezelStyle = NSBezelStyleAccessoryBar;
  specialFilterPopUpButton.font = [NSFont boldSystemFontOfSize:12];
  specialFilterPopUpButton.autoenablesItems = NO;
  ((NSPopUpButtonCell *)specialFilterPopUpButton.cell).altersStateOfSelectedItem = NO;
  [specialFilterPopUpButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSStackView *filterStack = [[NSStackView alloc] initWithFrame:NSMakeRect(8, 0, 830, 30)];
  filterStack.translatesAutoresizingMaskIntoConstraints = NO;
  filterStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  filterStack.alignment = NSLayoutAttributeCenterY;
  [filterStack setHuggingPriority:NSLayoutPriorityDefaultLow - 0.00001 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [filterStack setHuggingPriority:NSLayoutPriorityDefaultLow - 0.00001 forOrientation:NSLayoutConstraintOrientationVertical];
  [filterStack setClippingResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSArray<NSView *> *leading = @[searchLabel, titleButton, usernameButton, passwordButton, urlButton, notesButton, everywhereButton];
  NSArray<NSNumber *> *priorities = @[@1000, @999, @998, @997, @996, @995, @1000];
  for(NSUInteger index = 0; index < leading.count; index++) {
    [filterStack addView:leading[index] inGravity:NSStackViewGravityLeading];
    [filterStack setVisibilityPriority:priorities[index].floatValue forView:leading[index]];
  }
  [filterStack addView:specialFilterPopUpButton inGravity:NSStackViewGravityTrailing];
  [filterStack setVisibilityPriority:NSStackViewVisibilityPriorityMustHold forView:specialFilterPopUpButton];
  filterStack.delegate = self;
  [filterTab.view addSubview:filterStack];
  [NSLayoutConstraint activateConstraints:@[
    [filterStack.leadingAnchor constraintEqualToAnchor:filterTab.view.leadingAnchor constant:8],
    [filterTab.view.trailingAnchor constraintEqualToAnchor:filterStack.trailingAnchor],
    [filterStack.topAnchor constraintEqualToAnchor:filterTab.view.topAnchor],
    [filterTab.view.bottomAnchor constraintEqualToAnchor:filterStack.bottomAnchor],
  ]];

  /* Trash */
  NSTabViewItem *trashTab = bar_tab(@"2", BAR_STRING(@"na6-h9-r9q.label", @"Trash"));
  NSButton *emptyTrashButton = bar_push_button(BAR_STRING(@"8Ok-oe-6AB.title", @"Empty Trash"), @selector(emptyTrash:));
  NSTextField *trashLabel = bar_label(BAR_STRING(@"8P1-Rp-sF4.title", @"Trash"));
  [trashLabel setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [trashTab.view addSubview:emptyTrashButton];
  [trashTab.view addSubview:trashLabel];
  [NSLayoutConstraint activateConstraints:@[
    [trashLabel.leadingAnchor constraintEqualToAnchor:trashTab.view.leadingAnchor constant:22],
    [trashTab.view.trailingAnchor constraintEqualToAnchor:emptyTrashButton.trailingAnchor constant:20],
    [trashLabel.centerYAnchor constraintEqualToAnchor:trashTab.view.centerYAnchor],
    [emptyTrashButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:trashTab.view.leadingAnchor constant:20],
    [trashTab.view.centerYAnchor constraintEqualToAnchor:emptyTrashButton.centerYAnchor],
    [emptyTrashButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:trashLabel.trailingAnchor constant:8],
  ]];
  trashTab.initialFirstResponder = emptyTrashButton;

  /* History */
  NSTabViewItem *historyTab = bar_tab(@"3", BAR_STRING(@"z4I-cp-nhf.label", @"History"));
  NSButton *exitHistoryButton = bar_push_button(BAR_STRING(@"ewQ-8F-e1E.title", @"Exit History"), @selector(hideEntryHistory:));
  NSButton *restoreButton = bar_push_button(BAR_STRING(@"UTg-y9-4DN.title", @"Restore Entry"), @selector(revertToHistoryEntry:));
  NSTextField *historyLabel = bar_label(BAR_STRING(@"ER3-Ic-v0N.title", @"History"));
  [historyLabel setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [historyTab.view addSubview:exitHistoryButton];
  [historyTab.view addSubview:restoreButton];
  [historyTab.view addSubview:historyLabel];
  [NSLayoutConstraint activateConstraints:@[
    [historyTab.view.centerYAnchor constraintEqualToAnchor:exitHistoryButton.centerYAnchor],
    [restoreButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:historyLabel.trailingAnchor constant:8],
    [exitHistoryButton.leadingAnchor constraintEqualToAnchor:restoreButton.trailingAnchor constant:8],
    [restoreButton.centerYAnchor constraintEqualToAnchor:historyTab.view.centerYAnchor],
    [historyLabel.centerYAnchor constraintEqualToAnchor:historyTab.view.centerYAnchor],
    [historyTab.view.trailingAnchor constraintEqualToAnchor:exitHistoryButton.trailingAnchor constant:20],
    [historyLabel.leadingAnchor constraintEqualToAnchor:historyTab.view.leadingAnchor constant:22],
  ]];
  historyTab.initialFirstResponder = exitHistoryButton;

  [tabView addTabViewItem:filterTab];
  [tabView addTabViewItem:trashTab];
  [tabView addTabViewItem:historyTab];

  self.titleButton = titleButton;
  self.usernameButton = usernameButton;
  self.passwordButton = passwordButton;
  self.urlButton = urlButton;
  self.notesButton = notesButton;
  self.everywhereButton = everywhereButton;
  self.specialFilterPopUpButton = specialFilterPopUpButton;
  self.emptyTrashButton = emptyTrashButton;
  self.exitHistoryButton = exitHistoryButton;
  self.view = tabView;
  [self setup_controls];
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * setup_controls — once the bar's views exist (what MacPass did in
 * -awakeFromNib): bind the shown tab to activeTab, give each filter
 * toggle its search flag and action, and fill the special filter pop-up.
 *
 * Inputs: none
 * Output: none.
 */
- (void)setup_controls {
  self.selectMenuItemTitle = NSLocalizedString(@"SELECT_FILTER_WITH_DOTS", "Menu displayed as popup selection for search options if no filter is selected");
  self.multipleMenuItemTitle = NSLocalizedString(@"MULTIPLE_FILTERS_ACTIVE_WITH_DOTS", "Menu displayed as popup selection for search options when multiple items are selected");
  
  [self.view bind:NSSelectedIndexBinding toObject:self withKeyPath:NSStringFromSelector(@selector(activeTab)) options:nil];
  
  /* Setup Filter Bar buttons and menu */
  NSInteger tags[] = { MPEntrySearchTitles, MPEntrySearchUsernames, MPEntrySearchPasswords, MPEntrySearchNotes, MPEntrySearchUrls, MPEntrySearchAllAttributes };
  NSArray<NSControl *> *buttons  = @[self.titleButton, self.usernameButton, self.passwordButton, self.notesButton, self.urlButton, self.everywhereButton ];
  for(NSUInteger iIndex = 0; iIndex < buttons.count; iIndex++) {
    buttons[iIndex].action = @selector(toggleSearchFlags:);
    buttons[iIndex].tag = tags[iIndex];
  }
  NSInteger specialTags[] = { MPEntrySearchDoublePasswords, MPEntrySearchExpiredEntries };
  NSArray *titles = @[ NSLocalizedString(@"SEARCH_DUPLICATE_PASSWORDS", "Search option: Find duplicate passwords"), NSLocalizedString(@"SEARCH_EXPIRED_ENTRIES", "Search option: Find expired entries") ];
  NSMenu *specialMenu = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"CUSTOM_SEARCH_FILTER_MENU", @"Title for menu for custom search filters")];
  [specialMenu addItemWithTitle:self.selectMenuItemTitle action:NULL keyEquivalent:@""];
  NSMenuItem *selectItem = specialMenu.itemArray.firstObject;
  selectItem.enabled = NO;
  selectItem.tag = MPEntrySearchNone;
  for(NSUInteger iIndex = 0; iIndex < (sizeof(specialTags)/sizeof(NSInteger)); iIndex++) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:titles[iIndex] action:@selector(toggleSearchFlags:) keyEquivalent:@""];
    item.tag = specialTags[iIndex];
    [specialMenu addItem:item];
  }
  self.specialFilterPopUpButton.menu = specialMenu;
  [self _updateFilterButtons];
}

#pragma mark MPDocument Notifications
- (void)registerNotificationsForDocument:(MPDocument *)document {
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_updateFilterButtons) name:MPDocumentDidChangeSearchFlags object:document];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didEnterSearch:) name:MPDocumentDidEnterSearchNotification object:document];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_showEntryHistory:) name:MPDocumentShowEntryHistoryNotification object:document];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didChangeCurrentItem:) name:MPDocumentCurrentItemChangedNotification object:document];
}

- (void)_didEnterSearch:(NSNotification *)notification {
  /* Select text if already visible */
  self.activeTab = MPContextTabFilter;
  [self _updateFilterButtons];
}

- (void)_showEntryHistory:(NSNotification *)notification {
  self.activeTab = MPContextTabHistory;
}

- (void)_didChangeCurrentItem:(NSNotification *)notification {
  MPDocument *document = notification.object;
  KPKGroup *group = document.selectedGroups.firstObject;
  BOOL showTrash = document.tree.metaData.useTrash && group.isTrash;
  if(showTrash && ! document.hasSearch) {
    self.activeTab = MPContextTabTrash;
  }
}

- (void)stackView:(NSStackView *)stackView willDetachViews:(NSArray<NSView *> *)views {
  for(NSView *view in views) {
    if([view isKindOfClass:NSButton.class]) {
      NSButton *button = (NSButton *)view;
      NSMenu *menu = self.specialFilterPopUpButton.menu;
      NSMenuItem *item = [menu itemWithTag:button.tag];
      if(item) {
        return; // no duplicates
      }
      item = [self _menuItemForButton:button];
      if(item) {
        if(menu.itemArray.count == 3) {
          [menu addItem:[NSMenuItem separatorItem]];
        }
        [menu addItem:item];
      }
    }
  }
  [self _updateFilterButtons];
}

- (void)stackView:(NSStackView *)stackView didReattachViews:(NSArray<NSView *> *)views {
  for(NSView *view in views) {
    if([view isKindOfClass:NSButton.class]) {
      NSButton *button = (NSButton *)view;
      NSMenu *menu = self.specialFilterPopUpButton.menu;
      NSMenuItem *item = [menu itemWithTag:button.tag];
      if(item) {
        [menu removeItem:item];
        if(menu.itemArray.count == 4) {
          [menu removeItemAtIndex:3];
        }
      }
    }
  }
  [self _updateFilterButtons];
}

#pragma mark UI Helper
- (void)_updateFilterButtons {
  MPDocument *document = self.windowController.document;
  MPEntrySearchFlags currentFlags = document.searchContext.searchFlags;
  self.notesButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchNotes, currentFlags));
  self.passwordButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchPasswords, currentFlags));
  self.titleButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchTitles, currentFlags));
  self.urlButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchUrls, currentFlags));
  self.usernameButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchUsernames, currentFlags));
  self.everywhereButton.state = HNHUIStateForBool(MPIsFlagSetInOptions(MPEntrySearchAllAttributes, currentFlags));
  NSMutableSet *activeTags = [[NSMutableSet alloc] init];
  for(NSMenuItem *item in self.specialFilterPopUpButton.menu.itemArray) {
    MPEntrySearchFlags flag = item.tag;
    if(flag == MPEntrySearchNone) {
      item.state = NSControlStateValueOff;
      item.enabled = NO;
      continue;
    }
    
    BOOL isActive = MPIsFlagSetInOptions(flag, currentFlags);
    if(isActive) {
      [activeTags addObject:@(flag)];
    }
    item.state = HNHUIStateForBool(isActive);
  }
  NSMenuItem *item = [self.specialFilterPopUpButton.menu itemWithTag:MPEntrySearchNone];
  if(activeTags.count > 1) {
    item.title = self.multipleMenuItemTitle;
    [self.specialFilterPopUpButton selectItemWithTag:MPEntrySearchNone];
  }
  else {
    item.title = self.selectMenuItemTitle;
    if(activeTags.count == 1) {
      NSInteger tag = [activeTags.anyObject integerValue];
      [self.specialFilterPopUpButton selectItemWithTag:tag];
    }
    else {
      [self.specialFilterPopUpButton selectItemWithTag:MPEntrySearchNone];
    }
  }
}

- (NSMenuItem *)_menuItemForButton:(NSButton *)button {
  NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:button.title action:@selector(toggleSearchFlags:) keyEquivalent:@""];
  item.tag = button.tag;
  return item;
}

@end
