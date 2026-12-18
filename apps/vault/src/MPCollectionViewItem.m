//
//  MPCollectionViewItem.m
//  MacPass
//
//  Created by Michael Starke on 15.09.17.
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

#import "MPCollectionViewItem.h"
#import "MPIconSelectViewController.h"

@interface MPCollectionViewItem ()
@property (strong) NSButton *deleteImageButton;
@property (strong) NSButton *selectImageButton;
@end

@implementation MPCollectionViewItem

@dynamic showDeleteIndicator;

/*
 * loadView — builds an icon cell (the item prototype of MacPass's
 * IconSelection interface file): a 48 point square with the icon as a
 * 32 point button in its centre, which picks the icon, and a small delete
 * button in the top right corner, hidden until Option is held.
 *
 * Inputs: none
 * Output: none; sets self.view and deleteImageButton.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 48, 48)];
  view.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

  NSButton *select_button = [[NSButton alloc] init];
  [select_button setButtonType:NSButtonTypeMomentaryChange];
  select_button.bezelStyle = NSBezelStyleFlexiblePush;
  select_button.imagePosition = NSImageOnly;
  select_button.imageScaling = NSImageScaleProportionallyUpOrDown;
  select_button.image = [NSImage imageNamed:NSImageNameAddTemplate];
  [select_button bind:NSImageBinding toObject:self withKeyPath:@"representedObject.image" options:nil];

  NSButton *delete_button = [[NSButton alloc] init];
  [delete_button setButtonType:NSButtonTypeMomentaryPushIn];
  delete_button.bezelStyle = NSBezelStyleSmallSquare;
  delete_button.title = @"";
  delete_button.image = [NSImage imageNamed:NSImageNameRefreshFreestandingTemplate];
  delete_button.imagePosition = NSImageOverlaps;
  delete_button.imageScaling = NSImageScaleProportionallyUpOrDown;

  for(NSButton *button in @[delete_button, select_button]) {
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:button];
  }
  [NSLayoutConstraint activateConstraints:@[
    [delete_button.widthAnchor constraintEqualToConstant:16],
    [delete_button.heightAnchor constraintEqualToConstant:16],
    [select_button.widthAnchor constraintEqualToConstant:32],
    [select_button.heightAnchor constraintEqualToConstant:32],
    [select_button.centerYAnchor constraintEqualToAnchor:view.centerYAnchor],
    [select_button.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
    [view.trailingAnchor constraintEqualToAnchor:delete_button.trailingAnchor],
    [delete_button.topAnchor constraintEqualToAnchor:view.topAnchor],
  ]];

  self.view = view;
  self.deleteImageButton = delete_button;
  self.selectImageButton = select_button;
}

/*
 * bind_icon_actions_to: — makes the icon button pick the item's icon and
 * the delete button delete it, by sending _selectIcon: or _deleteIcon:
 * with the icon to the icon picker, as the target and argument bindings
 * of MacPass's IconSelection interface file did. Loads the view first.
 *
 * Inputs:
 *   controller — the icon picker (MPIconSelectViewController)
 *
 * Output: none
 */
- (void)bind_icon_actions_to:(id)controller {
  [self loadViewIfNeeded];
  NSDictionary *buttons = @{ @"_selectIcon:": self.selectImageButton,
                             @"_deleteIcon:": self.deleteImageButton };
  for(NSString *selector in buttons) {
    NSButton *button = buttons[selector];
    NSDictionary *options = @{ NSConditionallySetsEnabledBindingOption: @NO,
                               NSSelectorNameBindingOption: selector };
    [button bind:NSArgumentBinding toObject:self withKeyPath:@"representedObject" options:options];
    [button bind:NSTargetBinding toObject:controller withKeyPath:@"self" options:options];
  }
}

- (void)viewDidLoad {
  self.showDeleteIndicator = NO;
}

- (void)setShowDeleteIndicator:(BOOL)showDeleteIndicator {
  self.deleteImageButton.hidden = !showDeleteIndicator;
}

- (BOOL)showDeleteIndicator {
  return !self.deleteImageButton.hidden;
}

@end
