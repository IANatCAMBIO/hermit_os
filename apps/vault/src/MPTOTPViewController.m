//
//  MPOTPViewController.m
//  MacPass
//
//  Created by Michael Starke on 27.11.20.
//  Copyright © 2020 HicknHack Software GmbH. All rights reserved.
//

#import "MPTOTPViewController.h"

#import <KeePassKit/KeePassKit.h>
#import "MPEntryInspectorViewController.h"
#import "MPPasteBoardController.h"
#import "vault_ui.h"

@interface MPTOTPViewController ()

@property (strong) KPKTimeOTPGenerator *generator; // of the code shown
@property (strong) NSDate *generatorDate; // the entry's modification date when it was made
@property (assign) NSTimeInterval codeExpires; // when the code shown stops being valid, since 1970
@property (strong) NSTimer *timer; // counts down while the code is on screen

@end

@implementation MPTOTPViewController

/*
 * loadView — builds the TOTP row MacPass's MPTOTPViewController interface
 * file held: a small dimmed "TOTP" caption above the one-time password
 * (a read-only field with a Copy button), a badge counting down the
 * seconds it stays valid, and an action button that opens the TOTP setup.
 *
 * Inputs: none
 * Output: none; sets self.view, toptValueTextField, remainingTimeButton
 *         and showSetupButton.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 43)];
  view.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

  NSTextField *caption = [NSTextField labelWithString:VAULT_UI_STRING(@"MPTOTPViewController", @"mP4-nH-7TA.title", @"TOTP")];
  caption.controlSize = NSControlSizeSmall;
  caption.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  caption.textColor = NSColor.disabledControlTextColor;
  [caption setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [caption setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  HNHUITextField *value = [[HNHUITextField alloc] initWithFrame:NSMakeRect(0, 0, 406, 21)];
  value.editable = NO;
  value.selectable = YES;
  value.bezeled = YES;
  value.bezelStyle = NSTextFieldSquareBezel;
  value.drawsBackground = YES;
  value.usesSingleLineMode = YES;
  value.lineBreakMode = NSLineBreakByTruncatingTail;
  value.cell.truncatesLastVisibleLine = YES;
  value.delegate = self;
  [value setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [value setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *remaining = [NSButton buttonWithTitle:@"" target:nil action:nil];
  remaining.bezelStyle = NSBezelStyleBadge;
  remaining.font = [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize];
  remaining.enabled = NO;
  [remaining setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *setup = [NSButton buttonWithImage:[NSImage imageNamed:NSImageNameActionTemplate] target:self action:@selector(showOTPSetup:)];
  setup.imageScaling = NSImageScaleProportionallyDown;
  [setup setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSStackView *row = [NSStackView stackViewWithViews:@[value, remaining, setup]];
  row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
  row.alignment = NSLayoutAttributeCenterY;
  [row setHuggingPriority:249.99998474121094 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [row setHuggingPriority:249.99998474121094 forOrientation:NSLayoutConstraintOrientationVertical];

  NSStackView *column = [NSStackView stackViewWithViews:@[caption, row]];
  column.orientation = NSUserInterfaceLayoutOrientationVertical;
  column.alignment = NSLayoutAttributeLeading;
  column.translatesAutoresizingMaskIntoConstraints = NO;
  [view addSubview:column];
  [NSLayoutConstraint activateConstraints:@[
    [column.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:1],
    [view.bottomAnchor constraintEqualToAnchor:column.bottomAnchor],
    [view.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
    [column.topAnchor constraintEqualToAnchor:view.topAnchor],
    [column.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
  ]];

  self.view = view;
  self.toptValueTextField = value;
  self.remainingTimeButton = remaining;
  self.showSetupButton = setup;
}

- (void)viewDidLoad {
  /* The countdown rests while nobody sees the window, so the code is out of date when it is seen again. */
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didChangeOcclusion:) name:NSWindowDidChangeOcclusionStateNotification object:nil];
  self.remainingTimeButton.title = @"";
  self.toptValueTextField.buttonTitle = NSLocalizedString(@"COPY", @"Copy the TOTP value to the clipboard");
  __weak MPTOTPViewController *welf = self;
  self.toptValueTextField.buttonActionBlock = (^void(NSTextField *tf) {
    NSText *text = [welf.view.window fieldEditor:NO forObject:welf.toptValueTextField];
    if([text isKindOfClass:NSTextView.class]) {
      [welf textField:welf.toptValueTextField textView:(NSTextView *)text performAction:@selector(copy:)];
    }
  });
}

- (IBAction)showOTPSetup:(id)sender {
  MPEntryInspectorViewController *vs = (MPEntryInspectorViewController*)self.parentViewController;
  [vs showOTPSetup:sender];
}


- (void)setRepresentedObject:(id)representedObject {
  NSArray *notificationNames = @[KPKWillAddAttributeNotification, KPKDidAddAttributeNotification, KPKWillChangeAttributeNotification, KPKDidChangeAttributeNotification, KPKWillRemoveAttributeNotification, KPKDidRemoveAttributeNotification];
  if(self.representedObject) {
    for(NSString *notificationName in notificationNames) {
      [NSNotificationCenter.defaultCenter removeObserver:self name:notificationName object:self.representedObject];
    }
  }
  super.representedObject = representedObject;
  if(representedObject) {
    for(NSString *notificationName in notificationNames) {
      [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_didChangeAttribute:) name:notificationName object:representedObject];
    }
  }
  [self _didChangeAttribute:nil];
}

- (BOOL)textField:(NSTextField *)textField textView:(NSTextView *)textView performAction:(SEL)action {
  if(action == @selector(copy:)) {
    MPPasteboardOverlayInfoType info = MPPasteboardOverlayInfoCustom;
    NSMutableString *selectedValue = [[NSMutableString alloc] init];
    for(NSValue *rangeValue in textView.selectedRanges) {
      [selectedValue appendString:[textView.string substringWithRange:rangeValue.rangeValue]];
    }
    if(selectedValue.length == 0) {
      [selectedValue setString:textField.stringValue];
    }
    NSString *name = NSLocalizedString(@"TOTP", "Field TOTP was copied to the pasteboard");
    [MPPasteBoardController.defaultController copyObject:selectedValue overlayInfo:info name:name atView:self.view];
    return NO;
  }
  return YES;
}


- (void)_didChangeAttribute:(NSNotification *)notification {
  [self _updateDisplay];
}

/*
 * _didChangeOcclusion: — a window was covered or uncovered: if it is this one, bring the code up to date.
 *
 * Inputs:
 *   notification — the notification, of the window
 */
- (void)_didChangeOcclusion:(NSNotification *)notification {
  if(notification.object == self.view.window) {
    [self count_down];
  }
}

- (void)viewWillAppear {
  [super viewWillAppear];
  [self _updateDisplay];
}

- (void)dealloc {
  [self.timer invalidate];
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * keep_timer: — run the one timer that counts down, just after each whole second, or stop it.
 *
 * Inputs:
 *   run — whether a code is on screen
 */
- (void)keep_timer:(BOOL)run {
  if(run == (self.timer != nil)) {
    return;
  }
  [self.timer invalidate];
  self.timer = nil;
  if(run) {
    __weak MPTOTPViewController *welf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
      [welf count_down];
    }];
    self.timer.fireDate = [NSDate dateWithTimeIntervalSince1970:floor(NSDate.date.timeIntervalSince1970) + 1.02];
    self.timer.tolerance = 0.1;
  }
}

/*
 * count_down — show the seconds left, in a window somebody sees.  Making the code reads and decrypts the
 * entry's fields, so that is left for when it has expired or the entry was changed.  An attribute's own
 * change is not told to the entry's observers; the modification date gives it away.
 */
- (void)count_down {
  if(!(self.view.window.occlusionState & NSWindowOcclusionStateVisible)) {
    return;
  }
  KPKEntry *entry = (KPKEntry *)self.representedObject;
  NSTimeInterval now = NSDate.date.timeIntervalSince1970;
  if(self.generator == nil || now >= self.codeExpires || ![entry.timeInfo.modificationDate isEqualToDate:self.generatorDate]) {
    [self _updateDisplay];
    return;
  }
  self.generator.time = now;
  [self show_remaining];
}

/*
 * show_remaining — write the seconds the code is still valid, as of the generator's time.
 */
- (void)show_remaining {
  NSString *template = NSLocalizedString(@"TOTP_REMAINING_TIME_%ld_SECONDS", @"Time in seconds remaining for a valid TOTP string, format should be %ld");
  self.remainingTimeButton.title = [NSString stringWithFormat:template, (NSUInteger)self.generator.remainingTime];
}

/*
 * _updateDisplay — make the entry's code afresh and show it, or hide the row if it has none.
 */
- (void)_updateDisplay {
  KPKEntry *entry = (KPKEntry *)self.representedObject;
  BOOL showTOTP = entry.hasTimeOTP;
  self.view.hidden = !showTOTP;
  if(showTOTP) {
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    self.generator = entry.hasSteamOTP ? [[KPKSteamOTPGenerator alloc] initWithAttributes:entry.attributes] : [[KPKTimeOTPGenerator alloc] initWithAttributes:entry.attributes];
    self.generatorDate = entry.timeInfo.modificationDate;
    self.generator.time = now;
    self.codeExpires = floor(now) + self.generator.remainingTime;
    NSString *stringValue = self.generator.string;
    self.toptValueTextField.stringValue = stringValue ? stringValue : @"";
    [self show_remaining];
  }
  else {
    self.generator = nil;
    self.remainingTimeButton.title = @"";
    self.toptValueTextField.stringValue = @"";
  }
  [self keep_timer:showTOTP && self.view.window != nil];
}
@end
