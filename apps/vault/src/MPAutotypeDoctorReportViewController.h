//
//  MPAutotypeDoctorReportViewController.h
//  MacPass
//
//  Created by Michael Starke on 05.07.19.
//  Copyright © 2019 HicknHack Software GmbH. All rights reserved.
//

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface MPAutotypeDoctorReportViewController : NSViewController

@property (strong) NSImageView *accessibiltyStatusImageView;
@property (strong) NSTextField *accessibiltyStatusTextField;

@property (strong) NSImageView *screenRecordingStatusImageView;
@property (strong) NSTextField *screenRecordingStatusTextField;
@property (strong) NSButton *requestScreenRecordingButton;

- (IBAction)openAccessibiltyPreferences:(id)sender;
- (IBAction)openScreenRecordingPreferences:(id)sender;
- (IBAction)requestScreenRecordingPermissions:(id)sender;
- (IBAction)openAutomationPreferences:(id)sender;

@end

NS_ASSUME_NONNULL_END
