//
//  MPAutotypeBuilderViewController.m
//  MacPass
//
//  Created by Michael Starke on 01/09/16.
//  Copyright © 2016 HicknHack Software GmbH. All rights reserved.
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

#import "MPAutotypeBuilderViewController.h"
#import "vault_ui.h"
#import <KeePassKit/KeePassKit.h>

#define BUILDER_STRING(key, english) VAULT_UI_STRING(@"AutotypeBuilderView", key, english)

@interface MPAutotypeBuilderViewController () <NSTokenFieldDelegate>

@property (weak) NSTokenField *availableCommandsTokenField;
@property (weak) NSTokenField *commandBuilderTokenField;

@property (nonatomic, readonly, strong) NSArray<NSString *> *tokens;

@end

@implementation MPAutotypeBuilderViewController

#define _MPToken(short,long) [NSString stringWithFormat:@"%@ %@", short, long]

- (NSArray<NSString *> *)tokens {
  static NSArray *_tokens;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    NSMutableArray *fields = [[NSMutableArray alloc] init];
    for(NSString *attribute in KPKFormat.sharedFormat.entryDefaultKeys) {
      [fields addObject:[NSString stringWithFormat:@"{%@}", attribute]];
    }
    [fields addObject:@"{S:Custom}"];
    _tokens = [fields arrayByAddingObjectsFromArray:@[ _MPToken(kKPKAutotypeShortEnter, kKPKAutotypeEnter),
                                                       _MPToken(kKPKAutotypeShortAlt, kKPKAutotypeAlt),
                                                       _MPToken(kKPKAutotypeShortControl, kKPKAutotypeControl),
                                                       ]];
  });
  return _tokens;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * small_caption — a small grey caption above a control, as MacPass's
 * interface files drew them (small system font, disabled text colour).
 *
 * Inputs:
 *   text — the caption
 *
 * Output: the label, laid out by Auto Layout.
 */
static NSTextField *
small_caption(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.controlSize = NSControlSizeSmall;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  label.textColor = NSColor.disabledControlTextColor;
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * loadView — builds what MacPass's AutotypeBuilderView interface file held:
 * the read-only token field of available commands and placeholders, the
 * token field the sequence is built in below it, each under a caption, and
 * the Set Autotype Sequence button at the bottom right (unconnected, as it
 * was in MacPass).
 *
 * Inputs: none
 * Output: none; sets self.view and the token field outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 392, 220)];

  NSTextField *available_caption = small_caption(BUILDER_STRING(@"lug-97-H9D.title", @"Available Commands and Placeholders"));
  NSTextField *sequence_caption = small_caption(BUILDER_STRING(@"8ny-Qk-Jvo.title", @"Autotype Sequence"));

  NSTokenField *available = [[NSTokenField alloc] initWithFrame:NSMakeRect(20, 156, 352, 22)];
  available.font = [NSFont systemFontOfSize:12];
  available.allowsEditingTextAttributes = YES;
  available.translatesAutoresizingMaskIntoConstraints = NO;
  [available setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSTokenField *builder = [[NSTokenField alloc] initWithFrame:NSMakeRect(20, 60, 352, 66)];
  builder.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
  builder.allowsEditingTextAttributes = YES;
  builder.translatesAutoresizingMaskIntoConstraints = NO;
  [builder setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *set_button = [NSButton buttonWithTitle:BUILDER_STRING(@"aOD-Ih-Sft.title", @"Set Autotype Sequence") target:nil action:NULL];
  set_button.state = NSControlStateValueOn;
  set_button.translatesAutoresizingMaskIntoConstraints = NO;
  [set_button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  for(NSView *subview in @[ builder, set_button, available_caption, sequence_caption, available ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [available_caption.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [available_caption.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [available.topAnchor constraintEqualToAnchor:available_caption.bottomAnchor constant:8],
    [available.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:available.trailingAnchor constant:20],
    [available.widthAnchor constraintLessThanOrEqualToConstant:400],
    [available.heightAnchor constraintGreaterThanOrEqualToConstant:22],
    [sequence_caption.topAnchor constraintEqualToAnchor:available.bottomAnchor constant:8],
    [sequence_caption.leadingAnchor constraintEqualToAnchor:available_caption.leadingAnchor],
    [builder.topAnchor constraintEqualToAnchor:sequence_caption.bottomAnchor constant:8],
    [builder.leadingAnchor constraintEqualToAnchor:available.leadingAnchor],
    [builder.trailingAnchor constraintEqualToAnchor:available.trailingAnchor],
    [builder.heightAnchor constraintGreaterThanOrEqualToConstant:66],
    [set_button.topAnchor constraintEqualToAnchor:builder.bottomAnchor constant:20],
    [set_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:set_button.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:set_button.bottomAnchor constant:20],
  ]];

  self.availableCommandsTokenField = available;
  self.commandBuilderTokenField = builder;
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.availableCommandsTokenField.editable = NO;
  self.availableCommandsTokenField.objectValue = self.tokens;
  self.availableCommandsTokenField.delegate = self;
  self.commandBuilderTokenField.delegate = self;
}

/*
 * setSequence: — keep the sequence and show it in the builder field.
 *
 * Inputs:
 *   sequence — the Autotype sequence
 * Output: none.
 */
- (void)setSequence:(NSString *)sequence {
  _sequence = [sequence copy];
  self.commandBuilderTokenField.stringValue = sequence;
}

- (IBAction)addCustomKeyPlaceholder:(id)sender {
  if(![sender isKindOfClass:NSMenuItem.class]) {
    return;
  }
  NSMenuItem *item = sender;
  NSArray *tokens = [self.commandBuilderTokenField.objectValue arrayByAddingObject:[NSString stringWithFormat:@"{S:%@}", item.title]];
  self.commandBuilderTokenField.objectValue = tokens;
}

- (NSMenu *)tokenField:(NSTokenField *)tokenField menuForRepresentedObject:(id)representedObject {
  if(tokenField == self.commandBuilderTokenField) {
    return nil;
  }
  if([[representedObject uppercaseString] hasPrefix:@"{S:"]) {
    KPKEntry *entry = self.representedObject;
    if(entry.hasCustomAttributes ) {
      NSMenu *menu = [[NSMenu alloc] init];
      for(KPKAttribute *attribute in entry.customAttributes) {
        [menu addItemWithTitle:attribute.key action:@selector(addCustomKeyPlaceholder:) keyEquivalent:@""];
      }
      return menu;
    }
  }
  return nil;
}

- (BOOL)tokenField:(NSTokenField *)tokenField hasMenuForRepresentedObject:(id)representedObject {
  if(tokenField != self.availableCommandsTokenField) {
    return NO;
  }
  BOOL showMenu = ([[representedObject uppercaseString] hasPrefix:@"{S:"] && [self.representedObject hasCustomAttributes]);
  return showMenu;
}

- (NSTokenStyle)tokenField:(NSTokenField *)tokenField styleForRepresentedObject:(id)representedObject {
  if(tokenField == self.availableCommandsTokenField) {
    return NSTokenStyleSquared;
  }
  if([representedObject hasPrefix:@"{"] || [representedObject hasSuffix:@"}"]) {
    return NSTokenStyleSquared;
  }
  return NSTokenStyleNone;
}

@end
