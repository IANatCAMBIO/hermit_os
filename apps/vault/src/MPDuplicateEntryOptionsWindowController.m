//
//  MPDuplicateEntryOptionsWindowController.m
//  MacPass
//
//  Created by Michael Starke on 08.06.17.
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

#import "MPDuplicateEntryOptionsWindowController.h"
#import "vault_ui.h"

#define DUPLICATE_STRING(key, english) VAULT_UI_STRING(@"DuplicateEntryOptionsWindow", key, english)

@interface MPDuplicateEntryOptionsWindowController () {
  BOOL _window_loaded;
}

@property BOOL referencePassword;
@property BOOL referenceUsername;
@property BOOL duplicateHistory;

@property (weak) NSButton *referenceUsernameCheckButton;
@property (weak) NSButton *referencePasswordCheckButton;
@property (weak) NSButton *duplicateHistoryCheckButton;

@end

@implementation MPDuplicateEntryOptionsWindowController

- (instancetype)initWithWindow:(NSWindow *)window {
  self = [super initWithWindow:window];
  if(self) {
    _referencePassword = NO;
    _referenceUsername = NO;
    _duplicateHistory = NO;
  }
  return self;
}

/*
 * window — the duplicate options sheet, built the first time it is asked for.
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
 * loadWindow — builds the sheet MacPass's DuplicateEntryOptionsWindow
 * interface file held: three checkboxes (reference the username, reference
 * the password, duplicate the history) above Cancel and Duplicate Entry in
 * the lower right. -window calls -windowDidLoad after this, which binds the
 * checkboxes.
 *
 * Inputs: none
 * Output: none; sets self.window and the checkbox outlets.
 */
- (void)loadWindow {
  NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(196, 240, 310, 135)
                                                 styleMask:style
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
  window.title = DUPLICATE_STRING(@"QvC-M9-y7g.title", @"Duplicate Entry Options");
  window.releasedWhenClosed = NO;
  window.allowsToolTipsWhenApplicationIsInactive = NO;
  window.autorecalculatesKeyViewLoop = NO;
  NSView *content = window.contentView;

  NSButton *username = [NSButton checkboxWithTitle:DUPLICATE_STRING(@"O9X-XH-n8o.title", @"Reference username instead of copying it") target:nil action:nil];
  [username setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];
  NSButton *password = [NSButton checkboxWithTitle:DUPLICATE_STRING(@"daA-QV-CDq.title", @"Reference password instead of copying it") target:nil action:nil];
  NSButton *history = [NSButton checkboxWithTitle:DUPLICATE_STRING(@"dXl-KS-4rE.title", @"Duplicate history") target:nil action:nil];
  NSButton *duplicate = [NSButton buttonWithTitle:DUPLICATE_STRING(@"WqI-qH-ARf.title", @"Duplicate Entry") target:self action:@selector(duplicateEntry:)];
  NSButton *cancel = [NSButton buttonWithTitle:DUPLICATE_STRING(@"x6e-bE-Y6R.title", @"Cancel") target:self action:@selector(cancel:)];
  cancel.keyEquivalent = @"\033";

  for(NSView *view in @[username, duplicate, cancel, password, history]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
  }
  [NSLayoutConstraint activateConstraints:@[
    [history.topAnchor constraintEqualToAnchor:password.bottomAnchor constant:6],
    [username.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:duplicate.bottomAnchor constant:20],
    [content.trailingAnchor constraintEqualToAnchor:duplicate.trailingAnchor constant:20],
    [duplicate.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [password.leadingAnchor constraintEqualToAnchor:username.leadingAnchor],
    [duplicate.centerYAnchor constraintEqualToAnchor:cancel.centerYAnchor],
    [username.leadingAnchor constraintEqualToAnchor:history.leadingAnchor],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
    [duplicate.topAnchor constraintGreaterThanOrEqualToAnchor:history.bottomAnchor constant:20],
    [password.topAnchor constraintEqualToAnchor:username.bottomAnchor constant:6],
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:password.trailingAnchor constant:20],
    [username.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:username.trailingAnchor constant:20],
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:history.trailingAnchor constant:20],
  ]];

  self.window = window;
  self.referenceUsernameCheckButton = username;
  self.referencePasswordCheckButton = password;
  self.duplicateHistoryCheckButton = history;
}

- (void)windowDidLoad {
  [super windowDidLoad];
  [self.referencePasswordCheckButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(referencePassword)) options:nil];
  [self.referenceUsernameCheckButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(referenceUsername)) options:nil];
  [self.duplicateHistoryCheckButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(duplicateHistory)) options:nil];
}
- (IBAction)duplicateEntry:(id)sender {
  [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseOK];
}

- (IBAction)cancel:(id)sender {
  [self.window.sheetParent endSheet:self.window returnCode:NSModalResponseCancel];
}

@end
