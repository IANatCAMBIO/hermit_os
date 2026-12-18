//
//  MPPasswordEditWindowController.m
//  MacPass
//
//  Created by Michael Starke on 10.08.13.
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

#import "MPPasswordEditWindowController.h"
#import "MPDocument.h"
#import "MPPathControl.h"
#import "vault_ui.h"

#import "HNHUi/HNHUi.h"

#import "KeePassKit/KeePassKit.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#define PASSWORD_EDIT_STRING(key, english) VAULT_UI_STRING(@"PasswordEditWindow", key, english)

typedef NS_ENUM(NSUInteger, MPPasswordEditPasswordError) {
  MPPasswordEditPasswordErrorNone,
  MPPasswordEditPasswordErrorNoPassword,
  MPPasswordEditPasswordErrorRepeatMissmatch
};

typedef NS_ENUM(NSUInteger, MPPasswordEditKeyError) {
  MPPasswordEditKeyErrorNone,
  MPPasswordEditKeyErrorNoKey,
  MPPasswordEditKeyErrorNotReachable,
  MPPasswordEditKeyErrorIsCurrentDatabase,
  MPPasswordEditKeyErrorIsKeePassDatabase,
};


@interface MPPasswordEditWindowController () {
  BOOL _window_loaded;
}

@property (nonatomic, assign) BOOL showPassword;
@property (nonatomic, assign) BOOL enablePassword;
@property (nonatomic, assign) BOOL hasValidPasswordOrKey;
@property (weak) NSGridRow *passwordErrorGridRow;
@property (weak) NSGridRow *keyErrorGridRow;

@end

@implementation MPPasswordEditWindowController

/*
 * password_field — a password field for the Change Password sheet: a
 * bezeled, single-line HNHUISecureTextField in 13 point Menlo that takes
 * Roman input only.
 *
 * Inputs:
 *   placeholder — the text shown while the field is empty
 *
 * Output: the field.
 */
static HNHUISecureTextField *
password_field(NSString *placeholder)
{
  HNHUISecureTextField *field = [[HNHUISecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
  field.editable = YES;
  field.selectable = YES;
  field.bezeled = YES;
  field.drawsBackground = YES;
  field.usesSingleLineMode = YES;
  field.lineBreakMode = NSLineBreakByClipping;
  field.cell.scrollable = YES;
  field.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  field.placeholderString = placeholder;
  ((NSTextFieldCell *)field.cell).allowedInputSourceLocales = @[NSAllRomanInputSourcesLocaleIdentifier];
  [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return field;
}

/*
 * error_label — a small, wrapping, read-only label for a password or key
 * file problem; -_verifyPasswordAndKey sets its text and colour.
 *
 * Inputs:
 *   text — the initial text
 *
 * Output: the label.
 */
static NSTextField *
error_label(NSString *text)
{
  NSTextField *label = [NSTextField wrappingLabelWithString:text];
  label.selectable = NO;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * window — the Change Password sheet, built the first time it is asked for.
 * NSWindowController loads a window lazily only from an interface file, so
 * without one this does what it did: -loadWindow, then -windowDidLoad.
 * The superclass then refreshes the controls (-updateView).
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
 * loadWindow — builds the Change Password sheet MacPass's
 * PasswordEditWindow interface file held: a grid with the password (a
 * checkbox to use one, the field, a button to show it), its repetition,
 * the key file (path control, clear button, Generate Keyfile) and a row
 * for an error under each, above Cancel and Change Password in the lower
 * right. -window calls -windowDidLoad after this.
 *
 * Inputs: none
 * Output: none; sets self.window and the outlets.
 */
- (void)loadWindow {
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(1090, 652, 369, 217)
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
  window.title = PASSWORD_EDIT_STRING(@"1.title", @"Change Password");
  window.releasedWhenClosed = NO;
  window.allowsToolTipsWhenApplicationIsInactive = NO;
  window.autorecalculatesKeyViewLoop = NO;

  NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 369, 217)];
  content.translatesAutoresizingMaskIntoConstraints = NO;
  [content setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];
  window.contentView = content;

  NSTextField *password_error = error_label(PASSWORD_EDIT_STRING(@"14.title", @"PASSWORD_ERROR"));
  NSButton *has_password = [NSButton checkboxWithTitle:PASSWORD_EDIT_STRING(@"OQz-DA-SoY.title", @"Password:") target:nil action:nil];
  [has_password setContentHuggingPriority:252 forOrientation:NSLayoutConstraintOrientationHorizontal];
  HNHUISecureTextField *password = password_field(PASSWORD_EDIT_STRING(@"18.placeholderString", @"Enter Password"));
  [password setContentHuggingPriority:253 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSButton *toggle_password = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameQuickLookTemplate] target:nil action:nil];
  [toggle_password setButtonType:NSButtonTypePushOnPushOff];
  toggle_password.imageScaling = NSImageScaleProportionallyDown;

  NSTextField *repeat_label = [NSTextField labelWithString:PASSWORD_EDIT_STRING(@"16.title", @"Repeat:")];
  [repeat_label setContentHuggingPriority:252 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [repeat_label setContentHuggingPriority:751 forOrientation:NSLayoutConstraintOrientationVertical];
  HNHUISecureTextField *repeat = password_field(PASSWORD_EDIT_STRING(@"15.placeholderString", @"Repeat Password"));
  [repeat setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *key_error = error_label(PASSWORD_EDIT_STRING(@"EOD-dE-TFa.title", @"KEY_ERROR"));
  NSTextField *keyfile_label = [NSTextField labelWithString:PASSWORD_EDIT_STRING(@"22.title", @"Keyfile:")];
  [keyfile_label setContentHuggingPriority:252 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [keyfile_label setContentHuggingPriority:749 forOrientation:NSLayoutConstraintOrientationVertical];
  MPPathControl *keyfile = [[MPPathControl alloc] initWithFrame:NSMakeRect(0, 0, 206, 25)];
  keyfile.pathStyle = NSPathStylePopUp;
  keyfile.editable = YES;
  keyfile.alignment = NSTextAlignmentLeft;
  keyfile.allowsExpansionToolTips = YES;
  [keyfile setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSButton *clear_key = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameStopProgressTemplate] target:self action:@selector(clearKey:)];
  clear_key.imageScaling = NSImageScaleProportionallyDown;
  NSButton *generate_key = [NSButton buttonWithTitle:PASSWORD_EDIT_STRING(@"21.title", @"Generate Keyfile") target:self action:@selector(generateKey:)];

  NSView *empty = NSGridCell.emptyContentView;
  NSGridView *grid = [NSGridView gridViewWithViews:@[
    @[empty, password_error, empty],
    @[has_password, password, toggle_password],
    @[repeat_label, repeat, empty],
    @[empty, key_error, empty],
    @[keyfile_label, keyfile, clear_key],
    @[empty, generate_key, empty],
  ]];
  grid.xPlacement = NSGridCellPlacementLeading;
  grid.yPlacement = NSGridCellPlacementBottom;
  grid.rowAlignment = NSGridRowAlignmentNone;
  [grid setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [grid setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
  [grid columnAtIndex:1].xPlacement = NSGridCellPlacementFill;
  [grid columnAtIndex:2].xPlacement = NSGridCellPlacementFill;

  NSButton *change = [NSButton buttonWithTitle:PASSWORD_EDIT_STRING(@"69.title", @"Change Password") target:self action:@selector(save:)];
  NSButton *cancel = [NSButton buttonWithTitle:PASSWORD_EDIT_STRING(@"73.title", @"Cancel") target:self action:@selector(cancel:)];
  cancel.keyEquivalent = @"\033";

  for(NSView *view in @[change, cancel, grid]) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:view];
  }
  [NSLayoutConstraint activateConstraints:@[
    [password.widthAnchor constraintGreaterThanOrEqualToConstant:200],
    [toggle_password.widthAnchor constraintEqualToConstant:31],
    [content.trailingAnchor constraintEqualToAnchor:change.trailingAnchor constant:20],
    [change.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [content.bottomAnchor constraintEqualToAnchor:cancel.bottomAnchor constant:20],
    [content.bottomAnchor constraintEqualToAnchor:change.bottomAnchor constant:20],
    [grid.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
    [grid.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
    [content.widthAnchor constraintLessThanOrEqualToConstant:400],
    [content.trailingAnchor constraintEqualToAnchor:grid.trailingAnchor constant:20],
    [change.topAnchor constraintEqualToAnchor:grid.bottomAnchor constant:20],
  ]];

  self.window = window;
  self.passwordErrorTextField = password_error;
  self.hasPasswordSwitchButton = has_password;
  self.passwordTextField = password;
  self.togglePasswordButton = toggle_password;
  self.passwordRepeatTextField = repeat;
  self.keyErrorTextField = key_error;
  self.keyfilePathControl = keyfile;
  self.changePasswordButton = change;
  self.gridView = grid;
}

- (id)initWithWindow:(NSWindow *)window {
  self = [super initWithWindow:window];
  if(self){
    _showPassword = NO;
    _hasValidPasswordOrKey = NO;
  }
  return self;
}

- (void)windowDidLoad {
  [super windowDidLoad];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didChangeKeyURL:) name:MPPathControlDidSetURLNotification object:self.keyfilePathControl];
  [self.togglePasswordButton bind:NSValueBinding toObject:self withKeyPath:NSStringFromSelector(@selector(showPassword)) options:nil];
  self.window.defaultButtonCell = self.changePasswordButton.cell;
  MPDocument *document = self.document;
  self.enablePassword = [document.compositeKey hasKeyOfClass:KPKPasswordKey.class];
  
  self.passwordErrorGridRow = [self.gridView cellForView:self.passwordErrorTextField].row;
  self.keyErrorGridRow = [self.gridView cellForView:self.keyErrorTextField].row;
}

- (void)updateView {
  if(!self.isDirty) {
    return;
  }
  self.showPassword = NO;
  
  NSDictionary *negateOption = @{ NSValueTransformerNameBindingOption : NSNegateBooleanTransformerName };
  NSString *enablePasswordKeyPath = NSStringFromSelector(@selector(enablePassword));
  NSString *showPasswordKeyPath = NSStringFromSelector(@selector(showPassword));
  NSString *hasValidPasswordOrKeyKeyPath = NSStringFromSelector(@selector(hasValidPasswordOrKey));
  
  [self.hasPasswordSwitchButton bind:NSValueBinding toObject:self withKeyPath:enablePasswordKeyPath options:nil];
  [self.passwordTextField bind:showPasswordKeyPath toObject:self withKeyPath:showPasswordKeyPath options:nil];
  [self.passwordTextField bind:NSEnabledBinding toObject:self withKeyPath:enablePasswordKeyPath options:nil];
  [self.togglePasswordButton bind:NSValueBinding toObject:self withKeyPath:showPasswordKeyPath options:nil];
  [self.togglePasswordButton bind:NSEnabledBinding toObject:self withKeyPath:enablePasswordKeyPath options:nil];
  [self.passwordRepeatTextField bind:NSEnabledBinding toObject:self withKeyPath:showPasswordKeyPath options:negateOption];
  [self.passwordRepeatTextField bind:NSEnabledBinding toObject:self withKeyPath:enablePasswordKeyPath options:nil];

  [self.changePasswordButton bind:NSEnabledBinding toObject:self withKeyPath:hasValidPasswordOrKeyKeyPath options:nil];
  
  self.passwordRepeatTextField.delegate = self;
  self.passwordTextField.delegate = self;
  
  /* Manually initate the first check */
  [self _verifyPasswordAndKey];
  self.isDirty = NO;
}

#pragma mark Properties
- (void)setShowPassword:(BOOL)showPassword {
  if(_showPassword != showPassword) {
    _showPassword = showPassword;
    
    self.passwordRepeatTextField.stringValue = @"";
    [self _verifyPasswordAndKey];
  }
}

- (void)setEnablePassword:(BOOL)enablePassword {
  if(_enablePassword != enablePassword) {
    _enablePassword = enablePassword;
  }
  NSString *passwordPlaceHolder = _enablePassword ? NSLocalizedString(@"PASSWORD_INPUT_ENTER_PASSWORD", "Placeholder for the password field to aks for password") : NSLocalizedString(@"PASSWORD_INPUT_NO_PASSWORD", "Placeholder for the password input field if passwords are disabled");
  NSString *repeatPlaceHolder = _enablePassword ? NSLocalizedString(@"PASSWORD_INPUT_REPEAT_PASSWORD", "Placeholder for the repeat password field to aks for the repeated password") : NSLocalizedString(@"PASSWORD_INPUT_NO_PASSWORD", "Placeholder for the repeat password input if passwords are disabled");
  self.passwordTextField.placeholderString = passwordPlaceHolder;
  self.passwordRepeatTextField.placeholderString = repeatPlaceHolder;
  [self _verifyPasswordAndKey];
}

#pragma mark Actions
- (IBAction)save:(id)sender {
  /* TODO: Move to a more generalized aproach to initalize the composite key and set it via a MPDocument API */
  const BOOL hasPassword = HNHUIBoolForState(self.hasPasswordSwitchButton.state);
  NSString *password = hasPassword ? self.passwordTextField.stringValue : nil;
  MPDocument *document = self.document;
  [document changePassword:password keyFileURL:self.keyfilePathControl.URL];
  [self dismissSheet:NSModalResponseOK];
}

- (IBAction)cancel:(id)sender {
  [self dismissSheet:NSModalResponseCancel];
}

- (IBAction)clearKey:(id)sender {
  self.keyfilePathControl.URL = nil;
}

- (IBAction)generateKey:(id)sender {
  MPDocument *document = self.document;
  KPKFileVersion fileVersion = document.tree.minimumVersion;
  NSArray *fileTypes;
  KPKKeyFileType keyFileType;
  
  if(fileVersion.format == KPKDatabaseFormatUnknown) {
    return;
  }
  else if(fileVersion.format == KPKDatabaseFormatKdb) {
    fileTypes = @[@"key"];
    keyFileType = KPKKeyFileTypeBinary;
  }
  else {
    if(fileVersion.version <= kKPKKdbxFileVersion3) {
      keyFileType = KPKKeyFileTypeXMLVersion1;
      fileTypes = @[@"key"];
    }
//    else if(fileVersion.version <=kKPKKdbxFileVersion4) {
//        keyFileType = KPKKeyFileTypeXMLVersion1;
//        fileTypes = @[@"key"];
//    }
    else if(fileVersion.version <= kKPKKdbxFileVersion4_1) {
        keyFileType = KPKKeyFileTypeXMLVersion2;
        fileTypes = @[@"keyx"];
    }
    else {
      return;
    }
  }
  
  NSData *data = [NSData kpk_generateKeyfileDataOfType:keyFileType];
  if(data) {
    NSSavePanel *savePanel = [NSSavePanel savePanel];
    NSMutableArray<UTType *> *contentTypes = [NSMutableArray array];
    for(NSString *extension in fileTypes) {
      UTType *type = [UTType typeWithFilenameExtension:extension];
      if(type != nil) {
        [contentTypes addObject:type];
      }
    }
    savePanel.allowedContentTypes = contentTypes;
    savePanel.canCreateDirectories = YES;
    savePanel.title = NSLocalizedString(@"SAVE_KEYFILE", "Button title to save the generated key file");
    [savePanel beginWithCompletionHandler:^(NSInteger result) {
      if(result == NSModalResponseOK) {
        NSURL *keyURL = [savePanel URL];
        NSError *error;
        BOOL saveOk = [data writeToURL:keyURL options:NSDataWritingAtomic error:&error];
        if(saveOk) {
          self.keyfilePathControl.URL = keyURL;
        }
      }
    }];
  }
}

#pragma mark NSTextFieldDelegate
- (void)controlTextDidChange:(NSNotification *)obj {
  [self _verifyPasswordAndKey];
}

#pragma mark Notifications
- (void)_didChangeKeyURL:(NSNotification *)notification {
  if(notification.object != self.keyfilePathControl) {
    return;
  }
  [self _verifyPasswordAndKey];
}


#pragma mark UI update
- (void)_verifyPasswordAndKey {
  self.passwordErrorGridRow.hidden = YES;
  self.keyErrorGridRow.hidden = YES;

  self.keyErrorTextField.stringValue = @"";
  self.passwordErrorTextField.stringValue = @"";
  
  MPPasswordEditKeyError keyError = [self _verifyKey];
  MPPasswordEditPasswordError passwordError = [self _verifyPassword];
  
  self.keyErrorTextField.textColor = NSColor.controlTextColor;
  self.passwordErrorTextField.textColor = NSColor.controlTextColor;
  
  if(keyError == MPPasswordEditKeyErrorNoKey && passwordError == MPPasswordEditPasswordErrorNoPassword) {

    self.passwordErrorTextField.stringValue = NSLocalizedString(@"WARNING_NO_PASSWORD", "Warning if no password is set when chaning the password");
    self.passwordErrorGridRow.hidden = NO;
    
    self.keyErrorTextField.stringValue = NSLocalizedString(@"WARNING_NO_KEYFILE", "Warning tha no key file is set when chaning the password");
    self.keyErrorGridRow.hidden = NO;
    
    return;
  }
    
  switch(keyError) {
    case MPPasswordEditKeyErrorNotReachable:
      self.keyErrorTextField.stringValue = NSLocalizedString(@"ERROR_KEYFILE_NOT_FOUND", "Keyfile was not found");
      self.keyErrorTextField.textColor = NSColor.redColor;
      self.keyErrorGridRow.hidden = NO;
      break;
    case MPPasswordEditKeyErrorIsCurrentDatabase:
      self.keyErrorTextField.stringValue = NSLocalizedString(@"WARNING_CURRENT_DATABASE_FILE_SELECTED_AS_KEY_FILE", "Error message displayed when the current database file is also set as the key file");
      self.keyErrorTextField.textColor = NSColor.redColor;
      self.keyErrorGridRow.hidden = NO;
      break;
    case MPPasswordEditKeyErrorIsKeePassDatabase:
      self.keyErrorTextField.stringValue = NSLocalizedString(@"WARNING_DATABASE_FILE_SELECTED_AS_KEY_FILE", "Error message displayed when a keepass database file is set as the key file");
      self.keyErrorTextField.textColor = NSColor.redColor;
      self.keyErrorGridRow.hidden = NO;
      break;
    case MPPasswordEditKeyErrorNoKey:
      if(!self.enablePassword) {
        self.keyErrorTextField.stringValue = NSLocalizedString(@"WARNING_NO_KEYFILE", "No key file is set");
        self.keyErrorGridRow.hidden = NO;
      }
      keyError = MPPasswordEditKeyErrorNone; // remove the error
      break;
    case MPPasswordEditKeyErrorNone:
      break;
  }
  
  switch(passwordError) {
    case MPPasswordEditPasswordErrorRepeatMissmatch:
      self.passwordErrorTextField.stringValue = NSLocalizedString(@"ERROR_PASSWORD_MISSMATCH", "Passwords do not match");
      self.passwordErrorTextField.textColor = NSColor.redColor;
      self.passwordErrorGridRow.hidden = NO;
      break;
    case MPPasswordEditPasswordErrorNone:
    case MPPasswordEditPasswordErrorNoPassword:
      break;
  }
  
  self.hasValidPasswordOrKey = (passwordError == MPPasswordEditPasswordErrorNone && keyError == MPPasswordEditKeyErrorNone);
}

- (MPPasswordEditKeyError)_verifyKey {
  NSURL *keyURL = self.keyfilePathControl.URL;
  if(!keyURL) {
    return MPPasswordEditKeyErrorNoKey;
  }
  
  if(![keyURL checkResourceIsReachableAndReturnError:nil]) {
    return MPPasswordEditKeyErrorNotReachable;
  }
  /* TODO: exten KPKFileKey to do database checks internally */
  NSDocument *document = (NSDocument *)self.document;
  NSData *keyFileData = [NSData dataWithContentsOfURL:keyURL];
  KPKFileVersion keyFileVersion = [KPKFormat.sharedFormat fileVersionForData:keyFileData];
  if(keyFileVersion.format != KPKDatabaseFormatUnknown) {
    if([document.fileURL isEqual:keyURL]) {
      return MPPasswordEditKeyErrorIsCurrentDatabase;
    }
    return MPPasswordEditKeyErrorIsKeePassDatabase;
  }
  /* FIXME: check xml key */
  return MPPasswordEditKeyErrorNone;
}

- (MPPasswordEditPasswordError)_verifyPassword {

  if(!self.enablePassword) {
    return MPPasswordEditPasswordErrorNone;
  }
  
  NSString *password = self.passwordTextField.stringValue;
  NSString *repeat = self.passwordRepeatTextField.stringValue;

  if(self.showPassword) {
    if(password.kpk_isNotEmpty) {
      return MPPasswordEditPasswordErrorNone;
    }
    return MPPasswordEditPasswordErrorNoPassword;
  }

  if(!password.kpk_isNotEmpty && !repeat.kpk_isNotEmpty) {
    return MPPasswordEditPasswordErrorNoPassword;
  }
  
  if(![password isEqualToString:repeat]) {
    return MPPasswordEditPasswordErrorRepeatMissmatch;
  }
  return MPPasswordEditPasswordErrorNone;
}

@end
