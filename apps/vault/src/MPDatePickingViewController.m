//
//  MPDatePickingViewController.m
//  MacPass
//
//  Created by Michael Starke on 27.07.13.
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

#import "MPDatePickingViewController.h"

#import "MPDocument.h"

#import "KeePassKit/KeePassKit.h"

#import "vault_ui.h"

#define DATE_STRING(key, english) VAULT_UI_STRING(@"DatePickingView", key, english)

typedef NS_ENUM(NSUInteger, MPDatePreset) {
  MPDatePresetNone,
  MPDatePresetTomorrow,
  MPDatePresetOneWeek,
  MPDatePresetOneMonth,
  MPDatePreset90Days,
  MPDatePresetOneYear,
};

@interface MPDatePickingViewController ()

@property (nullable, weak) NSDatePicker *datePicker;
@property (nullable, weak) NSPopUpButton *presetPopupButton;

@end

@implementation MPDatePickingViewController

/*
 * loadView — builds the expiry date popover (what MacPass's
 * DatePickingView interface file held): a date and time picker, a popup of
 * presets (tomorrow, a week, ...) and Cancel and Use Date buttons; then
 * fills the preset menu and shows the node's expiry date.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 190, 132)];

  NSDatePicker *date_picker = [[NSDatePicker alloc] initWithFrame:NSMakeRect(20, 88, 153, 28)];
  date_picker.translatesAutoresizingMaskIntoConstraints = NO;
  date_picker.bezeled = YES;
  date_picker.datePickerElements = NSDatePickerElementFlagYearMonthDay | NSDatePickerElementFlagHourMinute;
  [date_picker setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
  [date_picker setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSPopUpButton *preset_popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(17, 44, 157, 25) pullsDown:NO];
  preset_popup.translatesAutoresizingMaskIntoConstraints = NO;
  preset_popup.font = [NSFont menuFontOfSize:0];
  preset_popup.target = self;
  preset_popup.action = @selector(setDatePreset:);
  [preset_popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *use_button = [NSButton buttonWithTitle:DATE_STRING(@"26.title", @"Use Date") target:self action:@selector(useDate:)];
  NSButton *cancel_button = [NSButton buttonWithTitle:DATE_STRING(@"30.title", @"Cancel") target:self action:@selector(cancel:)];
  for(NSButton *button in @[ use_button, cancel_button ]) {
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh + 1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view addSubview:button];
  }
  [view addSubview:date_picker];
  [view addSubview:preset_popup];
  [NSLayoutConstraint activateConstraints:@[
    [date_picker.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [date_picker.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:date_picker.trailingAnchor constant:20],
    [preset_popup.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:preset_popup.trailingAnchor constant:20],
    [preset_popup.topAnchor constraintEqualToAnchor:date_picker.bottomAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:use_button.trailingAnchor constant:20],
    [cancel_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:use_button.bottomAnchor constant:20],
    [use_button.centerYAnchor constraintEqualToAnchor:cancel_button.centerYAnchor],
    [use_button.leadingAnchor constraintEqualToAnchor:cancel_button.trailingAnchor constant:12],
    [use_button.topAnchor constraintEqualToAnchor:preset_popup.bottomAnchor constant:8],
  ]];

  self.view = view;
  self.datePicker = date_picker;
  self.presetPopupButton = preset_popup;

  NSMenu *presetMenu = [[NSMenu alloc] init];
  NSUInteger tags[] = { MPDatePresetTomorrow, MPDatePresetOneWeek, MPDatePresetOneMonth, MPDatePreset90Days, MPDatePresetOneYear };
  NSArray *dateItems = @[ NSLocalizedString(@"TOMORROW", "preset to expire tomorrow"),
                          NSLocalizedString(@"ONE_WEEK", "preset to expire after one week from now"),
                          NSLocalizedString(@"ONE_MONTH", "preset to expire after one montch from now"),
                          NSLocalizedString(@"90_DAYS", "preset to expire after 90 days from now"),
                          NSLocalizedString(@"ONE_YEAR", "preset to expire after one year from now") ];
  
  NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"SELECT_DATE_PRESET", "Menu item title for the expiry preset selection menu in the date picker") action:NULL keyEquivalent:@""];
  item.tag = MPDatePresetNone;
  [presetMenu addItem:item];
  [presetMenu addItem:[NSMenuItem separatorItem]];
  
  for(NSUInteger iIndex = 0; iIndex < sizeof(tags)/sizeof(NSUInteger); iIndex++) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:dateItems[iIndex] action:NULL keyEquivalent:@""];
    item.tag = tags[iIndex];
    [presetMenu addItem:item];
  }
  
  self.datePicker.dateValue = self.representedObject ? [self.representedObject timeInfo].expirationDate : NSDate.date;
  self.presetPopupButton.menu = presetMenu;
}

- (void)setRepresentedObject:(id)representedObject {
  [super setRepresentedObject:representedObject];
  if(self.representedObject) {
    self.datePicker.dateValue = [self.representedObject timeInfo].expirationDate;
  }
}

- (IBAction)useDate:(id)sender {
  [self.observer willChangeModelProperty];
  [self.representedObject timeInfo].expirationDate = self.datePicker.dateValue;
  [self.observer didChangeModelProperty];
  [self dismissController:sender];
}

- (IBAction)cancel:(id)sender {
  [self dismissController:sender];
}

- (IBAction)setDatePreset:(id)sender {
  NSCalendar *gregorian = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
  NSDateComponents *offsetComponents = [[NSDateComponents alloc] init];

  MPDatePreset preset = ((NSPopUpButton *)sender).selectedTag;
  switch(preset) {
    case MPDatePresetTomorrow:
      offsetComponents.day = 1;
      break;
    case MPDatePresetOneWeek:
      offsetComponents.weekOfMonth = 1;
      break;
    case MPDatePresetOneMonth:
      offsetComponents.month = 1;
      break;
    case MPDatePreset90Days:
      offsetComponents.day = 90;
      break;
    case MPDatePresetOneYear:
      offsetComponents.year = 1;
      break;
    case MPDatePresetNone:
    default:
      return; // Nothing to do;
  }
  self.datePicker.dateValue = [gregorian dateByAddingComponents:offsetComponents toDate:NSDate.date options:0];
}

@end
