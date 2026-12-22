//
//  MPToolbarDelegate.m
//  MacPass
//
//  Created by michael starke on 18.02.13.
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

#import "MPToolbarDelegate.h"

#import "MPToolbarButton.h"
#import "MPToolbarItem.h"
#import "MPContextButton.h"
#import "MPAddEntryContextMenuDelegate.h"
#import "MPEntryContextMenuDelegate.h"

#import "MPActionHelper.h"
#import "MPContextMenuHelper.h"
#import "MPIconHelper.h"

#import "MPDocumentWindowController.h"
#import "MPDocument.h"

#import "NSApplication+MPAdditions.h"
#import "MPAppDelegate.h"

NSString *const MPToolbarItemIdentifierLock         = @"TOOLBAR_LOCK";
NSString *const MPToolbarItemIdentifierAddGroup     = @"TOOLBAR_ADD_GROUP";
NSString *const MPToolbarItemIdentifierAddEntry     = @"TOOLBAR_ADD_ENTRY";
NSString *const MPToolbarItemIdentifierDelete       = @"TOOLBAR_DELETE";
NSString *const MPToolbarItemIdentifierAction       = @"TOOLBAR_ACTION";
NSString *const MPToolbarItemIdentifierInspector    = @"TOOLBAR_INSPECTOR";
NSString *const MPToolbarItemIdentifierSearch       = @"TOOLBAR_SEARCH";
NSString *const MPToolbarItemIdentifierCopyUsername = @"TOOLBAR_COPY_USERNAME";
NSString *const MPToolbarItemIdentifierCopyPassword = @"TOOLBAR_COPY_PASSWORD";
NSString *const MPToolbarItemIdentifierHistory      = @"TOOLBAR_HISTORY";
NSString *const MPToolbarItemIdentifierAutotype     = @"TOOLBAR_AUTOTYPE";

/* The search field's width in the toolbar; it shrinks below this, down to
 * the magnifying glass, when the window is too narrow. */
static const CGFloat search_field_width = 220.0;

@interface MPToolbarDelegate() {
  MPAddEntryContextMenuDelegate *_addEntryMenuDelegate;
  BOOL _didShowToolbarForSearch;
}

@property (strong) NSMutableDictionary *toolbarItems;
@property (strong) NSArray *toolbarIdentifiers;
@property (strong) NSArray *defaultToolbarIdentifiers;
@property (strong) NSDictionary *toolbarImages;
@property (weak) NSSearchField *searchField;

@end

@implementation MPToolbarDelegate

- (id)init {
  self = [super init];
  if (self) {
    _didShowToolbarForSearch = NO;
    _toolbarIdentifiers = @[ MPToolbarItemIdentifierAddEntry,
                             MPToolbarItemIdentifierDelete,
                             MPToolbarItemIdentifierAddGroup,
                             MPToolbarItemIdentifierAction,
                             MPToolbarItemIdentifierCopyPassword,
                             MPToolbarItemIdentifierCopyUsername,
                             NSToolbarFlexibleSpaceItemIdentifier,
                             MPToolbarItemIdentifierSearch,
                             MPToolbarItemIdentifierLock,
                             MPToolbarItemIdentifierInspector,
                             MPToolbarItemIdentifierHistory,
                             MPToolbarItemIdentifierAutotype ];
    _defaultToolbarIdentifiers = @[ MPToolbarItemIdentifierAddEntry,
                                    MPToolbarItemIdentifierDelete,
                                    MPToolbarItemIdentifierAddGroup,
                                    MPToolbarItemIdentifierAutotype,
                                    MPToolbarItemIdentifierAction,
                                    NSToolbarFlexibleSpaceItemIdentifier,
                                    MPToolbarItemIdentifierLock,
                                    MPToolbarItemIdentifierInspector,
                                    MPToolbarItemIdentifierSearch ];
    _toolbarImages = [self createToolbarImages];
    _toolbarItems = [[NSMutableDictionary alloc] initWithCapacity:[self.toolbarIdentifiers count]];
    _addEntryMenuDelegate = [[MPAddEntryContextMenuDelegate alloc] init];
  }
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}


- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)itemIdentifier willBeInsertedIntoToolbar:(BOOL)flag {
  NSToolbarItem *item = self.toolbarItems[itemIdentifier];
  if(!item) {
    if([itemIdentifier isEqualToString:MPToolbarItemIdentifierSearch]) {
      item = [self _searchItem];
      self.toolbarItems[itemIdentifier] = item;
      return item;
    }
    item = [[MPToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
    NSString *itemLabel = [self _localizedLabelForToolbarItemIdentifier:itemIdentifier];
    item.label = itemLabel;
    item.paletteLabel = itemLabel;
    
    if([itemIdentifier isEqualToString:MPToolbarItemIdentifierAction]) {
      NSPopUpButton *popupButton = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 50, 32) pullsDown:YES];
      popupButton.bezelStyle = NSBezelStyleToolbar;
      popupButton.focusRingType = NSFocusRingTypeNone;
      popupButton.title = @"";
      popupButton.imageScaling = NSImageScaleProportionallyDown;
      [popupButton sizeToFit];
      
      NSRect newFrame = popupButton.frame;
      newFrame.size.width += 20;
      
      NSMenu *menu = [[NSMenu alloc] init];
      NSMenuItem *actionImageItem = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
      actionImageItem.image = self.toolbarImages[MPToolbarItemIdentifierAction];
      [menu addItem:actionImageItem];
      NSArray *menuItems = [MPContextMenuHelper contextMenuItemsWithItems:MPContextMenuExtended|MPContextMenuShowGroupInOutline];
      for(NSMenuItem *item in menuItems) {
        [menu addItem:item];
      }
      NSMenuItem *menuRepresentation = [[NSMenuItem alloc] initWithTitle:itemLabel
                                                                  action:[self _actionForToolbarItemIdentifier:itemIdentifier]
                                                           keyEquivalent:@""];
      menuRepresentation.submenu = menu;
      
      popupButton.frame = newFrame;
      popupButton.menu = menu;
      menu.delegate = NSApp.mp_delegate.itemActionMenuDelegate;
      item.menuFormRepresentation = menuRepresentation;
      item.view = popupButton;
      item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh - 1;
    }
    else if( [itemIdentifier isEqualToString:MPToolbarItemIdentifierAddEntry]) {
      MPContextButton *button = [[MPContextButton alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
      button.action = [self _actionForToolbarItemIdentifier:itemIdentifier];
      NSImage *image = self.toolbarImages[itemIdentifier];
      image.size = NSMakeSize(16, 16);
      [button setImage:image];
      [button sizeToFit];
      
      NSMenu *menu = [[NSMenu alloc] init];
      [menu addItemWithTitle:NSLocalizedString(@"UNKNOWN_TOOLBAR_ITEM", @"") action:NULL keyEquivalent:@""];
      menu.delegate = _addEntryMenuDelegate;
      button.contextMenu = menu;
      
      NSRect fittingRect = button.frame;
      fittingRect.size.width = MAX( (CGFloat)32.0,fittingRect.size.width);
      button.frame = fittingRect;
      item.view = button;
      /* Create the Contextual Menu button */
      NSMenuItem *menuRepresentation = [[NSMenuItem alloc] initWithTitle:itemLabel
                                                                  action:[self _actionForToolbarItemIdentifier:itemIdentifier]
                                                           keyEquivalent:@""];
      item.menuFormRepresentation = menuRepresentation;
    }
    else {
      NSButton *button = [[MPToolbarButton alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
      NSImage *image = self.toolbarImages[itemIdentifier];
      image.size = NSMakeSize(16, 16);
      [button setImage:image];
      [button sizeToFit];
      button.action = [self _actionForToolbarItemIdentifier:itemIdentifier];
      
      NSRect fittingRect = [button frame];
      fittingRect.size.width = MAX( (CGFloat)32.0,fittingRect.size.width);
      button.frame = fittingRect;
      item.view = button;
      NSMenuItem *menuRepresentation = [[NSMenuItem alloc] initWithTitle:itemLabel
                                                                  action:[self _actionForToolbarItemIdentifier:itemIdentifier]
                                                           keyEquivalent:@""];
      item.menuFormRepresentation = menuRepresentation;
    }
    self.toolbarItems[itemIdentifier] = item;
  }
  return item;
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar*)toolbar {
  return self.defaultToolbarIdentifiers;
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar*)toolbar {
  return self.toolbarIdentifiers;
}

- (NSDictionary *)createToolbarImages {
  NSDictionary *imageDict = @{ MPToolbarItemIdentifierLock: [NSImage imageNamed:NSImageNameLockLockedTemplate],
                               MPToolbarItemIdentifierAddEntry: [MPIconHelper icon:MPIconAddEntry],
                               MPToolbarItemIdentifierAddGroup: [MPIconHelper icon:MPIconAddFolder],
                               MPToolbarItemIdentifierCopyUsername : [MPIconHelper icon:MPIconIdentity],
                               MPToolbarItemIdentifierCopyPassword : [MPIconHelper icon:MPIconPassword],
                               MPToolbarItemIdentifierDelete: [MPIconHelper icon:MPIconTrash],
                               MPToolbarItemIdentifierAction: [NSImage imageNamed:NSImageNameActionTemplate],
                               MPToolbarItemIdentifierInspector: [MPIconHelper icon:MPIconSidebar],
                               MPToolbarItemIdentifierHistory: [MPIconHelper icon:MPIconHistory],
                               MPToolbarItemIdentifierAutotype : [MPIconHelper icon:MPIconKeyboard]
  };
  return imageDict;
}


- (void)registerNotificationsForDocument:(MPDocument *)document {
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didExitSearch:) name:MPDocumentDidExitSearchNotification object:document];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didEnterSearch:) name:MPDocumentDidEnterSearchNotification object:document];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(forget_searches:) name:MPDocumentDidLockDatabaseNotification object:document];
}

/*
 * forget_searches: — the database locked: empty the search field's menu, which may hold a password
 * that was searched for.
 *
 * Inputs:
 *   notification — the lock (unused)
 */
- (void)forget_searches:(NSNotification *)notification {
  self.searchField.recentSearches = @[];
}

#pragma mark - NSSearchFieldDelegate
- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
  if(control != self.searchField) {
    return NO;
  }
  if(commandSelector == @selector(insertNewline:) || commandSelector == @selector(moveDown:)) {
    /* Dispatch the focus loss since doing it now will break recent search storage */
    dispatch_async(dispatch_get_main_queue(), ^{
      [[NSApp targetForAction:@selector(focusEntries:) to:nil from:self] focusEntries:self];
    });
  }
  if(commandSelector == @selector(cancelOperation:) ) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [[NSApp targetForAction:@selector(exitSearch:) to:nil from:self] exitSearch:nil];
    });
  }
  return NO;
}

#pragma mark - Private
- (NSString *)_localizedLabelForToolbarItemIdentifier:(NSString *)identifier {
  static NSDictionary *labelDict;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    labelDict = @{ MPToolbarItemIdentifierLock: NSLocalizedString(@"LOCK", @"Toolbar item to Lock the database"),
                   MPToolbarItemIdentifierAction: NSLocalizedString(@"ACTION", @"Toolbar item with action menu"),
                   MPToolbarItemIdentifierAddEntry: NSLocalizedString(@"NEW_ENTRY", @"Toolbar item new entry"),
                   MPToolbarItemIdentifierAddGroup: NSLocalizedString(@"NEW_GROUP", @"Toolbar item new group"),
                   MPToolbarItemIdentifierCopyPassword: NSLocalizedString(@"COPY_PASSWORD", @"Toolbar item copy password"),
                   MPToolbarItemIdentifierCopyUsername: NSLocalizedString(@"COPY_USERNAME", @"Toolbar item copy username"),
                   MPToolbarItemIdentifierDelete: NSLocalizedString(@"DELETE", @"Toolbar item delete item"),
                   MPToolbarItemIdentifierInspector: NSLocalizedString(@"INSPECTOR", @"Toolbar item toggle inspector"),
                   MPToolbarItemIdentifierSearch: NSLocalizedString(@"SEARCH", @"Search input in Toolbar "),
                   MPToolbarItemIdentifierHistory: NSLocalizedString(@"SHOW_HISTORY", @"Toolbar item to toggle history display"),
                   MPToolbarItemIdentifierAutotype: NSLocalizedString(@"TOOLBAR_PERFORM_AUTOTYPE_FOR_ENTRY", @"Toolbar item to perform autotype")
    };
  });
  return labelDict[identifier];
}

- (SEL)_actionForToolbarItemIdentifier:(NSString *)identifier {
  static NSDictionary *actionDict;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    actionDict = @{ MPToolbarItemIdentifierLock: @(MPActionLock),
                    MPToolbarItemIdentifierAddEntry: @(MPActionAddEntry),
                    MPToolbarItemIdentifierAddGroup: @(MPActionAddGroup),
                    MPToolbarItemIdentifierDelete: @(MPActionDelete),
                    MPToolbarItemIdentifierCopyPassword: @(MPActionCopyPassword),
                    MPToolbarItemIdentifierCopyUsername: @(MPActionCopyUsername),
                    MPToolbarItemIdentifierInspector: @(MPActionToggleInspector),
                    MPToolbarItemIdentifierHistory: @(MPActionShowEntryHistory),
                    MPToolbarItemIdentifierAutotype: @(MPActionPerformAutotypeForSelectedEntry)
    };
  });
  MPActionType actionType = (MPActionType)[actionDict[identifier] integerValue];
  return [MPActionHelper actionOfType:actionType];
}

- (NSMenu *)_allocateSearchMenuTemplate {
  NSMenu *menu = [[NSMenu alloc] init];
  NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"CLEAR_RECENT_SEARCHES", @"Menu to clear recent searches") action:NULL keyEquivalent:@""];
  item.tag = NSSearchFieldClearRecentsMenuItemTag;
  [menu addItem:item];
  
  [menu addItem:[NSMenuItem separatorItem]];
  
  item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"RECENT_SEARCHES", @"Recent searches menu item") action:NULL keyEquivalent:@""];
  item.tag = NSSearchFieldRecentsTitleMenuItemTag;
  [menu addItem:item];
  
  item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
  item.tag = NSSearchFieldRecentsMenuItemTag;
  [menu addItem:item];
  
  item = [[NSMenuItem alloc] initWithTitle:@"" action:NULL keyEquivalent:@""];
  item.tag = NSSearchFieldNoRecentsMenuItemTag;
  [menu addItem:item];
  
  return menu;
}

/*
 * _searchItem — the toolbar's search item: a search field 220 points wide
 * at most, which collapses to its magnifying glass when the toolbar runs
 * short. Typing searches (updateSearch:), its cancel button ends the
 * search (exitSearch:), and its menu holds the recent searches.
 *
 * Inputs: none
 * Output: the new item; self.searchField is its field.
 */
- (NSSearchToolbarItem *)_searchItem {
  NSSearchToolbarItem *item = [[NSSearchToolbarItem alloc] initWithItemIdentifier:MPToolbarItemIdentifierSearch];
  NSString *label = [self _localizedLabelForToolbarItemIdentifier:MPToolbarItemIdentifierSearch];
  item.label = label;
  item.paletteLabel = label;
  item.preferredWidthForSearchField = search_field_width;
  item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;

  NSSearchField *searchField = item.searchField;
  [searchField.widthAnchor constraintLessThanOrEqualToConstant:search_field_width].active = YES;
  searchField.action = @selector(updateSearch:);
  NSSearchFieldCell *cell = searchField.cell;
  cell.cancelButtonCell.action = @selector(exitSearch:);
  cell.cancelButtonCell.target = nil;
  searchField.searchMenuTemplate = [self _allocateSearchMenuTemplate];
  searchField.placeholderString = NSLocalizedString(@"SEARCH_EVERYWHERE", @"Placeholder string displayed in the search field in the toolbar");
  searchField.delegate = self;
  self.searchField = searchField;
  return item;
}

- (void)_didEnterSearch:(NSNotification *)notification {
  /* Make sure the toolbar, and so the search field, is visible */
  if(!self.toolbar.visible) {
    _didShowToolbarForSearch = YES;
    self.toolbar.visible = YES;
  }
  /* only focus the search field if it's not already in an active search */
  if(![self.searchField currentEditor]) {
    NSSearchToolbarItem *searchItem = self.toolbarItems[MPToolbarItemIdentifierSearch];
    [searchItem beginSearchInteraction];
    [self.searchField selectText:self];
  }
}

- (void)_didExitSearch:(NSNotification *)notification {
  self.searchField.stringValue = @"";
  NSWindow *window = [self.searchField window];
  /* Resign first responder form search field only if it was the first responder */
  if(window.firstResponder == [self.searchField currentEditor]) {
    [window makeFirstResponder:nil];
  }
  if(_didShowToolbarForSearch && self.toolbar.visible) {
    _didShowToolbarForSearch = NO;
    self.toolbar.visible = NO;
  }
}

@end
