//
//  MPEntryInspectorViewController.h
//  MacPass
//
//  Created by Michael Starke on 27.07.13.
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

#import "MPViewController.h"
#import "HNHUi/HNHUi.h"
#import <Quartz/Quartz.h>

@class HNHUISecureTextField;
@class MPContextButton;
@class MPDocument;

@interface MPEntryInspectorViewController : MPViewController <NSPopoverDelegate, QLPreviewPanelDelegate, HNHUITextFieldDelegate>

@property (weak) NSSegmentedControl *infoTabControl;

/* General */
@property (weak) NSTabView *tabView;
@property (strong) NSView *generalView;

@property (weak) NSTextField *titleTextField;
@property (weak) NSTextField *usernameTextField;
@property (weak) NSTextField *URLTextField;
@property (weak) HNHUISecureTextField *passwordTextField;
@property (weak) NSButton *generatePasswordButton;
@property (weak) NSButton *togglePassword;
@property (weak) NSButton *pickExpireDateButton;
@property (weak) NSButton *expiresCheckButton;
@property (weak) NSTokenField *tagsTokenField;
@property (weak) NSTextField *uuidTextField;

@property (weak) MPContextButton *addCustomFieldButton;
@property (strong) NSStackView *fieldsStackView;

/* Attachments */
@property (weak) NSButtonCell *addAttachmentButton;

@property (weak) NSTableView *attachmentTableView;

/* Custom Fields */
@property (strong) NSTableView *customFieldsTableView;
@property (weak) NSButton *showCustomDataButton;

/* TOTP */
@property (strong) NSProgressIndicator *totpProgressIndicator;
@property (strong) NSTextField *totpLabelTextField;
@property (strong) NSTextField *totpCodeTextField;

/* Autotype */
@property (strong) NSView *autotypView;
@property (weak) NSButton *enableAutotypeCheckButton;
@property (weak) NSButton *obfuscateAutotypeCheckButton;
@property (weak) NSTableView *windowAssociationsTableView;
@property (weak) NSButton *showCustomEntrySequenceAutotypeBuilderButton;
@property (weak) NSTextField *customEntrySequenceTextField;
@property (weak) NSComboBox *windowTitleComboBox;

@property (weak) NSButton *showCustomAssociationSequenceAutotypeBuilderButton;

@property (weak) NSTextField *associationSequenceTextField;
@property (weak) NSButton *addWindowAssociationButton;
@property (weak) NSButton *removeWindowAssociationButton;

- (void)registerNotificationsForDocument:(MPDocument *)document;

- (IBAction)showPasswordGenerator:(id)sender;
- (IBAction)showReferenceBuilder:(id)sender;
- (IBAction)showAutotypeBuilder:(id)sender;
- (IBAction)showOTPSetup:(id)sender;

- (IBAction)saveAttachment:(id)sender;
- (IBAction)addAttachment:(id)sender;
- (IBAction)removeAttachment:(id)sender;

- (IBAction)addCustomField:(id)sender;
- (IBAction)removeCustomField:(id)sender;

- (IBAction)addWindowAssociation:(id)sender;
- (IBAction)removeWindowAssociation:(id)sender;

- (IBAction)toggleQuicklookPreview:(id)sender;
- (IBAction)toggleExpire:(NSButton*)sender;

@end
