//
//  MPSecurityPreferencesController.h
//  MacPass
//
//  Created by Michael Starke on 11.04.25.
//  Copyright © 2025 HicknHack Software GmbH. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import "MPViewController.h"
#import "MPPreferencesTab.h"

NS_ASSUME_NONNULL_BEGIN

@interface MPSecurityPreferencesController : MPViewController <MPPreferencesTab>

@property (strong) NSButton *clearPasteboardOnQuitCheckButton;
@property (strong) NSPopUpButton *clearPasteboardTimeoutPopup;
@property (strong) NSButton *preventUniversalClipboardSupportCheckButton;
@property (strong) NSPopUpButton *idleTimeOutPopup;
@property (strong) NSButton *lockOnSleepCheckButton;
@property (strong) NSButton *lockOnLogoutCheckButton;
@property (strong) NSButton *lockOnScreenSleepCheckButton;
/* Keep databases unlocked when their window is closed (kMPSettingsKeyKeepUnlockedOnClose). */
@property (strong) NSButton *keep_unlocked_check_button;
@property (strong) NSButton *rememberKeyFileCheckButton;
@property (strong) NSButton *allowScreenshotsCheckButton;

@end

NS_ASSUME_NONNULL_END
