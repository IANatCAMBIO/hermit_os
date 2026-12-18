//
//  MPTOTPSetupViewController.m
//  MacPass
//
//  Created by Michael Starke on 10.12.20.
//  Copyright © 2020 HicknHack Software GmbH. All rights reserved.
//

#import "MPTOTPSetupViewController.h"
#import "NSImage+MPQRCode.h"
#import <KeePassKit/KeePassKit.h>
#import "vault_ui.h"

#define TOTP_SETUP_STRING(key, english) VAULT_UI_STRING(@"MPTOTPSetupViewController", key, english)

@interface MPTOTPSetupViewController ()
@property (strong) NSTextField *urlTextField;
@property (strong) NSTextField *secretTextField;
@property (strong) NSPopUpButton *algorithmPopUpButton;
@property (strong) NSTextField *timeStepTextField;
@property (strong) NSStepper *timeStepStepper;
@property (strong) NSPopUpButton *digitCountPopUpButton;
@property (strong) NSImageView *qrCodeImageView;
@property (strong) NSGridView *gridView;
@property (strong) NSPopUpButton *typePopUpButton;

@property (nonatomic, readonly) KPKEntry *representedEntry;
@property (copy) KPKTimeOTPGenerator *generator;

@end

typedef NS_ENUM(NSUInteger, MPOTPUpdateSource) {
  MPOTPUpdateSourceQRImage,
  MPOTPUpdateSourceURL,
  MPOTPUpdateSourceSecret,
  MPOTPUpdateSourceAlgorithm,
  MPOTPUpdateSourceTimeSlice,
  MPOTPUpdateSourceType,
  MPOTPUpdateSourceDigits,
  MPOTPUpdateSourceEntry
};

typedef NS_ENUM(NSUInteger, MPOTPType) {
  MPOTPTypeRFC,
  MPOTPTypeSteam,
  MPOTPTypeCustom
};

@implementation MPTOTPSetupViewController

- (KPKEntry *)representedEntry {
  if([self.representedObject isKindOfClass:KPKEntry.class]) {
    return (KPKEntry *)self.representedObject;
  }
  return nil;
}

/*
 * grid_label — a label for the TOTP setup grid's first column.
 *
 * Inputs:
 *   title   — the label's text
 *   hugging — its horizontal content hugging priority
 *
 * Output: the label.
 */
static NSTextField *
grid_label(NSString *title, NSLayoutPriority hugging)
{
  NSTextField *label = [NSTextField labelWithString:title];
  [label setContentHuggingPriority:hugging forOrientation:NSLayoutConstraintOrientationHorizontal];
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * grid_popup — an empty popup button for the TOTP setup grid;
 * -_setupView fills it.
 *
 * Inputs: none
 * Output: the popup button.
 */
static NSPopUpButton *
grid_popup(void)
{
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  [popup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return popup;
}

/*
 * grid_field — a bezeled text field for the TOTP setup grid.
 *
 * Inputs:
 *   editable — whether the user may type in it (it is selectable either way)
 *
 * Output: the text field.
 */
static NSTextField *
grid_field(BOOL editable)
{
  NSTextField *field = [NSTextField textFieldWithString:@""];
  field.editable = editable;
  field.selectable = YES;
  [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return field;
}

/*
 * loadView — builds the TOTP setup popover MacPass's
 * MPTOTPSetupViewController interface file held: a grid of QR code (a
 * well an image can be dropped on), secret, type (hidden), URL, hash
 * algorithm, time step with a stepper, and number of digits, above Cancel
 * and Save Settings in the lower right. -viewDidLoad fills the popups and
 * shows the entry's settings.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 324, 362)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  NSImageView *qr_code = [[NSImageView alloc] init];
  qr_code.editable = YES;
  qr_code.imageScaling = NSImageScaleProportionallyDown;
  qr_code.imageFrameStyle = NSImageFrameGrayBezel;
  qr_code.target = self;
  qr_code.action = @selector(parseQRCode:);
  [qr_code setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [qr_code setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *secret = grid_field(YES);
  [secret setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSTextField *type_label = grid_label(TOTP_SETUP_STRING(@"fNC-fH-sYi.title", @"Type"), 252);
  type_label.hidden = YES;
  NSPopUpButton *type = grid_popup();
  type.hidden = YES;
  NSTextField *url = grid_field(YES);
  [url setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
  NSPopUpButton *algorithm = grid_popup();
  NSTextField *time_step = grid_field(NO);
  NSStepper *stepper = [[NSStepper alloc] init];
  stepper.continuous = YES;
  stepper.maxValue = 100;
  [stepper setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
  [stepper setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSPopUpButton *digits = grid_popup();

  NSView *empty = NSGridCell.emptyContentView;
  NSGridView *grid = [NSGridView gridViewWithViews:@[
    @[grid_label(TOTP_SETUP_STRING(@"PuA-kW-t29.title", @"QR Code"), 252), qr_code, empty],
    @[grid_label(TOTP_SETUP_STRING(@"ufY-IN-5UY.title", @"Secret"), 252), secret, empty],
    @[type_label, type, empty],
    @[grid_label(TOTP_SETUP_STRING(@"Kci-xp-mLu.title", @"URL"), 252), url, empty],
    @[grid_label(TOTP_SETUP_STRING(@"g3s-fk-k9Q.title", @"Hash Algorithm"), NSLayoutPriorityDefaultHigh), algorithm, empty],
    @[grid_label(TOTP_SETUP_STRING(@"hbT-mm-dIn.title", @"Time step"), NSLayoutPriorityDefaultHigh), time_step, stepper],
    @[grid_label(TOTP_SETUP_STRING(@"iYF-F5-nMb.title", @"Number of Digits"), NSLayoutPriorityDefaultHigh), digits, empty],
  ]];
  grid.xPlacement = NSGridCellPlacementLeading;
  grid.yPlacement = NSGridCellPlacementCenter;
  grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
  grid.rowSpacing = 8;
  [grid setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
  [grid rowAtIndex:0].topPadding = 4;
  [grid rowAtIndex:0].bottomPadding = 4;
  [grid rowAtIndex:1].yPlacement = NSGridCellPlacementFill;
  [grid cellAtColumnIndex:0 rowIndex:0].rowAlignment = NSGridRowAlignmentLastBaseline;
  [grid cellAtColumnIndex:1 rowIndex:0].rowAlignment = NSGridRowAlignmentNone;
  [grid cellAtColumnIndex:0 rowIndex:1].rowAlignment = NSGridRowAlignmentNone;
  [grid cellAtColumnIndex:1 rowIndex:1].yPlacement = NSGridCellPlacementCenter;
  [grid cellAtColumnIndex:0 rowIndex:3].yPlacement = NSGridCellPlacementCenter;
  [grid cellAtColumnIndex:1 rowIndex:5].xPlacement = NSGridCellPlacementFill;
  [grid cellAtColumnIndex:2 rowIndex:5].rowAlignment = NSGridRowAlignmentNone;
  [grid mergeCellsInHorizontalRange:NSMakeRange(1, 2) verticalRange:NSMakeRange(3, 1)];
  grid.translatesAutoresizingMaskIntoConstraints = NO;

  NSButton *save = [NSButton buttonWithTitle:TOTP_SETUP_STRING(@"YGn-qt-RrI.title", @"Save Settings") target:self action:@selector(save:)];
  NSButton *cancel = [NSButton buttonWithTitle:TOTP_SETUP_STRING(@"Ynh-bE-30s.title", @"Cancel") target:self action:@selector(cancel:)];
  cancel.keyEquivalent = @"\033";
  for(NSButton *button in @[save, cancel]) {
    [button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    button.translatesAutoresizingMaskIntoConstraints = NO;
  }
  [view addSubview:grid];
  [view addSubview:save];
  [view addSubview:cancel];

  [NSLayoutConstraint activateConstraints:@[
    [qr_code.widthAnchor constraintEqualToConstant:64],
    [qr_code.heightAnchor constraintEqualToConstant:64],
    [secret.widthAnchor constraintEqualToConstant:150],
    [url.trailingAnchor constraintEqualToAnchor:secret.trailingAnchor],
    [time_step.topAnchor constraintEqualToAnchor:algorithm.bottomAnchor constant:8],
    [url.topAnchor constraintEqualToAnchor:type.bottomAnchor constant:8],
    [digits.topAnchor constraintEqualToAnchor:time_step.bottomAnchor constant:8],
    [time_step.trailingAnchor constraintEqualToAnchor:secret.trailingAnchor],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:grid.trailingAnchor constant:20],
    [cancel.bottomAnchor constraintEqualToAnchor:save.bottomAnchor],
    [save.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [grid.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [save.topAnchor constraintEqualToAnchor:grid.bottomAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:save.bottomAnchor constant:20],
    [grid.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:save.trailingAnchor constant:20],
  ]];

  self.view = view;
  self.qrCodeImageView = qr_code;
  self.secretTextField = secret;
  self.typePopUpButton = type;
  self.urlTextField = url;
  self.algorithmPopUpButton = algorithm;
  self.timeStepTextField = time_step;
  self.timeStepStepper = stepper;
  self.digitCountPopUpButton = digits;
  self.gridView = grid;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [self _setupView];
  [self _updateView:MPOTPUpdateSourceEntry];
}

- (IBAction)changeType:(id)sender {
  if(sender != self.typePopUpButton) {
    return; // wrong sender
  }
  [self _updateView:MPOTPUpdateSourceType];
}

- (IBAction)changeHashAlgorithm:(id)sender {
  [self _updateView:MPOTPUpdateSourceAlgorithm];
}

- (IBAction)changeDigits:(id)sender {
  [self _updateView:MPOTPUpdateSourceDigits];
}

- (IBAction)changeTimeSlice:(id)sender {
  [self _updateView:MPOTPUpdateSourceTimeSlice];
}

- (IBAction)parseQRCode:(id)sender {
  if(sender != self.qrCodeImageView) {
    return; // wrong sender
  }
  [self _updateView:MPOTPUpdateSourceQRImage];
}

- (IBAction)cancel:(id)sender {
  [self.presentingViewController dismissViewController:self];
}

- (IBAction)save:(id)sender {
  // Update entry settings!
  // FIXME: add model observing to ensure correct history recording
  [self.view.window makeFirstResponder:nil];
  [self.generator saveToEntry:self.representedEntry];
  [self.presentingViewController dismissViewController:self];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
  NSControl *control = notification.object;
  if(control == self.secretTextField) {
    [self _updateView:MPOTPUpdateSourceSecret];
  }
  else if(control == self.urlTextField) {
    [self _updateView:MPOTPUpdateSourceURL];
  }
  else if(control == self.timeStepTextField) {
    [self _updateView:MPOTPUpdateSourceTimeSlice];
  }
}

- (void)_setupView {
  /* algorithm */
  NSMenuItem *sha1Item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"HASH_SHA1", "SHA 1 hash algoritm menu item") action:NULL keyEquivalent:@""];
  sha1Item.tag = KPKOTPHashAlgorithmSha1;
  NSMenuItem *sha256Item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"HASH_SHA256", "SHA 256 hash algoritm menu item") action:NULL keyEquivalent:@""];
  sha256Item.tag = KPKOTPHashAlgorithmSha256;
  NSMenuItem *sha512Item = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"HASH_SHA512", "SHA 512 hash algoritm menu item") action:NULL keyEquivalent:@""];
  sha512Item.tag = KPKOTPHashAlgorithmSha512;
  
  NSAssert(self.algorithmPopUpButton.menu.numberOfItems == 0, @"Hash algorithm menu needs to be empty");
  [self.algorithmPopUpButton.menu addItem:sha1Item];
  [self.algorithmPopUpButton.menu addItem:sha256Item];
  [self.algorithmPopUpButton.menu addItem:sha512Item];
  
  self.algorithmPopUpButton.action = @selector(changeHashAlgorithm:);
  self.algorithmPopUpButton.target = self;
  
  /* digits */
  NSAssert(self.digitCountPopUpButton.menu.numberOfItems == 0, @"Digit menu needs to be empty");
  for(NSUInteger digit = 6; digit <= 8; digit++) {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"%ld", digit] action:NULL keyEquivalent:@""];
    item.tag = digit;
    [self.digitCountPopUpButton.menu addItem:item];
  }
  
  self.digitCountPopUpButton.action = @selector(changeDigits:);
  self.digitCountPopUpButton.target = self;
  
  
  NSAssert(self.typePopUpButton.menu.numberOfItems == 0, @"Type menu needs to be empty!");
  NSMenuItem *rfcItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"OTP_RFC", @"OTP type RFC ") action:NULL keyEquivalent:@""];
  rfcItem.tag = MPOTPTypeRFC;
  NSMenuItem *steamItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"OTP_STEAM", @"OTP type Steam ") action:NULL keyEquivalent:@""];
  steamItem.tag = MPOTPTypeSteam;
  NSMenuItem *customItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"OTP_CUSTOM", @"OTP custom type ") action:NULL keyEquivalent:@""];
  customItem.tag = MPOTPTypeCustom;
  
  [self.typePopUpButton.menu addItem:rfcItem];
  [self.typePopUpButton.menu addItem:steamItem];
  [self.typePopUpButton.menu addItem:customItem];
  
  self.typePopUpButton.action = @selector(changeType:);
  self.typePopUpButton.target = self;
  
  self.timeStepTextField.stringValue = @"";
  self.timeStepStepper.integerValue = 0;
  
  self.timeStepStepper.action = @selector(changeTimeSlice:);
  /*[self.timeStepTextField bind:NSValueBinding
                      toObject:self
                   withKeyPath:NSStringFromSelector(@selector(timeSlice))
                       options:nil];
  [self.timeStepStepper bind:NSValueBinding
                    toObject:self
                 withKeyPath:NSStringFromSelector(@selector(timeSlice))
                     options:@{ NSConditionallySetsEnabledBindingOption:@(NO), NSConditionallySetsEditableBindingOption:@(NO)}];*/
  
  self.secretTextField.delegate = self;
  self.urlTextField.delegate = self;
  
}

- (void)_updateView:(MPOTPUpdateSource)source {
  /*
   MPOTPUpdateSourceQRImage,
   MPOTPUpdateSourceURL,
   MPOTPUpdateSourceSecret,
   MPOTPUpdateSourceAlgorithm,
   MPOTPUpdateSourceTimeSlice,
   MPOTPUpdateSourceType,
   MPOTPUpdateSourceEntry
   */
  if(source != MPOTPUpdateSourceEntry) {
    NSAssert(self.generator, @"OTP Generator needs to be set when change source is not entry");
  }
  
  BOOL enableCustomSettings = NO;
  switch(source) {
    case MPOTPUpdateSourceType: {
      MPOTPType otpType = self.typePopUpButton.selectedTag;
      NSData *oldKey = self.generator.key;
      switch(otpType) {
        case MPOTPTypeCustom:
          enableCustomSettings = YES;
        case MPOTPTypeRFC:
          self.generator = [[KPKTimeOTPGenerator alloc] init]; // initialize a RFC otp generator for custom and rfc types
          self.generator.key = oldKey;
          break;
        case MPOTPTypeSteam:
          self.generator = [[KPKSteamOTPGenerator alloc] init]; // initialize a default Steam OTP generator
          self.generator.key = oldKey;
      }
    }
      break;
    case MPOTPUpdateSourceQRImage: {
      NSString *qrCodeString = self.qrCodeImageView.image.QRCodeString;
      NSURL *otpURL = [NSURL URLWithString:qrCodeString];
      self.generator = otpURL.isSteamOTPURL ? [[KPKSteamOTPGenerator alloc] initWithURL:qrCodeString] : [[KPKTimeOTPGenerator alloc] initWithURL:qrCodeString];
      break;
    }
    case MPOTPUpdateSourceURL:{
      NSURL *otpURL = [NSURL URLWithString:self.urlTextField.stringValue];
      if(otpURL.isSteamOTPURL) {
        self.generator = [[KPKSteamOTPGenerator alloc] initWithURL:self.urlTextField.stringValue];
      }
      else if(otpURL.isTimeOTPURL) {
        self.generator = [[KPKTimeOTPGenerator alloc] initWithURL:self.urlTextField.stringValue];
      }
      else {
        // invalid URL
      }
      break;
    }
      
    case MPOTPUpdateSourceEntry:
      if(self.representedEntry.hasTimeOTP) {
        if(self.representedEntry.hasSteamOTP) {
          self.generator = [[KPKSteamOTPGenerator alloc] initWithAttributes:self.representedEntry.attributes];
        }
        else {
          self.generator = [[KPKTimeOTPGenerator alloc] initWithAttributes:self.representedEntry.attributes];
        }
      }
      else {
        self.generator = [[KPKTimeOTPGenerator alloc] init];
      }
      break;
    case MPOTPUpdateSourceSecret:
      self.generator.key = [NSData dataWithBase32EncodedString:self.secretTextField.stringValue];
      break;
    case MPOTPUpdateSourceAlgorithm:
      self.generator.hashAlgorithm = (KPKOTPHashAlgorithm)self.algorithmPopUpButton.selectedTag;
      break;
    case MPOTPUpdateSourceTimeSlice:
      self.generator.timeSlice = self.timeStepStepper.integerValue;
      break;
    case MPOTPUpdateSourceDigits:
      self.generator.numberOfDigits = self.digitCountPopUpButton.selectedTag;
      break;
    default:
      break;
  }
  
  /*
   The KPKOTPGenerator is the sole data source. We do not need to query anything else
   */
  
  if(!self.generator) {
    // display issues!
    return;
  }
  
  /* update display data with current generator */
  BOOL isSteam = [self.generator isKindOfClass:KPKSteamOTPGenerator.class];
  
  if((self.generator.isRFC6238 && !enableCustomSettings) || isSteam) {
    if(isSteam) {
      [self.typePopUpButton selectItemWithTag:MPOTPTypeSteam];
    }
    else {
      [self.typePopUpButton selectItemWithTag:MPOTPTypeRFC];
    }
    self.digitCountPopUpButton.enabled = NO;
    self.algorithmPopUpButton.enabled = NO;
    self.timeStepStepper.enabled = NO;
    self.timeStepTextField.enabled = NO;
  }
  else {
    [self.typePopUpButton selectItemWithTag:MPOTPTypeCustom];
    self.digitCountPopUpButton.enabled = YES;
    self.algorithmPopUpButton.enabled = YES;
    self.timeStepStepper.enabled = YES;
    self.timeStepTextField.enabled = YES;
  }
  
  NSURL *authURL;
  if(isSteam) {
    authURL = [NSURL URLWIthSteamOTPKey:self.generator.key issuer:self.representedEntry.title];
  }
  else {
    authURL = [NSURL URLWithTimeOTPKey:self.generator.key
                             algorithm:self.generator.hashAlgorithm
                                issuer:self.representedEntry.title
                                period:self.generator.timeSlice
                                digits:self.generator.numberOfDigits];
  }
   
  if(!(authURL && authURL.isTimeOTPURL)) {
    // display issue!
    return;
  }
  
  self.urlTextField.stringValue = authURL.absoluteString;
  self.qrCodeImageView.image = [NSImage QRCodeImageWithString:authURL.absoluteString];
  
  NSString *secret = [self.generator.key base32EncodedStringWithOptions:0];
  self.secretTextField.stringValue = secret ? secret : @"";
  [self.algorithmPopUpButton selectItemWithTag:self.generator.hashAlgorithm];
  [self.digitCountPopUpButton selectItemWithTag:self.generator.numberOfDigits];
  self.timeStepStepper.integerValue = self.generator.timeSlice;
  self.timeStepTextField.stringValue = self.timeStepStepper.stringValue;
}

@end
