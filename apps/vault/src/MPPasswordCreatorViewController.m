//
//  PasswordCreatorView.m
//  MacPass
//
//  Created by Michael Starke on 31.03.13.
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

#import "MPPasswordCreatorViewController.h"
#import "MPPasteBoardController.h"
#import "NSString+MPPasswordCreation.h"
#import "MPUniqueCharactersFormatter.h"
#import "MPSettingsHelper.h"
#import "MPDocument.h"
#import "MPModelChangeObserving.h"
#import "MPPrettyPasswordTransformer.h"
#import "MPNumberFormatter.h"
#import "vault_ui.h"


#import "MPFlagsHelper.h"

#import "KeePassKit/KeePassKit.h"
#import "HNHUi/HNHUi.h"

#define CREATOR_STRING(key, english) VAULT_UI_STRING(@"PasswordCreatorView", key, english)

/*
 
 0 - 20 Terrible
 21 - 31 Weak
 32 - 55 Good
 56 - 85 Excellent
 85 - Fantastic
 
 Scale 0-90
 */
typedef NS_ENUM(NSUInteger, MPPasswordRating) {
  MPPasswordTerrible = 10,
  MPPasswordWeak = 20,
  MPPasswordOk = 30,
  MPPasswordGood = 50,
  MPPasswordStrong = 60
};

#define MIN_PASSWORD_LENGTH 1
#define MAX_PASSWORD_LENGTH 256

@interface MPPasswordCreatorViewController ()

@property (nonatomic, copy) NSString *password;

@property (strong) NSTextField *passwordTextField;
@property (strong) NSTextField *passwordLengthTextField;
@property (strong) NSTextField *customCharactersTextField;
@property (strong) NSSlider *passwordLengthSlider;
@property (strong) NSButton *shouldCopyPasswordToPasteboardButton;
@property (strong) NSButton *upperCaseButton;
@property (strong) NSButton *lowerCaseButton;
@property (strong) NSButton *numbersButton;
@property (strong) NSButton *symbolsButton;
@property (strong) NSButton *customButton;
@property (strong) NSButton *ensureOccuranceButton;
@property (strong) NSButton *setDefaultButton;
@property (strong) NSTextField *entropyTextField;
@property (strong) NSLevelIndicator *entropyIndicator;
@property (strong) NSButton *useEntryDefaultsButton;

@property (nonatomic, copy) NSString *customString;
@property (nonatomic, assign) BOOL useCustomString;
@property (nonatomic, assign) BOOL ensureOccurance;
@property (nonatomic, assign) NSUInteger passwordLength;
@property (nonatomic, assign) CGFloat entropy;

@property (nonatomic, assign) BOOL useEntryDefaults;
@property (nonatomic, assign) MPPasswordCharacterFlags characterFlags;

@end

@implementation MPPasswordCreatorViewController

/*
 * init — a password generator set up from the defaults (the entry's own,
 * once an entry is set and has some).
 *
 * Inputs: none
 * Output: the controller.
 */
- (instancetype)init {
  self = [super initWithNibName:nil bundle:nil];
  if (self) {
    _password = @"";
    _entropy = 0.0;
    _useEntryDefaults = NO;
    _allowsEntryDefaults = NO;
    _ensureOccurance = NO;
    [self _setupDefaults];
  }
  return self;
}

/*
 * right_label — a right-aligned label for the generator's left column.
 *
 * Inputs:
 *   title — the label's text
 *
 * Output: the label.
 */
static NSTextField *
right_label(NSString *title)
{
  NSTextField *label = [NSTextField labelWithString:title];
  label.alignment = NSTextAlignmentRight;
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * character_button — a round-rect toggle for one group of characters
 * (A-Z, a-z, 0-9, #!?, Custom) that sends _toggleCharacters:.
 *
 * Inputs:
 *   title  — the button's title
 *   tag    — the group's MPPasswordCharacterFlags bit, 0 for Custom
 *   target — the generator
 *
 * Output: the button.
 */
static NSButton *
character_button(NSString *title, NSInteger tag, id target)
{
  NSButton *button = [NSButton buttonWithTitle:title target:target action:@selector(_toggleCharacters:)];
  [button setButtonType:NSButtonTypePushOnPushOff];
  button.bezelStyle = NSBezelStyleRoundRect;
  button.font = [NSFont systemFontOfSize:12];
  button.tag = tag;
  [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return button;
}

/*
 * text_field_with_hnhui_cell — a bezeled text field drawn by an
 * HNHUITextFieldCell, single line.
 *
 * Inputs:
 *   editable — whether the user may type in it (it is selectable either way)
 *
 * Output: the field.
 */
static NSTextField *
text_field_with_hnhui_cell(BOOL editable)
{
  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 21)];
  field.cell = [[HNHUITextFieldCell alloc] initTextCell:@""];
  field.editable = editable;
  field.selectable = YES;
  field.bezeled = YES;
  field.drawsBackground = YES;
  field.usesSingleLineMode = YES;
  field.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
  [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return field;
}

/*
 * build_character_box — builds the "Character options" box: the group
 * toggles in a row, the custom characters field under them, and "Use
 * characters from every group" below.
 *
 * Inputs: none
 * Output: the box; sets the toggle outlets, customCharactersTextField and
 *         ensureOccuranceButton.
 */
- (NSBox *)build_character_box {
  NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(17, 102, 317, 120)];
  box.title = CREATOR_STRING(@"332.title", @"Character options");
  box.autoresizesSubviews = NO;
  NSView *content = box.contentView;
  content.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  NSButton *upper = character_button(CREATOR_STRING(@"453.title", @"A-Z"), 1, self);
  NSButton *lower = character_button(CREATOR_STRING(@"457.title", @"a-z"), 2, self);
  NSButton *numbers = character_button(CREATOR_STRING(@"461.title", @"0-9"), 4, self);
  NSButton *symbols = character_button(CREATOR_STRING(@"465.title", @"#!?"), 8, self);
  NSButton *custom = character_button(CREATOR_STRING(@"469.title", @"Custom"), 0, self);
  NSTextField *custom_characters = text_field_with_hnhui_cell(YES);
  custom_characters.lineBreakMode = NSLineBreakByTruncatingTail;
  NSButton *ensure = [NSButton checkboxWithTitle:CREATOR_STRING(@"CMc-Uh-Fo5.title", @"Use characters from every group") target:nil action:nil];
  [ensure setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  for(NSView *view in @[custom_characters, upper, lower, numbers, symbols, custom, ensure]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
  }
  [NSLayoutConstraint activateConstraints:@[
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:ensure.trailingAnchor constant:20],
    [ensure.topAnchor constraintEqualToAnchor:custom_characters.bottomAnchor constant:8],
    [ensure.leadingAnchor constraintEqualToAnchor:custom_characters.leadingAnchor],
    [content.bottomAnchor constraintEqualToAnchor:ensure.bottomAnchor constant:20],
    [box.trailingAnchor constraintGreaterThanOrEqualToAnchor:custom.trailingAnchor constant:16],
    [custom_characters.topAnchor constraintEqualToAnchor:box.topAnchor constant:52],
    [symbols.leadingAnchor constraintEqualToAnchor:numbers.trailingAnchor constant:8],
    [custom.leadingAnchor constraintEqualToAnchor:symbols.trailingAnchor constant:8],
    [numbers.leadingAnchor constraintEqualToAnchor:lower.trailingAnchor constant:8],
    [custom.topAnchor constraintEqualToAnchor:box.topAnchor constant:25],
    [lower.topAnchor constraintEqualToAnchor:box.topAnchor constant:25],
    [numbers.topAnchor constraintEqualToAnchor:box.topAnchor constant:25],
    [lower.leadingAnchor constraintEqualToAnchor:upper.trailingAnchor constant:8],
    [box.trailingAnchor constraintEqualToAnchor:custom_characters.trailingAnchor constant:16],
    [upper.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:16],
    [symbols.topAnchor constraintEqualToAnchor:box.topAnchor constant:25],
    [custom_characters.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:16],
    [upper.topAnchor constraintEqualToAnchor:box.topAnchor constant:25],
  ]];

  self.upperCaseButton = upper;
  self.lowerCaseButton = lower;
  self.numbersButton = numbers;
  self.symbolsButton = symbols;
  self.customButton = custom;
  self.customCharactersTextField = custom_characters;
  self.ensureOccuranceButton = ensure;
  return box;
}

/*
 * loadView — builds the password generator MacPass's PasswordCreatorView
 * interface file held: the password with a regenerate button, the length
 * (slider and field), the entropy (level and bits), the character options
 * box, the pasteboard and entry-default checkboxes, and Set Default, Cancel
 * and Use Password along the bottom. Then wires it up (-configure_view).
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 351, 330)];
  view.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

  NSTextField *password_label = right_label(CREATOR_STRING(@"149.title", @"Password:"));
  [password_label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSTextField *password = text_field_with_hnhui_cell(NO);
  password.lineBreakMode = NSLineBreakByTruncatingMiddle;
  password.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  [password setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [password setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSSlider *length_slider = [NSSlider sliderWithValue:50 minValue:0 maxValue:100 target:nil action:nil];
  length_slider.tickMarkPosition = NSTickMarkPositionAbove;
  [length_slider setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *length_label = right_label(CREATOR_STRING(@"179.title", @"Length:"));
  NSTextField *length = [NSTextField textFieldWithString:@""];
  length.formatter = [[MPNumberFormatter alloc] init];
  [length setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSBox *box = [self build_character_box];

  NSButton *use_password = [NSButton buttonWithTitle:CREATOR_STRING(@"495.title", @"Use Password") target:self action:@selector(_usePassword:)];
  [use_password setContentCompressionResistancePriority:749 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSButton *copy_to_pasteboard = [NSButton checkboxWithTitle:CREATOR_STRING(@"501.title", @"Copy password to pasteboard") target:nil action:nil];
  NSButton *regenerate = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameRefreshTemplate] target:self action:@selector(_generatePassword:)];
  regenerate.bezelStyle = NSBezelStyleToolbar;
  regenerate.imageScaling = NSImageScaleProportionallyDown;
  NSButton *cancel = [NSButton buttonWithTitle:CREATOR_STRING(@"614.title", @"Cancel") target:self action:@selector(_cancel:)];

  NSLevelIndicator *entropy_indicator = [[NSLevelIndicator alloc] initWithFrame:NSMakeRect(0, 0, 173, 18)];
  entropy_indicator.cell = [[HNHUILevelIndicatorCell alloc] initWithLevelIndicatorStyle:NSLevelIndicatorStyleContinuousCapacity];
  entropy_indicator.maxValue = 90;
  entropy_indicator.warningValue = 55;
  entropy_indicator.criticalValue = 30;
  entropy_indicator.doubleValue = 10;
  [entropy_indicator setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *entropy_label = right_label(CREATOR_STRING(@"647.title", @"Entropy:"));
  NSTextField *entropy = [NSTextField labelWithString:@""];
  entropy.lineBreakMode = NSLineBreakByTruncatingTail;
  NSNumberFormatter *bits = [[NSNumberFormatter alloc] init];
  bits.formatterBehavior = NSNumberFormatterBehavior10_4;
  bits.positiveFormat = @"# bit";
  bits.negativeFormat = @"# bit";
  bits.usesGroupingSeparator = NO;
  bits.minimumIntegerDigits = 0;
  bits.maximumIntegerDigits = 309;
  bits.positivePrefix = @"";
  bits.positiveSuffix = @" bit";
  bits.negativePrefix = @"-";
  bits.negativeSuffix = @" bit";
  entropy.formatter = bits;
  [entropy setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *set_default = [NSButton buttonWithTitle:CREATOR_STRING(@"Wvs-Md-Ob8.title", @"Set Default") target:self action:@selector(_setDefault:)];
  NSButton *use_entry_defaults = [NSButton checkboxWithTitle:CREATOR_STRING(@"cfZ-5F-Nge.title", @"Use default only for selected entry") target:nil action:nil];

  for(NSView *subview in @[password_label, password, length_slider, length_label, length, box, use_password,
                           copy_to_pasteboard, regenerate, cancel, entropy_indicator, entropy_label, entropy,
                           set_default, use_entry_defaults]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [password.widthAnchor constraintGreaterThanOrEqualToConstant:200],
    [length.widthAnchor constraintGreaterThanOrEqualToConstant:32],
    [password_label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [password.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:length.trailingAnchor constant:20],
    [password_label.firstBaselineAnchor constraintEqualToAnchor:password.firstBaselineAnchor],
    [length.leadingAnchor constraintEqualToAnchor:length_slider.trailingAnchor constant:8],
    [length.centerYAnchor constraintEqualToAnchor:length_slider.centerYAnchor],
    [length_label.firstBaselineAnchor constraintEqualToAnchor:length_slider.firstBaselineAnchor],
    [box.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:use_password.bottomAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:use_password.trailingAnchor constant:20],
    [copy_to_pasteboard.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [length.topAnchor constraintEqualToAnchor:regenerate.bottomAnchor constant:8],
    [regenerate.leadingAnchor constraintEqualToAnchor:password.trailingAnchor constant:8],
    [regenerate.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [password.leadingAnchor constraintEqualToAnchor:password_label.trailingAnchor constant:8],
    [view.bottomAnchor constraintEqualToAnchor:cancel.bottomAnchor constant:20],
    [use_password.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [length_slider.leadingAnchor constraintEqualToAnchor:entropy_indicator.leadingAnchor],
    [length_slider.leadingAnchor constraintEqualToAnchor:length_label.trailingAnchor constant:8],
    [entropy_label.topAnchor constraintEqualToAnchor:view.topAnchor constant:84],
    [entropy_indicator.leadingAnchor constraintEqualToAnchor:entropy_label.trailingAnchor constant:8],
    [entropy.firstBaselineAnchor constraintEqualToAnchor:entropy_label.firstBaselineAnchor],
    [box.topAnchor constraintEqualToAnchor:entropy_label.bottomAnchor constant:8],
    [box.topAnchor constraintEqualToAnchor:entropy_indicator.bottomAnchor constant:8],
    [copy_to_pasteboard.topAnchor constraintEqualToAnchor:box.bottomAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:regenerate.trailingAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:entropy.trailingAnchor constant:20],
    [entropy.leadingAnchor constraintEqualToAnchor:entropy_indicator.trailingAnchor constant:8],
    [view.trailingAnchor constraintEqualToAnchor:entropy.trailingAnchor constant:20],
    [entropy_indicator.leadingAnchor constraintEqualToAnchor:password.leadingAnchor],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:set_default.trailingAnchor constant:12],
    [entropy_label.trailingAnchor constraintEqualToAnchor:length_label.trailingAnchor],
    [set_default.leadingAnchor constraintEqualToAnchor:copy_to_pasteboard.leadingAnchor],
    [use_entry_defaults.topAnchor constraintEqualToAnchor:copy_to_pasteboard.bottomAnchor constant:6],
    [password_label.trailingAnchor constraintEqualToAnchor:length_label.trailingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:use_entry_defaults.trailingAnchor constant:20],
    [regenerate.leadingAnchor constraintEqualToAnchor:length.leadingAnchor],
    [cancel.topAnchor constraintGreaterThanOrEqualToAnchor:use_entry_defaults.bottomAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:set_default.bottomAnchor constant:20],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:copy_to_pasteboard.trailingAnchor constant:20],
    [entropy_label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [length_label.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [copy_to_pasteboard.leadingAnchor constraintEqualToAnchor:use_entry_defaults.leadingAnchor],
  ]];

  self.view = view;
  self.passwordTextField = password;
  self.passwordLengthSlider = length_slider;
  self.passwordLengthTextField = length;
  self.shouldCopyPasswordToPasteboardButton = copy_to_pasteboard;
  self.entropyIndicator = entropy_indicator;
  self.entropyTextField = entropy;
  self.setDefaultButton = set_default;
  self.useEntryDefaultsButton = use_entry_defaults;
  [self configure_view];
}

/*
 * configure_view — sets up the controls once they exist (MacPass did this
 * in -awakeFromNib): the length range, the custom characters formatter,
 * the bindings to the generator's settings and the user defaults, and the
 * character group tags; then makes the first password.
 *
 * Inputs: none
 * Output: none
 */
- (void)configure_view {
  self.setDefaultButton.enabled = NO;
  [self _updateSetDefaultsButton:NO];
  
  self.passwordLengthSlider.minValue = MIN_PASSWORD_LENGTH;
  self.passwordLengthSlider.maxValue = MAX_PASSWORD_LENGTH;
  self.passwordLengthSlider.continuous = YES;
  
  self.customCharactersTextField.stringValue = self.customString;
  
  /* Value Transformer */
  id formatter = [[MPUniqueCharactersFormatter alloc] init];
  self.customCharactersTextField.formatter = formatter;
  
  [self.passwordLengthSlider bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(passwordLength)) options:nil];
  [self.passwordLengthTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(passwordLength)) options:nil];
  [self.passwordTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(password)) options:@{ NSValueTransformerNameBindingOption: MPPrettyPasswordTransformerName }];
  
  [self.entropyIndicator bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(entropy)) options:nil];
  [self.entropyTextField bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(entropy)) options:nil];
  
  self.customCharactersTextField.delegate = self;
  [self.customButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(useCustomString)) options:nil];
  
  [self.ensureOccuranceButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(ensureOccurance)) options:nil];
  
  NSString *copyToPasteBoardKeyPath = [MPSettingsHelper defaultControllerPathForKey:kMPSettingsKeyCopyGeneratedPasswordToClipboard];
  NSUserDefaultsController *defaultsController = NSUserDefaultsController.sharedUserDefaultsController;
  [self.shouldCopyPasswordToPasteboardButton bind:NSValueBinding toObject:defaultsController withKeyPath:copyToPasteBoardKeyPath options:nil];
  
  if(self.allowsEntryDefaults) {
    [self.useEntryDefaultsButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(useEntryDefaults)) options:nil];
  }
  else {
    self.useEntryDefaultsButton.enabled = self.allowsEntryDefaults;
  }
  
  self.numbersButton.tag = MPPasswordCharactersNumbers;
  self.upperCaseButton.tag = MPPasswordCharactersUpperCase;
  self.lowerCaseButton.tag = MPPasswordCharactersLowerCase;
  self.symbolsButton.tag = MPPasswordCharactersSymbols;
  
  [self reset];
}

- (void)reset {
  [self _resetCharacters];
  [self _generatePassword:self];
}

#pragma mark -
#pragma mark Key Events

- (void)flagsChanged:(NSEvent *)theEvent {
  if(!self.allowsEntryDefaults || (nil == [self _currentEntryDefaults])) {
    return; // We aren't using entry so just leave;
  }
  BOOL deleteEntryDefaults = MPIsFlagSetInOptions(NSEventModifierFlagOption, NSEvent.modifierFlags);
  [self _updateSetDefaultsButton:deleteEntryDefaults];
}

#pragma mark -
#pragma mark Actions

- (IBAction)_generatePassword:(id)sender {
  self.password = [NSString passwordWithCharactersets:self.characterFlags
                                 withCustomCharacters:self._customCharacters
                                      ensureOccurence:self.ensureOccurance
                                               length:self.passwordLength];
}

- (NSString *)_customCharacters{
  if(self.useCustomString && self.customCharactersTextField.stringValue.length > 0) {
    return self.customCharactersTextField.stringValue;
  }
  else{
    return @"";
  }
  
}

- (IBAction)_toggleCharacters:(id)sender {
  self.setDefaultButton.enabled = YES;
  self.characterFlags ^= [sender tag];
  [self reset];
}

- (IBAction)_usePassword:(id)sender {
  if(self.shouldCopyPasswordToPasteboardButton.state == NSControlStateValueOn) {
    [MPPasteBoardController.defaultController copyObject:self.password];
  }
  KPKEntry *entry = self.representedObject;
  if(entry && self.password.length > 0) {
    [self.observer willChangeModelProperty];
    entry.password = self.password;
    [self.observer didChangeModelProperty];
  }
  if(self.presentingViewController) {
    [self dismissController:sender];
  }
  else {
    [self.view.window performClose:sender];
  }
}

- (IBAction)_cancel:(id)sender {
  if(self.presentingViewController) {
    [self dismissController:sender];
  }
  else {
    [self.view.window performClose:sender];
  }
}

- (IBAction)_setDefault:(id)sender {
  if(self.useEntryDefaults && self.representedObject) {
    NSMutableDictionary *entryDefaults = [[self _currentEntryDefaults] mutableCopy];
    if(!entryDefaults) {
      entryDefaults = [[NSMutableDictionary alloc] initWithCapacity:4]; // we will only add one enty to new settings
    }
    entryDefaults[kMPSettingsKeyDefaultPasswordLength] = @(self.passwordLength);
    entryDefaults[kMPSettingsKeyPasswordCharacterFlags] = @(self.characterFlags);
    entryDefaults[kMPSettingsKeyPasswordUseCustomString] = @(self.useCustomString);
    entryDefaults[kMPSettingsKeyPasswordCustomString] = self.customCharactersTextField.stringValue;
    entryDefaults[kMPSettingsKeyPasswordEnsureOccurance] = @(self.ensureOccurance);
    NSMutableDictionary *availableDefaults = [[self _availableEntryDefaults] mutableCopy];
    if(!availableDefaults) {
      availableDefaults = [[NSMutableDictionary alloc] initWithCapacity:1];
    }
    availableDefaults[[self.representedObject uuid].UUIDString] = entryDefaults;
    [NSUserDefaults.standardUserDefaults setObject:availableDefaults forKey:kMPSettingsKeyPasswordDefaultsForEntry];
  }
  else if(!self.useEntryDefaults) {
    [NSUserDefaults.standardUserDefaults setInteger:self.passwordLength forKey:kMPSettingsKeyDefaultPasswordLength];
    [NSUserDefaults.standardUserDefaults setInteger:self.characterFlags forKey:kMPSettingsKeyPasswordCharacterFlags];
    [NSUserDefaults.standardUserDefaults setBool:self.useCustomString forKey:kMPSettingsKeyPasswordUseCustomString];
    [NSUserDefaults.standardUserDefaults setObject:self.customCharactersTextField.stringValue forKey:kMPSettingsKeyPasswordCustomString];
    [NSUserDefaults.standardUserDefaults setBool:self.ensureOccurance forKey:kMPSettingsKeyPasswordEnsureOccurance];
  }
  else {
    NSLog(@"Cannot set password generator defaults. Inconsistent state. Aborting.");
  }
  self.setDefaultButton.enabled = NO;
}

- (IBAction)_resetEntryDefaults:(id)sender {
  NSMutableDictionary *entryDefaults = [[self _currentEntryDefaults] mutableCopy];
  if(!entryDefaults) {
    return; // We have no defaults, hence nothing to delete
  }
  NSMutableDictionary *availableDefaults = [[self _availableEntryDefaults] mutableCopy];
  NSAssert(availableDefaults, @"Password generator defaults for should be present!");
  [availableDefaults removeObjectForKey:[self.representedObject uuid].UUIDString];
  [NSUserDefaults.standardUserDefaults setObject:availableDefaults forKey:kMPSettingsKeyPasswordDefaultsForEntry];
  self.useEntryDefaults = NO; /* Resetting the UI and Defaults is handled via the setter */
  [self _updateSetDefaultsButton:NO];
}

#pragma mark -
#pragma mark Custom Setter

- (void)setUseEntryDefaults:(BOOL)useEntryDefaults {
  if(self.useEntryDefaults != useEntryDefaults) {
    _useEntryDefaults = useEntryDefaults;
    self.setDefaultButton.enabled = YES;
    [self _setupDefaults];
    [self reset];
  }
}

- (void)setRepresentedObject:(id)representedObject {
  [super setRepresentedObject:representedObject];
  self.useEntryDefaults = [self _hasValidDefaultsForCurrentEntry];
}

- (void)setPassword:(NSString *)password {
  if(![_password isEqualToString:password]) {
    _password = [password copy];
    NSString *customString = self.useCustomString ? self.customCharactersTextField.stringValue : nil;
    self.entropy = [password entropyWhithCharacterSet:self.characterFlags customCharacters:customString ensureOccurance:self.ensureOccurance];
  }
}

- (void)setUseCustomString:(BOOL)useCustomString {
  if(self.useCustomString != useCustomString) {
    self.setDefaultButton.enabled = YES;
    _useCustomString = useCustomString;
    [self _resetCharacters];
  }
}

- (void)setPasswordLength:(NSUInteger)passwordLength {
  if(self.passwordLength != passwordLength) {
    self.setDefaultButton.enabled = YES;
    _passwordLength = passwordLength;
    [self _resetCharacters];
    [self _generatePassword:nil];
  }
}

- (void)setEnsureOccurance:(BOOL)useCharacterFromEachGroup {
  if(self.ensureOccurance != useCharacterFromEachGroup) {
    self.setDefaultButton.enabled = YES;
    _ensureOccurance = useCharacterFromEachGroup;
    [self _resetCharacters];
    [self _generatePassword:nil];
  }
}

#pragma mark -
#pragma mark NSTextFieldDelegate

- (void)controlTextDidChange:(NSNotification *)obj {
  if([obj object] == self.customCharactersTextField) {
    self.setDefaultButton.enabled = YES;
    [self _resetCharacters];
    [self _generatePassword:nil];
  }
}

#pragma mark -
#pragma mark Helper
- (void)_updateSetDefaultsButton:(BOOL)shouldDeleteEntryDefaults {
  if(shouldDeleteEntryDefaults) {
    self.setDefaultButton.title = NSLocalizedString(@"PASSWORD_GENERATOR_RESET_ENTRY_DEFAULTS", "Button to reset the password defaults for a single entry");
    self.setDefaultButton.enabled = YES;
    self.setDefaultButton.action = @selector(_resetEntryDefaults:);
  }
  else {
    self.setDefaultButton.title = NSLocalizedString(@"PASSWORD_GENERATOR_SET_DEFAULTS", "Button to set the defaults of the password generator");
    self.setDefaultButton.action = @selector(_setDefault:);
  }
}

- (NSDictionary *)_availableEntryDefaults {
  return [NSUserDefaults.standardUserDefaults dictionaryForKey:kMPSettingsKeyPasswordDefaultsForEntry];
}

- (NSDictionary *)_currentEntryDefaults {
  if(self.representedObject) {
    NSAssert([self.representedObject isKindOfClass:KPKEntry.class], @"Only KPKEntry as represented object supported!");
    return [self _availableEntryDefaults][[self.representedObject uuid].UUIDString];
  }
  return nil;
}

- (void)_setupDefaults {
  NSDictionary *entryDefaults = [self _currentEntryDefaults];
  if(entryDefaults && self.useEntryDefaults) {
    self.passwordLength = [entryDefaults[kMPSettingsKeyDefaultPasswordLength] integerValue];
    self.characterFlags = [entryDefaults[kMPSettingsKeyPasswordCharacterFlags] integerValue];
    self.useCustomString = [entryDefaults[kMPSettingsKeyPasswordUseCustomString] boolValue];
    self.customString = entryDefaults[kMPSettingsKeyPasswordCustomString];
    self.ensureOccurance = [entryDefaults[kMPSettingsKeyPasswordEnsureOccurance] boolValue];
  }
  else {
    self.passwordLength = [NSUserDefaults.standardUserDefaults integerForKey:kMPSettingsKeyDefaultPasswordLength];
    self.characterFlags = [NSUserDefaults.standardUserDefaults integerForKey:kMPSettingsKeyPasswordCharacterFlags];
    self.useCustomString = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyPasswordUseCustomString];
    self.customString = [NSUserDefaults.standardUserDefaults stringForKey:kMPSettingsKeyPasswordCustomString];
    self.ensureOccurance = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyPasswordEnsureOccurance];
  }
}

- (BOOL)_hasValidDefaultsForCurrentEntry {
  return (nil != [self _currentEntryDefaults]);
}

- (void)_resetCharacters {
  if(self.useCustomString) {
    self.customButton.state = NSControlStateValueOn;
  }
  self.customCharactersTextField.enabled = self.useCustomString;
  
  /* Set to defaults, if we got nothing */
  if(self.characterFlags == 0 && !self.useCustomString) {
    self.characterFlags = MPPasswordCharactersAll;
  }
  
  const BOOL userLowercase = (0 != (MPPasswordCharactersLowerCase & self.characterFlags));
  const BOOL useUppercase = (0 != (MPPasswordCharactersUpperCase & self.characterFlags));
  const BOOL useNumbers = (0 != (MPPasswordCharactersNumbers & self.characterFlags));
  const BOOL useSymbols = (0 != (MPPasswordCharactersSymbols & self.characterFlags));
  
  self.upperCaseButton.state = (useUppercase ? NSControlStateValueOn : NSControlStateValueOff);
  self.lowerCaseButton.state = (userLowercase ? NSControlStateValueOn : NSControlStateValueOff);
  self.numbersButton.state = (useNumbers ? NSControlStateValueOn : NSControlStateValueOff);
  self.symbolsButton.state = (useSymbols ? NSControlStateValueOn : NSControlStateValueOff);

  // ensure minimum character lenght
  if(self.ensureOccurance) {
    NSUInteger minimumLength = [NSString minimumPasswordLengthWithCharacterSet:self.characterFlags customCharacters:[self _customCharacters] ensureOccurance:self.ensureOccurance];
    if(self.passwordLength < minimumLength) {
      self.passwordLength = minimumLength;
    }
  }
  
}
@end
