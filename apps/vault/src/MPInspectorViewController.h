//
//  MPInspectorTabViewController.h
//  MacPass
//
//  Created by Michael Starke on 05.03.13.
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
#import <HNHUi/HNHUi.h>
@class MPIconImageView;

@interface MPInspectorViewController : MPViewController <HNHUITextViewDelegate>

@property (weak) NSTextField *noSelectionInfo;
@property (weak) MPIconImageView *itemImageView;
@property (weak) NSTextField *itemNameTextField;

- (IBAction)pickIcon:(id)sender;
- (IBAction)pickExpiryDate:(id)sender;
- (IBAction)showPluginData:(id)sender;

/* Separate call to ensure all registered objects are in place */
- (void)registerNotificationsForDocument:(NSDocument *)document;

@end

/*
 * inspector_caption — the small grey label over an inspector field
 * ("Title", "Notes", "Window Associations"), as MacPass's inspector
 * interface files had it.
 *
 * Inputs:
 *   text — the label's text
 *
 * Output: the label, for Auto Layout (translatesAutoresizingMaskIntoConstraints NO).
 */
NSTextField *inspector_caption(NSString *text);

/*
 * inspector_field — an editable, bezeled, single-line text field of the
 * inspector: the class's own cell (HNHUITextField and HNHUISecureTextField
 * bring theirs), clipping and scrolling its text, sending its action when
 * editing ends.
 *
 * Inputs:
 *   field_class — NSTextField or a subclass of it
 *
 * Output: the field, for Auto Layout.
 */
NSTextField *inspector_field(Class field_class);

/*
 * inspector_image_button — a push button showing only an image (the
 * action, add, remove, lock and Quick Look templates of the inspector).
 *
 * Inputs:
 *   image   — the image's name
 *   target  — receives the action; nil sends it up the responder chain
 *   action  — sent on a click; NULL for none
 *   toggles — YES for a button that stays pushed in while on (push on,
 *             push off), NO for a momentary one
 *
 * Output: the button, for Auto Layout.
 */
NSButton *inspector_image_button(NSImageName image, id target, SEL action, BOOL toggles);

/*
 * inspector_tags_field — the inspector's Tags token field: editable,
 * bezeled, 77 points tall.
 *
 * Output: the token field, for Auto Layout.
 */
NSTokenField *inspector_tags_field(void);
