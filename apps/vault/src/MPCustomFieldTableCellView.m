//
//  MPCustomFieldTableCellView.m
//  MacPass
//
//  Created by Michael Starke on 28.06.13.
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

#import "MPCustomFieldTableCellView.h"
#import "MPDocument.h"
#import "MPInspectorViewController.h"

#import <HNHUi/HNHUi.h>

@implementation MPCustomFieldTableCellView

- (instancetype)init_with_identifier:(NSUserInterfaceItemIdentifier)identifier
                         protectable:(BOOL)protectable
                            editable:(BOOL)editable
                   label_placeholder:(NSString *)label_placeholder
                   value_placeholder:(NSString *)value_placeholder {
  self = [super initWithFrame:NSMakeRect(0, 0, 227, 53)];
  if(!self) {
    return nil;
  }
  self.identifier = identifier;
  self.translatesAutoresizingMaskIntoConstraints = NO;

  NSTextField *value_field = inspector_field(protectable ? HNHUISecureTextField.class : HNHUITextField.class);
  value_field.cell.truncatesLastVisibleLine = YES;
  value_field.editable = editable;
  value_field.selectable = editable;
  value_field.placeholderString = value_placeholder;
  if(protectable) {
    value_field.contentType = NSTextContentTypeOneTimeCode;
  }

  NSTextField *label_field = inspector_caption(@"");
  label_field.editable = editable;
  label_field.selectable = editable;
  label_field.cell.scrollable = YES;
  label_field.cell.sendsActionOnEndEditing = YES;
  label_field.placeholderString = label_placeholder;
  [label_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *remove_button = inspector_image_button(NSImageNameRemoveTemplate, nil, NULL, NO);

  [self addSubview:value_field];
  [self addSubview:label_field];
  [self addSubview:remove_button];
  [NSLayoutConstraint activateConstraints:@[
    [value_field.widthAnchor constraintGreaterThanOrEqualToConstant:50],
    [label_field.heightAnchor constraintEqualToConstant:14],
    [label_field.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3],
    [label_field.trailingAnchor constraintEqualToAnchor:remove_button.trailingAnchor],
    [label_field.topAnchor constraintEqualToAnchor:self.topAnchor],
    [value_field.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3],
    [value_field.topAnchor constraintEqualToAnchor:label_field.bottomAnchor constant:8],
    [self.bottomAnchor constraintEqualToAnchor:value_field.bottomAnchor constant:10],
    [remove_button.topAnchor constraintEqualToAnchor:value_field.topAnchor],
  ]];

  if(protectable) {
    NSButton *protected_button = inspector_image_button(NSImageNameLockLockedTemplate, nil, NULL, YES);
    protected_button.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:protected_button];
    [NSLayoutConstraint activateConstraints:@[
      [protected_button.leadingAnchor constraintEqualToAnchor:value_field.trailingAnchor constant:8],
      [protected_button.topAnchor constraintEqualToAnchor:value_field.topAnchor],
      [remove_button.leadingAnchor constraintEqualToAnchor:protected_button.trailingAnchor constant:12],
      [self.trailingAnchor constraintEqualToAnchor:remove_button.trailingAnchor constant:30],
    ]];
    self.protectedButton = protected_button;
  }
  else {
    [NSLayoutConstraint activateConstraints:@[
      [remove_button.widthAnchor constraintEqualToConstant:32],
      [remove_button.leadingAnchor constraintEqualToAnchor:value_field.trailingAnchor constant:8],
      [self.trailingAnchor constraintEqualToAnchor:remove_button.trailingAnchor constant:1],
    ]];
  }

  self.labelTextField = label_field;
  self.valueTextField = value_field;
  self.removeButton = remove_button;
  return self;
}

- (void)objectDidBeginEditing:(id)editor {
  [self.window.windowController.document objectDidBeginEditing:editor];
}

- (void)objectDidEndEditing:(id)editor {
  [self.window.windowController.document objectDidEndEditing:editor];
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
  super.backgroundStyle = NSBackgroundStyleNormal;
}

- (void)setValue:(id)value forKeyPath:(NSString *)keyPath {
  if([keyPath hasPrefix:@"objectValue."]) {
    [self.observer willChangeModelProperty];
    [super setValue:value forKeyPath:keyPath];
    [self.observer didChangeModelProperty];
  }
  else {
    [super setValue:value forKeyPath:keyPath];
  }
}

@end
