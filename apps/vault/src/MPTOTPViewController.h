//
//  MPOTPViewController.h
//  MacPass
//
//  Created by Michael Starke on 27.11.20.
//  Copyright © 2020 HicknHack Software GmbH. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import <HNHUi/HNHUi.h>

NS_ASSUME_NONNULL_BEGIN

@interface MPTOTPViewController : NSViewController <HNHUITextFieldDelegate>
@property (strong) HNHUITextField *toptValueTextField;
@property (strong) NSButton *remainingTimeButton;
@property (strong) NSButton *showSetupButton;

@end

NS_ASSUME_NONNULL_END
