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

#import "shared_settings.h"

typedef NS_ENUM(NSUInteger, MPPreferencesTab) {
  MPPreferencesTabGeneral,
  MPPreferencesTabSecurity,
  MPPreferencesTabIntegration,
  MPPreferencesTabWorkflow,
  MPPreferencesTabPlugins
};

/*
 * MPPreferencesWindowController — Vault's Preferences: the apps' Settings
 * window (shared_settings.h), with a section for each MPPreferencesTab.
 */
@interface MPPreferencesWindowController : shared_settings_window

/*
 * showPreferencesTab: — bring the window up on one tab.
 *
 * Inputs:
 *   tab — the tab
 */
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
 * preferences_checkbox — a checkbox for a setting its tab binds to the
 * user defaults.
 *
 * Inputs:
 *   title — its title
 *
 * Output: the checkbox, set up for Auto Layout.
 */
NSButton *preferences_checkbox(NSString *title);
