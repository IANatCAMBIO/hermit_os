//
//  MPPasswordInputController.m
//  MacPass
//
//  Created by Michael Starke on 17.02.13.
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

#import "composite_key.h"
#import "MPPasswordInputController.h"
#import "MPAppDelegate.h"
#import "MPDocumentWindowController.h"
#import "MPDocument.h"
#import "MPPathControl.h"
#import "MPTouchBarButtonCreator.h"
#import "MPConstants.h"

#import "HNHUi/HNHUi.h"

#import "NSError+Messages.h"
#import "vault_ui.h"
#import "shared_ui.h"

#define INPUT_STRING(key, english) VAULT_UI_STRING(@"PasswordInputView", key, english)

@interface MPPasswordInputController ()

@property (strong) NSButton *showPasswordButton;
@property (weak) HNHUISecureTextField *passwordTextField;
@property (weak) MPPathControl *keyPathControl;
@property (weak) NSImageView *messageImageView;
@property (weak) NSTextField *messageInfoTextField;
@property (strong) NSTextField *keyFileWarningTextField;
@property (weak) NSButton *togglePasswordButton;
@property (weak) NSButton *enablePasswordCheckBox;
@property (weak) NSButton *unlockButton;
@property (weak) NSButton *cancelButton;
@property (weak) NSButton *resetKeyFileButton;
@property (weak) NSProgressIndicator *spinner;
@property (nonatomic, assign) BOOL waiting; // for the handler's answer

@property (copy) NSString *message;
@property (copy) NSString *cancelLabel;

@property (assign) BOOL showPassword;
@property (nonatomic, assign) BOOL enablePassword;
@property (copy) passwordInputCompletionBlock completionHandler;

@end

@implementation MPPasswordInputController

/*
 * loadView — builds the unlock view MacPass's PasswordInputView interface
 * file held, centred on the password field: a message icon and line above
 * it; the Password check box to its left and the show-password toggle to
 * its right; the key file path control below it, labelled Keyfile, with a
 * clear button and a warning line under it; and Cancel and Unlock.
 * -viewDidLoad then binds the controls.
 *
 * Inputs: none
 * Output: none; sets self.view and the controls' properties.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 508, 526)];
  view.translatesAutoresizingMaskIntoConstraints = NO;
  [view setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSButton *unlockButton = [NSButton buttonWithTitle:INPUT_STRING(@"3.title", @"Unlock") target:self action:@selector(_submit:)];
  unlockButton.keyEquivalent = @"\r";

  NSTextField *keyFileLabel = [NSTextField labelWithString:INPUT_STRING(@"18.title", @"Keyfile")];
  keyFileLabel.lineBreakMode = NSLineBreakByClipping;

  MPPathControl *keyPathControl = [[MPPathControl alloc] initWithFrame:NSMakeRect(156, 222, 197, 25)];
  keyPathControl.pathStyle = NSPathStylePopUp;
  keyPathControl.editable = YES;
  keyPathControl.allowsExpansionToolTips = YES;
  keyPathControl.alignment = NSTextAlignmentLeft;
  keyPathControl.font = [NSFont systemFontOfSize:NSFont.systemFontSize];

  NSImageView *messageImageView = shared_ui_image_view(nil, 48, 48);
  messageImageView.imageScaling = NSImageScaleProportionallyUpOrDown;
  messageImageView.refusesFirstResponder = YES;

  NSTextField *messageInfoTextField = [NSTextField labelWithString:INPUT_STRING(@"269.title", @"Wrong password!")];
  messageInfoTextField.lineBreakMode = NSLineBreakByClipping;

  HNHUISecureTextField *passwordTextField = (HNHUISecureTextField *)vault_ui_password_field(INPUT_STRING(@"339.placeholderString", @"Enter Password"));
  passwordTextField.nextKeyView = keyPathControl;

  NSButton *togglePasswordButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameQuickLookTemplate] target:nil action:NULL];
  [togglePasswordButton setButtonType:NSButtonTypeOnOff];
  togglePasswordButton.imagePosition = NSImageOnly;

  NSButton *resetKeyFileButton = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameStopProgressTemplate] target:self action:@selector(resetKeyFile:)];
  resetKeyFileButton.imagePosition = NSImageOnly;

  NSButton *enablePasswordCheckBox = [NSButton checkboxWithTitle:INPUT_STRING(@"IU9-5u-jn9.title", @"Password") target:nil action:NULL];
  enablePasswordCheckBox.state = NSControlStateValueOn;

  NSButton *cancelButton = [NSButton buttonWithTitle:INPUT_STRING(@"erj-mR-UyO.title", @"Cancel") target:self action:@selector(_submit:)];
  cancelButton.keyEquivalent = @"\033";

  NSTextField *keyFileWarningTextField = [NSTextField wrappingLabelWithString:INPUT_STRING(@"f6J-5f-ZvP.title", @"key_file_warnig")];
  keyFileWarningTextField.hidden = YES;
  keyFileWarningTextField.selectable = YES;
  keyFileWarningTextField.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  keyFileWarningTextField.textColor = NSColor.secondaryLabelColor;
  [keyFileWarningTextField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSProgressIndicator *spinner = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
  spinner.style = NSProgressIndicatorStyleSpinning;
  spinner.controlSize = NSControlSizeSmall;
  spinner.displayedWhenStopped = NO;

  NSArray<NSView *> *controls = @[unlockButton, keyFileLabel, keyPathControl, messageImageView, messageInfoTextField,
                                  passwordTextField, togglePasswordButton, resetKeyFileButton, enablePasswordCheckBox,
                                  cancelButton, keyFileWarningTextField, spinner];
  for(NSView *control in controls) {
    control.translatesAutoresizingMaskIntoConstraints = NO;
    if(control != messageImageView && control != enablePasswordCheckBox) {
      [control setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    }
    [view addSubview:control];
  }

  [NSLayoutConstraint activateConstraints:@[
    [passwordTextField.widthAnchor constraintEqualToConstant:191],
    [messageImageView.topAnchor constraintGreaterThanOrEqualToAnchor:view.topAnchor constant:20],
    [view.centerXAnchor constraintEqualToAnchor:messageImageView.centerXAnchor],
    [view.centerYAnchor constraintEqualToAnchor:passwordTextField.centerYAnchor],
    [passwordTextField.topAnchor constraintEqualToAnchor:messageInfoTextField.bottomAnchor constant:8],
    [messageInfoTextField.topAnchor constraintEqualToAnchor:messageImageView.bottomAnchor constant:8],
    [togglePasswordButton.topAnchor constraintEqualToAnchor:passwordTextField.topAnchor],
    [messageInfoTextField.centerXAnchor constraintEqualToAnchor:passwordTextField.centerXAnchor],
    [keyPathControl.leadingAnchor constraintEqualToAnchor:passwordTextField.leadingAnchor],
    [keyPathControl.leadingAnchor constraintEqualToAnchor:keyFileLabel.trailingAnchor constant:8],
    [togglePasswordButton.leadingAnchor constraintEqualToAnchor:passwordTextField.trailingAnchor constant:8],
    [keyPathControl.topAnchor constraintEqualToAnchor:passwordTextField.bottomAnchor constant:8],
    [keyFileLabel.bottomAnchor constraintEqualToAnchor:keyPathControl.bottomAnchor],
    [view.centerXAnchor constraintEqualToAnchor:passwordTextField.centerXAnchor],
    [resetKeyFileButton.lastBaselineAnchor constraintEqualToAnchor:keyFileLabel.lastBaselineAnchor],
    [resetKeyFileButton.leadingAnchor constraintEqualToAnchor:keyPathControl.trailingAnchor constant:8],
    [resetKeyFileButton.leadingAnchor constraintEqualToAnchor:togglePasswordButton.leadingAnchor],
    [togglePasswordButton.trailingAnchor constraintEqualToAnchor:resetKeyFileButton.trailingAnchor],
    [unlockButton.trailingAnchor constraintEqualToAnchor:resetKeyFileButton.trailingAnchor],
    [cancelButton.lastBaselineAnchor constraintEqualToAnchor:unlockButton.lastBaselineAnchor],
    [keyFileWarningTextField.trailingAnchor constraintEqualToAnchor:keyPathControl.trailingAnchor],
    [keyFileLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [passwordTextField.leadingAnchor constraintEqualToAnchor:enablePasswordCheckBox.trailingAnchor constant:8],
    [cancelButton.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [unlockButton.topAnchor constraintEqualToAnchor:keyFileWarningTextField.bottomAnchor constant:8],
    [enablePasswordCheckBox.centerYAnchor constraintEqualToAnchor:passwordTextField.centerYAnchor],
    [keyFileWarningTextField.topAnchor constraintEqualToAnchor:keyPathControl.bottomAnchor constant:8],
    [keyFileWarningTextField.leadingAnchor constraintEqualToAnchor:keyPathControl.leadingAnchor],
    [enablePasswordCheckBox.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [unlockButton.leadingAnchor constraintEqualToAnchor:cancelButton.trailingAnchor constant:12],
    [spinner.leadingAnchor constraintEqualToAnchor:unlockButton.trailingAnchor constant:8],
    [spinner.centerYAnchor constraintEqualToAnchor:unlockButton.centerYAnchor],
    [view.bottomAnchor constraintGreaterThanOrEqualToAnchor:unlockButton.bottomAnchor constant:20],
  ]];

  self.unlockButton = unlockButton;
  self.keyPathControl = keyPathControl;
  self.messageImageView = messageImageView;
  self.messageInfoTextField = messageInfoTextField;
  self.passwordTextField = passwordTextField;
  self.togglePasswordButton = togglePasswordButton;
  self.enablePasswordCheckBox = enablePasswordCheckBox;
  self.cancelButton = cancelButton;
  self.resetKeyFileButton = resetKeyFileButton;
  self.spinner = spinner;
  self.keyFileWarningTextField = keyFileWarningTextField;
  self.view = view;
}

- (id)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
  self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
  if(self) {
    _enablePassword = YES;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_selectKeyURL) name:MPDidChangeStoredKeyFilesSettings object:nil];
  }
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)viewDidLoad {
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didSetKeyURL:) name:MPPathControlDidSetURLNotification object:self.keyPathControl];
  self.messageImageView.image = [NSImage imageNamed:NSImageNameCaution];
  [self.passwordTextField bind:NSStringFromSelector(@selector(showPassword)) toObject:self withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];
  [self.togglePasswordButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];
  [self.enablePasswordCheckBox bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enablePassword)) options:nil];
  [self.togglePasswordButton bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enablePassword)) options:nil];
  [self.passwordTextField bind:NSEnabledBinding toObject:self withKeyPath:NSStringFromSelector(@selector(enablePassword)) options:nil];
  [self _reset];
}

- (NSResponder *)reconmendedFirstResponder {
  return self.passwordTextField;
}

- (void)requestPasswordWithMessage:(NSString *)message cancelLabel:(NSString *)cancelLabel completionHandler:(passwordInputCompletionBlock)completionHandler {
  self.completionHandler = completionHandler;
  self.message = message;
  self.cancelLabel = cancelLabel;
  [self _reset];
}

/* use_key_file: — see MPPasswordInputController.h. */
- (void)use_key_file:(NSURL *)key_url {
  self.keyPathControl.URL = key_url;
}

#pragma mark Properties
- (void)setEnablePassword:(BOOL)enablePassword {
  if(_enablePassword != enablePassword) {
    _enablePassword = enablePassword;
    if(!_enablePassword) {
      self.passwordTextField.stringValue = @"";
    }
  }
  if(_enablePassword) {
    self.passwordTextField.placeholderString = NSLocalizedString(@"PASSWORD_INPUT_ENTER_PASSWORD", "Placeholder in the unlock-password input field if password is enabled");
  }
  else {
    self.passwordTextField.placeholderString = NSLocalizedString(@"PASSWORD_INPUT_NO_PASSWORD", "Placeholder in the unlock-password input field if password is disabled");
  }
}

#pragma mark -
#pragma mark Private
- (IBAction)_submit:(id)sender {
  if(!self.completionHandler || self.waiting) {
    return;
  }
  
  /* No password is different than an empty password */
  NSError *error = nil;
  NSString *password = self.enablePassword ? self.passwordTextField.stringValue : nil;
  
  BOOL cancel = (sender == self.cancelButton);
  NSURL* keyURL = self.keyPathControl.URL;
  KPKCompositeKey *compositeKey = cancel ? nil : composite_key_create(password, keyURL, &error);
  /* an unreadable key file is shown like a wrong password; the handler is not asked */
  if(!compositeKey && !cancel) {
    [self refuse:error];
    return;
  }
  self.waiting = YES;
  self.completionHandler(compositeKey, keyURL, cancel, ^(BOOL accepted, NSError *reason) {
    self.waiting = NO;
    if(!accepted) {
      [self refuse:reason];
    }
  });
}

/*
 * setWaiting: — turn the controls off, with a spinner, while the handler tries the key; back on after.
 *
 * Inputs:
 *   waiting — whether an answer is awaited
 */
- (void)setWaiting:(BOOL)waiting {
  _waiting = waiting;
  for(NSControl *control in @[self.unlockButton, self.cancelButton, self.keyPathControl, self.resetKeyFileButton, self.enablePasswordCheckBox]) {
    control.enabled = !waiting;
  }
  self.passwordTextField.enabled = !waiting && self.enablePassword;
  self.togglePasswordButton.enabled = !waiting && self.enablePassword;
  if(waiting) {
    [self.spinner startAnimation:nil];
  }
  else {
    [self.spinner stopAnimation:nil];
  }
}

/*
 * refuse: — the key was not taken: say why, and let the password be typed again.
 *
 * Inputs:
 *   error — the reason
 */
- (void)refuse:(NSError *)error {
  [self _showError:error];
  [self.view.window makeFirstResponder:self.reconmendedFirstResponder];
  /* do not shake if we are a sheet */
  if(!self.view.window.isSheet) {
    [self.view.window shakeWindow:nil];
  }
}

- (IBAction)resetKeyFile:(id)sender {
  /* If the reset was triggered by ourselves we want to preselect the keyfile */
  if(sender == self) {
    [self _selectKeyURL];
  }
  else {
    self.keyPathControl.URL = nil;
  }
}

- (void)_reset {
  self.showPassword = NO;
  self.enablePassword = YES;
  self.passwordTextField.stringValue = @"";
  self.messageInfoTextField.hidden = (nil == self.message);

  if(self.message) {
    self.messageInfoTextField.stringValue = self.message;
    self.messageImageView.image = [NSImage imageNamed:NSImageNameInfo];
  }
  else {
    self.messageImageView.image = [NSImage imageNamed:NSImageNameCaution];
  }
  self.messageImageView.hidden = (nil == self.message);
  self.cancelButton.hidden = (nil == self.cancelLabel);
  if(self.cancelLabel) {
    self.cancelButton.stringValue = self.cancelLabel;
  }
  [self resetKeyFile:self];
}

- (void)_selectKeyURL {
  MPDocument *document = self.windowController.document;
  self.keyPathControl.URL = document.suggestedKeyURL;
}

- (void)_showError:(NSError *)error {
  if(error) {
    self.messageInfoTextField.stringValue = error.descriptionForErrorCode;
  }
  self.messageImageView.hidden = NO;
  self.messageImageView.image = [NSImage imageNamed:NSImageNameCaution];
  self.messageInfoTextField.hidden = NO;
}


- (NSTouchBar *)makeTouchBar {
  NSTouchBar *touchBar = [[NSTouchBar alloc] init];
  touchBar.delegate = self;
  touchBar.customizationIdentifier = MPTouchBarCustomizationIdentifierPasswordInput;
  NSArray<NSTouchBarItemIdentifier> *defaultItemIdentifiers = @[MPTouchBarItemIdentifierShowPassword, MPTouchBarItemIdentifierChooseKeyfile, NSTouchBarItemIdentifierFlexibleSpace,MPTouchBarItemIdentifierUnlock];
  touchBar.defaultItemIdentifiers = defaultItemIdentifiers;
  touchBar.customizationAllowedItemIdentifiers = defaultItemIdentifiers;
  return touchBar;
}

- (NSTouchBarItem *)touchBar:(NSTouchBar *)touchBar makeItemForIdentifier:(NSTouchBarItemIdentifier)identifier {
  if (identifier == MPTouchBarItemIdentifierChooseKeyfile) {
    return [MPTouchBarButtonCreator touchBarButtonWithTitleAndImage:NSLocalizedString(@"TOUCHBAR_CHOOSE_KEYFILE","Touchbar button label for choosing the keyfile") identifier:MPTouchBarItemIdentifierChooseKeyfile image:[NSImage imageNamed:NSImageNameTouchBarFolderTemplate] target:self.keyPathControl selector:@selector(showOpenPanel:) customizationLabel:NSLocalizedString(@"TOUCHBAR_CHOOSE_KEYFILE","Touchbar button label for choosing the keyfile")];
  } else if (identifier == MPTouchBarItemIdentifierShowPassword) {
    NSTouchBarItem *item = [MPTouchBarButtonCreator touchBarButtonWithTitleAndImage:NSLocalizedString(@"TOUCHBAR_SHOW_PASSWORD","Touchbar button label for showing the password") identifier:MPTouchBarItemIdentifierShowPassword image:[NSImage imageNamed:NSImageNameTouchBarQuickLookTemplate] target:self selector:@selector(toggleShowPassword) customizationLabel:NSLocalizedString(@"TOUCHBAR_SHOW_PASSWORD","Touchbar button label for showing the password")];
    _showPasswordButton = (NSButton *) item.view;
    return item;
  } else if (identifier == MPTouchBarItemIdentifierUnlock) {
    return [MPTouchBarButtonCreator touchBarButtonWithImage:[NSImage imageNamed:NSImageNameLockUnlockedTemplate] identifier:MPTouchBarItemIdentifierUnlock target:self selector:@selector(_submit:) customizationLabel:NSLocalizedString(@"TOUCHBAR_UNLOCK_DATABASE","Touchbar button label for unlocking the database")];
  } else {
    return nil;
  }
}

- (void)toggleShowPassword {
  self.showPassword = !self.showPassword;
  self.showPasswordButton.bezelColor = self.showPassword ? [NSColor selectedControlColor] : [NSColor controlColor];
}

- (void)_didSetKeyURL:(NSNotification *)notification {
  if(notification.object != self.keyPathControl) {
    return; // wrong sender
  }
  NSDocument *document = (NSDocument *)self.windowController.document;
  NSData *keyFileData = [NSData dataWithContentsOfURL:self.keyPathControl.URL];
  KPKFileVersion keyFileVersion = [KPKFormat.sharedFormat fileVersionForData:keyFileData];
  BOOL isKdbDatabaseFile = (keyFileVersion.format != KPKDatabaseFormatUnknown);
  if(isKdbDatabaseFile) {
    if([document.fileURL isEqual:self.keyPathControl.URL]) {
      self.keyFileWarningTextField.stringValue = NSLocalizedString(@"WARNING_CURRENT_DATABASE_FILE_SELECTED_AS_KEY_FILE", "Error message displayed when the current database file is also set as the key file");
      self.keyFileWarningTextField.hidden = NO;
    }
    else {
      self.keyFileWarningTextField.stringValue = NSLocalizedString(@"WARNING_DATABASE_FILE_SELECTED_AS_KEY_FILE", "Error message displayed when a keepass database file is set as the key file");
      self.keyFileWarningTextField.hidden = NO;
    }
  }
  else {
    self.keyFileWarningTextField.stringValue = @"";
    self.keyFileWarningTextField.hidden = YES;
  }
}

@end
