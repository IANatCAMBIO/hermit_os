//
//  MPSettingsController.h
//  MacPass
//
//  Created by Michael Starke on 23.07.12.
//  Copyright (c) 2012 HicknHack Software GmbH. All rights reserved.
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

@protocol MPPreferencesTab;

typedef NS_ENUM(NSUInteger, MPPreferencesTab) {
  MPPreferencesTabGeneral,
  MPPreferencesTabSecurity,
  MPPreferencesTabIntegration,
  MPPreferencesTabWorkflow,
  MPPreferencesTabPlugins
};

@interface MPPreferencesWindowController : NSWindowController

- (void)showPreferences;
- (void)showPreferencesTab:(MPPreferencesTab)tab;

@end

/*
 * preferences_box — a titled group box, as the preferences tabs use to
 * group their settings. Its subviews go in its contentView.
 *
 * Inputs:
 *   title — the box's title; nil for a box without a title
 *
 * Output: the box, set up for Auto Layout.
 */
NSBox *preferences_box(NSString *title);

/*
 * preferences_note — a multi-line explanation in the small system font,
 * as the preferences tabs put below a setting.
 *
 * Inputs:
 *   text  — the explanation
 *   width — the width it wraps at
 *
 * Output: the label, set up for Auto Layout.
 */
NSTextField *preferences_note(NSString *text, CGFloat width);

/*
 * preferences_checkbox — a checkbox for a setting its tab binds to the
 * user defaults.
 *
 * Inputs:
 *   title — its title
 *
 * Output: the checkbox, set up for Auto Layout.
 */
NSButton *preferences_checkbox(NSString *title);
