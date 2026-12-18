//
//  MPDocumentSettingsWindowController.h
//  MacPass
//
//  Created by Michael Starke on 26.06.13.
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

#import <Cocoa/Cocoa.h>
#import <HNHUi/HNHUi.h>

typedef NS_ENUM(NSUInteger, MPDatabaseSettingsTab) {
  MPDatabaseSettingsTabGeneral,
  MPDatabaseSettingsTabSecurity,
  MPDatabaseSettingsTabAdvanced
};

@class MPDocument;
@class HNHRoundedTextField;

@interface MPDatabaseSettingsWindowController : HNHUISheetWindowController <NSTextFieldDelegate, NSTabViewDelegate>

@property (weak) NSTabView *sectionTabView;

/* General Tab */
@property (weak) NSTextField *databaseNameTextField;
@property (weak) NSPopUpButton *databaseCompressionPopupButton;
@property (weak) NSTextView *databaseDescriptionTextView;
@property (weak) NSColorWell *databaseColorColorWell;
@property (weak) NSTextField *fileVersionTextField;

/* Security Tab */
@property (weak) NSButton *createKeyDerivationParametersButton;
@property (weak) NSPopUpButton *cipherPopupButton;
@property (weak) NSPopUpButton *keyDerivationPopupButton;
@property (weak) NSTabView *keyDerivationSettingsTabView;

/* AES */
@property (weak) NSTextField *aesEncryptionRoundsTextField;
/* Argon2d */
@property (weak) NSTextField *argon2dThreadsTextField;
@property (weak) NSTextField *argon2dIterationsTextField;
@property (weak) NSTextField *argon2dMemoryTextField;
@property (weak) NSStepper *argon2dMemoryStepper;
/* Argon2id */
@property (weak) NSTextField *argon2idThreadsTextField;
@property (weak) NSTextField *argon2idIterationsTextField;
@property (weak) NSTextField *argon2idMemoryTextField;
@property (weak) NSStepper *argon2idMemoryStepper;

/* Advanced Tab*/
@property (weak) NSButton *enableHistoryCheckButton;
@property (weak) NSTextField *historyMaximumItemsTextField;
@property (weak) NSStepper *historyMaximumItemsStepper;

@property (weak) NSTextField *historyMaximumSizeTextField;
@property (weak) NSStepper *historyMaximumSizeStepper;

@property (weak) NSButton *enableTrashCheckButton;
@property (weak) NSButton *emptyTrashOnQuitCheckButton;
@property (weak) NSPopUpButton *selectTrashGoupPopUpButton;
@property (weak) NSTextField *defaultUsernameTextField;
@property (weak) NSPopUpButton *templateGroupPopUpButton;

@property (weak) NSButton *recommendKeyChangeCheckButton;
@property (weak) NSButton *enforceKeyChangeCheckButton;
@property (weak) NSButton *enforceKeyChangeOnceCheckButton;
@property (weak) NSTextField *recommendKeyChangeIntervalTextField;
@property (weak) NSStepper *recommendKeyChangeIntervalStepper;
@property (weak) NSTextField *enforceKeyChangeIntervalTextField;
@property (weak) NSStepper *enforceKeyChangeIntervalStepper;
@property (strong) NSTextField *lastKeyChangeTextField;

- (void)showSettingsTab:(MPDatabaseSettingsTab)tab;

@end


