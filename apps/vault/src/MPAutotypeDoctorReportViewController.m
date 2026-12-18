//
//  MPAutotypeDoctorReportViewController.m
//  MacPass
//
//  Created by Michael Starke on 05.07.19.
//  Copyright © 2019 HicknHack Software GmbH. All rights reserved.
//

#import "MPAutotypeDoctorReportViewController.h"
#import "MPAutotypeDoctor.h"
#import "vault_ui.h"

#define DOCTOR_STRING(key, english) VAULT_UI_STRING(@"AutotypeDoctorReportViewController", key, english)

@implementation MPAutotypeDoctorReportViewController

/*
 * status_title — the heading of one permission's section, beside
 * its status light (system font, label colour).
 *
 * Inputs:
 *   text — the heading
 *
 * Output: the label, laid out by Auto Layout.
 */
static NSTextField *
status_title(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * status_light — the 16 point status light before a section's heading.
 *
 * Inputs: none
 * Output: the image view, showing the available light until updated.
 */
static NSImageView *
status_light(void)
{
  NSImageView *light = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
  light.image = [NSImage imageNamed:NSImageNameStatusAvailable];
  light.imageScaling = NSImageScaleProportionallyDown;
  light.refusesFirstResponder = YES;
  light.translatesAutoresizingMaskIntoConstraints = NO;
  [light setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [light setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];
  return light;
}

/*
 * explanation — a selectable, wrapping paragraph of small text explaining
 * a permission.
 *
 * Inputs:
 *   text  — the paragraph
 *   color — its text colour
 *
 * Output: the label, laid out by Auto Layout.
 */
static NSTextField *
explanation(NSString *text, NSColor *color)
{
  NSTextField *label = [NSTextField wrappingLabelWithString:text];
  label.controlSize = NSControlSizeSmall;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  label.textColor = color;
  label.translatesAutoresizingMaskIntoConstraints = NO;
  [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [label setContentCompressionResistancePriority:751 forOrientation:NSLayoutConstraintOrientationVertical];
  return label;
}

/*
 * loadView — builds what MacPass's AutotypeDoctorReportViewController
 * interface file held: the Accessibility section (status light, status
 * text, explanation, button to its System Settings pane), a separator,
 * then the Screen Recording section (status light, status text,
 * explanation, Request Permissions, a note on how that works, button to
 * its System Settings pane).
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 469)];

  NSImageView *accessibility_light = status_light();
  NSTextField *accessibility_status = status_title(DOCTOR_STRING(@"aIL-8W-63g.title", @"Accessibility"));
  NSTextField *accessibility_text = explanation(DOCTOR_STRING(@"6GI-KJ-Xue.title", @"Vault will send key press events to the system when Autotype or Global Autotype is executed. Since macOS 10.14 Mojave this is only possible, if Accessibility permissions are granted to the application."), NSColor.labelColor);
  NSButton *accessibility_button = [NSButton buttonWithTitle:DOCTOR_STRING(@"8m1-vs-pd5.title", @"Open Accessibilty Preferences…") target:self action:@selector(openAccessibiltyPreferences:)];

  NSBox *separator = [[NSBox alloc] initWithFrame:NSMakeRect(20, 305, 360, 5)];
  separator.boxType = NSBoxSeparator;

  NSImageView *recording_light = status_light();
  NSTextField *recording_status = status_title(DOCTOR_STRING(@"9gr-mz-2I4.title", @"Screen Recording"));
  NSTextField *recording_text = explanation(DOCTOR_STRING(@"7of-1z-Nfk.title", @"Vault will read every window title when Global Autotype is executed to find a match. Since macOS 10.15 Catalina it is not possible to read any window title, if the user has not granted permissions to record the screen. If you are running macOS 10.15 or higher, Vault will check if it can read every window title of currently visible windows. This test will not read the actual title. The titles aren't stored or processed in any way."), NSColor.labelColor);
  NSButton *request_button = [NSButton buttonWithTitle:DOCTOR_STRING(@"1Nx-Cg-TCn.title", @"Request Permissions…") target:self action:@selector(requestScreenRecordingPermissions:)];
  NSTextField *request_text = explanation(DOCTOR_STRING(@"Mhg-rd-1hK.title", @"To request Screen Recording permissions, Vault will try to capture a 1 by 1 Pixel sized screenshot of the top left part of your screen. The data is not stored nor processed in any way."), NSColor.secondaryLabelColor);
  request_text.preferredMaxLayoutWidth = 336;
  NSButton *recording_button = [NSButton buttonWithTitle:DOCTOR_STRING(@"lgB-Ys-L9R.title", @"Open Screen Recording Preferences…") target:self action:@selector(openScreenRecordingPreferences:)];

  for(NSView *subview in @[ separator, accessibility_button, request_button, recording_button ]) {
    subview.translatesAutoresizingMaskIntoConstraints = NO;
    [subview setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  }
  for(NSView *subview in @[ accessibility_light, accessibility_status, accessibility_text, accessibility_button, recording_light, recording_text, recording_status, separator, request_button, request_text, recording_button ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [accessibility_light.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [accessibility_light.centerYAnchor constraintEqualToAnchor:accessibility_status.centerYAnchor],
    [accessibility_status.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [accessibility_status.leadingAnchor constraintEqualToAnchor:accessibility_light.trailingAnchor constant:8],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:accessibility_status.trailingAnchor constant:20],
    [accessibility_text.topAnchor constraintEqualToAnchor:accessibility_status.bottomAnchor constant:8],
    [accessibility_text.leadingAnchor constraintEqualToAnchor:accessibility_status.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:accessibility_text.trailingAnchor constant:20],
    [accessibility_button.topAnchor constraintEqualToAnchor:accessibility_text.bottomAnchor constant:20],
    [accessibility_button.leadingAnchor constraintEqualToAnchor:accessibility_status.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:accessibility_button.trailingAnchor constant:20],
    [separator.topAnchor constraintEqualToAnchor:accessibility_button.bottomAnchor constant:20],
    [separator.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:separator.trailingAnchor constant:20],
    [recording_light.leadingAnchor constraintEqualToAnchor:accessibility_light.leadingAnchor],
    [recording_light.centerYAnchor constraintEqualToAnchor:recording_status.centerYAnchor],
    [recording_status.topAnchor constraintEqualToAnchor:separator.bottomAnchor constant:8],
    [recording_status.leadingAnchor constraintEqualToAnchor:accessibility_status.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:recording_status.trailingAnchor constant:20],
    [recording_text.topAnchor constraintEqualToAnchor:recording_status.bottomAnchor constant:8],
    [recording_text.leadingAnchor constraintEqualToAnchor:recording_status.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:recording_text.trailingAnchor constant:20],
    [request_button.topAnchor constraintEqualToAnchor:recording_text.bottomAnchor constant:20],
    [request_button.leadingAnchor constraintEqualToAnchor:recording_text.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:request_button.trailingAnchor constant:20],
    [request_text.topAnchor constraintEqualToAnchor:request_button.bottomAnchor constant:8],
    [request_text.leadingAnchor constraintEqualToAnchor:recording_text.leadingAnchor],
    [view.trailingAnchor constraintEqualToAnchor:request_text.trailingAnchor constant:20],
    [recording_button.topAnchor constraintEqualToAnchor:request_text.bottomAnchor constant:8],
    [recording_button.leadingAnchor constraintEqualToAnchor:recording_text.leadingAnchor],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:recording_button.trailingAnchor constant:20],
  ]];

  self.accessibiltyStatusImageView = accessibility_light;
  self.accessibiltyStatusTextField = accessibility_status;
  self.screenRecordingStatusImageView = recording_light;
  self.screenRecordingStatusTextField = recording_status;
  self.requestScreenRecordingButton = request_button;
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  [self _updateView];

}

- (void)openAccessibiltyPreferences:(id)sender {
  [MPAutotypeDoctor.defaultDoctor openAccessibiltyPreferences];
}

- (void)openScreenRecordingPreferences:(id)sender {
  [MPAutotypeDoctor.defaultDoctor openScreenRecordingPreferences];
}

- (IBAction)requestScreenRecordingPermissions:(id)sender {
  [MPAutotypeDoctor.defaultDoctor requestScreenRecordingPermission];
}

- (void)openAutomationPreferences:(id)sender {
  [MPAutotypeDoctor.defaultDoctor openAutomationPreferences];
}


- (void)_updateView {
  NSError *error;
  if([MPAutotypeDoctor.defaultDoctor hasAccessibiltyPermissions:&error]) {
    self.accessibiltyStatusImageView.image = [NSImage imageNamed:NSImageNameStatusAvailable];
    self.accessibiltyStatusTextField.stringValue = NSLocalizedString(@"AUTOTYPE_STATUS_ACCESSIBILTY_PERMISSIONS_OK", "Status label when no issue were found in accessibilty");
  }
  else {
    self.accessibiltyStatusImageView.image = [NSImage imageNamed:NSImageNameStatusUnavailable];
    if(error && error.localizedDescription) {
      self.accessibiltyStatusTextField.stringValue = error.localizedDescription;
    }
    else {
      self.accessibiltyStatusTextField.stringValue = NSLocalizedString(@"AUTOTYPE_STATUS_NO_ACCESSIBILTY_PERMISSIONS", "Status MacPass has no accessibilty permissions");
    }
  }
  if([MPAutotypeDoctor.defaultDoctor hasScreenRecordingPermissions:&error]) {
    self.requestScreenRecordingButton.enabled = NO;
    self.screenRecordingStatusImageView.image = [NSImage imageNamed:NSImageNameStatusAvailable];
    self.screenRecordingStatusTextField.stringValue = NSLocalizedString(@"AUTOTYPE_STATUS_SCREEN_RECORDING_PERMISSIONS_OK", "Status label when no issue were found in screen recording permissions");
  }
  else {
    self.requestScreenRecordingButton.enabled = YES;
    self.screenRecordingStatusImageView.image = [NSImage imageNamed:NSImageNameStatusUnavailable];
    if(error && error.localizedDescription) {
      self.screenRecordingStatusTextField.stringValue = error.localizedDescription;
    }
    else {
      self.screenRecordingStatusTextField.stringValue = NSLocalizedString(@"AUTOTYPE_STATUS_NO_SCREEN_RECORDING_PERMISSIONS", "Status MacPass has no screen recording permissions");
    }
  } 
}

@end
