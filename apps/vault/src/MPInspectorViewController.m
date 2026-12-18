//
//  MPInspectorTabViewController.m
//  MacPass
//
//  Created by Michael Starke on 05.03.13.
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

#import "MPInspectorViewController.h"
#import "MPDatePickingViewController.h"
#import "MPDocument.h"
#import "MPEntryInspectorViewController.h"
#import "MPGroupInspectorViewController.h"
#import "MPIconHelper.h"
#import "MPIconSelectViewController.h"
#import "MPIconImageView.h"
#import "MPNotifications.h"
#import "MPPluginDataViewController.h"
#import "MPPasteBoardController.h"
#import "vault_ui.h"
#import "shared_ui.h"

#import "KeePassKit/KeePassKit.h"

#import "KPKNode+IconImage.h"

#define INSPECTOR_STRING(key, english) VAULT_UI_STRING(@"InspectorView", key, english)

typedef NS_ENUM(NSUInteger, MPContentTab) {
  MPEntryTab,
  MPGroupTab,
  MPEmptyTab,
};

@interface MPInspectorViewController ()

@property (strong) MPEntryInspectorViewController *entryViewController;
@property (strong) MPGroupInspectorViewController *groupViewController;

@property (copy) NSString *expiryDateText;

@property (nonatomic, assign) NSUInteger activeTab;
@property (weak) NSTabView *tabView;
@property (weak) NSSplitView *splitView;
@property (unsafe_unretained) HNHUITextView *notesTextView;

@property BOOL didPushHistory;

@end

@implementation MPInspectorViewController

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
  self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
  if (self) {
    self.activeTab = MPEmptyTab;
    self.entryViewController = [[MPEntryInspectorViewController alloc] init];
    self.groupViewController = [[MPGroupInspectorViewController alloc] init];
    self.didPushHistory = NO;
    /* subviewcontrollers will notify us about a change so we can handle the history pushing */
  }
  return self;
}

- (NSResponder *)reconmendedFirstResponder {
  return self.view;
}

/*
 * loadView — builds the inspector (what MacPass's InspectorView interface
 * file held): the selected item's icon and title along the top, and under
 * them a split view of the item's tab (entry, group, or "No Selection")
 * over its notes. The entry and group inspectors' views go into their
 * tabs, and the tab follows activeTab.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 278, 662)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  MPIconImageView *image_view = [[MPIconImageView alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
  image_view.translatesAutoresizingMaskIntoConstraints = NO;
  image_view.imageAlignment = NSImageAlignLeft;
  image_view.imageScaling = NSImageScaleProportionallyUpOrDown;
  image_view.target = self;
  image_view.action = @selector(pickIcon:);
  [image_view bind:NSValueBinding
          toObject:self
       withKeyPath:@"representedObject.iconImage"
           options:@{ NSConditionallySetsEnabledBindingOption: @NO }];
  [image_view bind:NSEnabledBinding
          toObject:self
       withKeyPath:@"representedObject.isHistory"
           options:@{ NSValueTransformerNameBindingOption: NSNegateBooleanTransformerName }];

  NSTextField *name_field = [NSTextField labelWithString:INSPECTOR_STRING(@"3014.title", @"Label")];
  name_field.translatesAutoresizingMaskIntoConstraints = NO;
  name_field.lineBreakMode = NSLineBreakByTruncatingTail;
  name_field.usesSingleLineMode = YES;
  name_field.cell.allowsUndo = NO;
  [name_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [name_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow - 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [name_field bind:NSValueBinding toObject:self withKeyPath:@"representedObject.title" options:nil];

  NSTabView *tab_view = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 278, 370)];
  tab_view.translatesAutoresizingMaskIntoConstraints = NO;
  tab_view.tabViewType = NSNoTabsNoBorder;
  NSArray<NSArray<NSString *> *> *tabs = @[ @[ @"2", INSPECTOR_STRING(@"2897.label", @"Entry") ],
                                            @[ @"1", INSPECTOR_STRING(@"2896.label", @"Group") ],
                                            @[ @"", INSPECTOR_STRING(@"2974.label", @"NoSelection") ] ];
  for(NSArray<NSString *> *tab in tabs) {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:tab[0]];
    item.label = tab[1];
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 278, 370)];
    item.view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [tab_view addTabViewItem:item];
  }

  NSView *empty_tab_view = [tab_view tabViewItemAtIndex:MPEmptyTab].view;
  NSTextField *no_selection = [NSTextField labelWithString:INSPECTOR_STRING(@"2986.title", @"No Selection")];
  no_selection.translatesAutoresizingMaskIntoConstraints = NO;
  no_selection.font = [NSFont systemFontOfSize:20];
  no_selection.textColor = NSColor.tertiaryLabelColor;
  [no_selection setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [empty_tab_view addSubview:no_selection];
  [NSLayoutConstraint activateConstraints:@[
    [empty_tab_view.centerYAnchor constraintEqualToAnchor:no_selection.centerYAnchor constant:20.5],
    [empty_tab_view.centerXAnchor constraintEqualToAnchor:no_selection.centerXAnchor constant:-0.5],
  ]];

  NSView *tab_pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 278, 370)];
  [tab_pane addSubview:tab_view];
  shared_ui_pin_edges(tab_view, tab_pane);
  [tab_pane.heightAnchor constraintGreaterThanOrEqualToConstant:100].active = YES;

  NSView *notes_pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 371, 278, 241)];
  NSTextField *notes_caption = inspector_caption(INSPECTOR_STRING(@"hwn-UY-9Cr.title", @"Notes"));
  [notes_caption setContentHuggingPriority:NSLayoutPriorityDefaultLow + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [notes_caption setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSScrollView *notes_scroll_view = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 20, 238, 194)];
  notes_scroll_view.translatesAutoresizingMaskIntoConstraints = NO;
  notes_scroll_view.borderType = NSBezelBorder;
  notes_scroll_view.hasVerticalScroller = YES;
  notes_scroll_view.hasHorizontalScroller = NO;
  notes_scroll_view.usesPredominantAxisScrolling = NO;
  notes_scroll_view.verticalLineScroll = 10;
  notes_scroll_view.verticalPageScroll = 10;
  notes_scroll_view.horizontalLineScroll = 10;
  notes_scroll_view.horizontalPageScroll = 10;
  notes_scroll_view.contentView.drawsBackground = NO;

  NSSize content_size = notes_scroll_view.contentSize;
  HNHUITextView *notes_view = [[HNHUITextView alloc] initWithFrame:NSMakeRect(0, 0, content_size.width, content_size.height)];
  notes_view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  notes_view.minSize = NSMakeSize(content_size.width, content_size.height);
  notes_view.maxSize = NSMakeSize(463, 10000000);
  notes_view.verticallyResizable = YES;
  notes_view.horizontallyResizable = NO;
  notes_view.textContainer.widthTracksTextView = YES;
  notes_view.importsGraphics = NO;
  notes_view.richText = NO;
  notes_view.allowsUndo = YES;
  notes_view.smartInsertDeleteEnabled = YES;
  notes_view.layoutManager.allowsNonContiguousLayout = YES;
  notes_view.textColor = NSColor.controlTextColor;
  notes_view.backgroundColor = NSColor.textBackgroundColor;
  notes_view.insertionPointColor = NSColor.textColor;
  notes_view.delegate = self;
  [notes_view bind:NSEditableBinding
          toObject:self
       withKeyPath:@"representedObject.isHistory"
           options:@{ NSValueTransformerNameBindingOption: NSNegateBooleanTransformerName }];
  [notes_view bind:@"editable2"
          toObject:self
       withKeyPath:@"representedObject"
           options:@{ NSMultipleValuesPlaceholderBindingOption: @(-1),
                      NSNoSelectionPlaceholderBindingOption: @(-1),
                      NSNotApplicablePlaceholderBindingOption: @(-1),
                      NSNullPlaceholderBindingOption: @(-1),
                      NSValueTransformerNameBindingOption: NSIsNotNilTransformerName }];
  [notes_view bind:NSValueBinding
          toObject:self
       withKeyPath:@"representedObject.notes"
           options:@{ NSConditionallySetsEditableBindingOption: @NO,
                      NSNoSelectionPlaceholderBindingOption: INSPECTOR_STRING(@"Xpb-G8-gXl.ibShadowedNoSelectionPlaceholder", @"No Selection"),
                      NSNullPlaceholderBindingOption: INSPECTOR_STRING(@"Xpb-G8-gXl.ibShadowedIsNilPlaceholder", @"None") }];
  notes_scroll_view.documentView = notes_view;

  [notes_pane addSubview:notes_caption];
  [notes_pane addSubview:notes_scroll_view];
  [NSLayoutConstraint activateConstraints:@[
    [notes_caption.topAnchor constraintEqualToAnchor:notes_pane.topAnchor constant:5],
    [notes_caption.leadingAnchor constraintEqualToAnchor:notes_pane.leadingAnchor constant:20],
    [notes_pane.trailingAnchor constraintGreaterThanOrEqualToAnchor:notes_caption.trailingAnchor constant:20],
    [notes_scroll_view.topAnchor constraintEqualToAnchor:notes_caption.bottomAnchor constant:8],
    [notes_scroll_view.leadingAnchor constraintEqualToAnchor:notes_pane.leadingAnchor constant:20],
    [notes_pane.trailingAnchor constraintEqualToAnchor:notes_scroll_view.trailingAnchor constant:20],
    [notes_pane.bottomAnchor constraintEqualToAnchor:notes_scroll_view.bottomAnchor constant:20],
    [notes_pane.heightAnchor constraintGreaterThanOrEqualToConstant:100],
  ]];

  NSSplitView *split_view = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, 278, 612)];
  split_view.translatesAutoresizingMaskIntoConstraints = NO;
  split_view.vertical = NO;
  split_view.dividerStyle = NSSplitViewDividerStyleThin;
  [split_view addArrangedSubview:tab_pane];
  [split_view addArrangedSubview:notes_pane];
  [split_view setHoldingPriority:NSLayoutPriorityDefaultLow + 1 forSubviewAtIndex:0];
  [split_view setHoldingPriority:NSLayoutPriorityDefaultLow - 1 forSubviewAtIndex:1];
  split_view.autosaveName = @"InspectorNotesSplitView";

  [view addSubview:image_view];
  [view addSubview:name_field];
  [view addSubview:split_view];
  [NSLayoutConstraint activateConstraints:@[
    [image_view.widthAnchor constraintEqualToConstant:32],
    [image_view.heightAnchor constraintEqualToConstant:32],
    [image_view.topAnchor constraintEqualToAnchor:view.topAnchor constant:10],
    [image_view.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [name_field.centerYAnchor constraintEqualToAnchor:image_view.centerYAnchor],
    [name_field.leadingAnchor constraintEqualToAnchor:image_view.trailingAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:name_field.trailingAnchor constant:20],
    [split_view.topAnchor constraintEqualToAnchor:image_view.bottomAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:split_view.trailingAnchor],
    [split_view.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
    [view.bottomAnchor constraintEqualToAnchor:split_view.bottomAnchor],
  ]];

  self.view = view;
  self.itemImageView = image_view;
  self.itemNameTextField = name_field;
  self.noSelectionInfo = no_selection;
  self.tabView = tab_view;
  self.splitView = split_view;
  self.notesTextView = notes_view;

  self.noSelectionInfo.cell.backgroundStyle = NSBackgroundStyleRaised;
  self.itemImageView.cell.backgroundStyle = NSBackgroundStyleRaised;
  [self.tabView bind:NSSelectedIndexBinding toObject:self withKeyPath:NSStringFromSelector(@selector(activeTab)) options:nil];

  NSView *entry_view = self.entryViewController.view;
  NSTabViewItem *entry_tab_item = [self.tabView tabViewItemAtIndex:MPEntryTab];
  [entry_tab_item.view addSubview:entry_view];
  shared_ui_pin_edges(entry_view, entry_tab_item.view);
  entry_tab_item.initialFirstResponder = entry_tab_item.view;

  NSView *group_view = self.groupViewController.view;
  NSTabViewItem *group_tab_item = [self.tabView tabViewItemAtIndex:MPGroupTab];
  [group_tab_item.view addSubview:group_view];
  shared_ui_pin_edges(group_view, group_tab_item.view);
  group_tab_item.initialFirstResponder = group_view;

  [self.view layout];
}

- (void)registerNotificationsForDocument:(MPDocument *)document {
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(_didChangeCurrentItem:)
                                             name:MPDocumentCurrentItemChangedNotification
                                           object:document];
  
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(_willChangeModelProperty:)
                                             name:MPDocumentWillChangeModelPropertyNotification
                                           object:document];
  
  self.entryViewController.observer = document;
  self.itemImageView.modelChangeObserver = document;
  self.observer = document;
  
  [self.entryViewController registerNotificationsForDocument:document];
  [self.groupViewController registerNotificationsForDocument:document];
}

#pragma mark - Properties
- (void)setActiveTab:(NSUInteger)activeTab {
  if(_activeTab != activeTab) {
    _activeTab = activeTab;
  }
}

#pragma mark - TextViewDelegate
- (BOOL)textView:(NSTextView *)textView performAction:(SEL)action {
  if(action == @selector(copy:)) {
    MPPasteboardOverlayInfoType info = MPPasteboardOverlayInfoCustom;
    NSMutableString *selectedString = [[NSMutableString alloc] initWithCapacity:MAX(1,textView.string.length)];
    NSString *string = textView.string;
    for(NSValue *rangeValue in textView.selectedRanges) {
      if(rangeValue.rangeValue.length != 0) {
        [selectedString appendString:[string substringWithRange:rangeValue.rangeValue]];
      }
    }
    NSString *name = @"";
    if(selectedString.length == 0) {
      return YES;
    }
    if(textView == self.notesTextView) {
      name = NSLocalizedString(@"NOTES", "Displayed name when notes or part of notes was copied");
    }
    [MPPasteBoardController.defaultController copyObject:selectedString overlayInfo:info name:name atView:self.view];
    return NO;
  }
  return YES;
}
#pragma mark - Popup
- (IBAction)pickIcon:(id)sender {
  NSAssert([sender isKindOfClass:NSView.class], @"");
  [self _popupViewController:[[MPIconSelectViewController alloc] init] atView:sender];
}

- (IBAction)pickExpiryDate:(id)sender {
  NSAssert([sender isKindOfClass:NSView.class], @"");
  [self _popupViewController:[[MPDatePickingViewController alloc] init] atView:sender];
}

- (IBAction)showPluginData:(id)sender {
  NSAssert([sender isKindOfClass:NSView.class], @"");
  [self _popupViewController:[[MPPluginDataViewController alloc] init] atView:sender];
}

- (void)_popupViewController:(MPViewController *)vc atView:(NSView *)view {
  vc.representedObject = self.representedObject;
  vc.observer = self.windowController.document;
  [self presentViewController:vc asPopoverRelativeToRect:NSZeroRect ofView:view preferredEdge:NSMinYEdge behavior:NSPopoverBehaviorSemitransient];
}

#pragma mark - MPDocument Notifications
- (void)_willChangeModelProperty:(NSNotification *)notification {
  /* TODO use uuids for pushed item? */
  if(self.didPushHistory) {
    return;
  }
  KPKEntry *entry = [self.representedObject asEntry];
  if(entry) {
    [entry pushHistory];
    self.didPushHistory = YES;
  }
}

- (void)_didChangeCurrentItem:(NSNotification *)notification {
  MPDocument *document = notification.object;
  KPKNode *node = document.selectedNodes.count == 1 ? document.selectedNodes.firstObject : nil;
  if(node.asGroup) {
    self.activeTab = MPGroupTab;
  }
  else if(node.asEntry) {
    self.activeTab = MPEntryTab;
  }
  else {
    self.activeTab = MPEmptyTab;
  }
  self.didPushHistory = NO;
  
  /* manually commit editing on any active editors */
  [self commitEditing];
  [self.entryViewController commitEditing];
  [self.groupViewController commitEditing];
  
  self.representedObject = node;
  self.itemImageView.node = node;
  self.entryViewController.representedObject = node.asEntry;
  self.groupViewController.representedObject = node.asGroup;
  
}

@end

NSTextField *
inspector_caption(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  label.controlSize = NSControlSizeSmall;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  label.textColor = NSColor.disabledControlTextColor;
  label.lineBreakMode = NSLineBreakByClipping;
  return label;
}

NSTextField *
inspector_field(Class field_class)
{
  NSTextField *field = [[field_class alloc] initWithFrame:NSMakeRect(0, 0, 250, 21)];
  field.translatesAutoresizingMaskIntoConstraints = NO;
  field.editable = YES;
  field.selectable = YES;
  field.bezeled = YES;
  field.bezelStyle = NSTextFieldSquareBezel;
  field.drawsBackground = YES;
  field.lineBreakMode = NSLineBreakByClipping;
  field.cell.scrollable = YES;
  field.cell.sendsActionOnEndEditing = YES;
  field.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
  [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return field;
}

NSButton *
inspector_image_button(NSImageName image, id target, SEL action, BOOL toggles)
{
  NSButton *button = [NSButton buttonWithImage:[NSImage imageNamed:image] target:target action:action];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  button.bezelStyle = NSBezelStylePush;
  button.imagePosition = NSImageOnly;
  button.imageScaling = NSImageScaleProportionallyDown;
  if(toggles) {
    [button setButtonType:NSButtonTypePushOnPushOff];
  }
  [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return button;
}

NSTokenField *
inspector_tags_field(void)
{
  NSTokenField *field = [[NSTokenField alloc] initWithFrame:NSMakeRect(0, 0, 251, 77)];
  field.translatesAutoresizingMaskIntoConstraints = NO;
  field.editable = YES;
  field.selectable = YES;
  field.bezeled = YES;
  field.drawsBackground = YES;
  field.allowsEditingTextAttributes = YES;
  field.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
  [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [field.heightAnchor constraintEqualToConstant:77].active = YES;
  return field;
}
