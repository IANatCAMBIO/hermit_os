//
//  MPAppDelegate.h
//  MacPass
//
//  Created by Michael Starke on 19.07.12.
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

APPKIT_EXTERN NSString *const MPDidChangeStoredKeyFilesSettings;

@class MPEntryContextMenuDelegate;
@class vault_menu_bar;

@interface MPAppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>

@property (strong) NSMenuItem *saveMenuItem;
@property (strong) NSMenuItem *fixAutotypeMenuItem;
@property (strong) NSMenuItem *fileNewMenuItem;
@property (strong) NSMenu *itemMenu;
@property (strong) NSMenu *importMenu;
@property (strong) NSMenu *exportMenu;

@property (strong, readonly) MPEntryContextMenuDelegate *itemActionMenuDelegate;
/* Vault in the menu bar: the chest, and Minimize into it (vault_menu_bar.h). */
@property (strong, readonly) vault_menu_bar *menu_bar;
@property (readonly) BOOL isTerminating;

@property (nonatomic) BOOL isAllowedToStoreKeyFile;

/*
 * show_about: — the About panel (the app menu's and the menu bar chest's
 * About Vault).
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (IBAction)show_about:(id)sender;
- (IBAction)showPreferences:(id)sender;
- (IBAction)showPluginPrefences:(id)sender;
- (IBAction)showPasswordCreator:(id)sender;
- (IBAction)showAutotypeDoctor:(id)sender;
- (IBAction)createNewDatabase:(id)sender;
- (IBAction)openDatabase:(id)sender;
- (IBAction)showHelp:(id)sender;
/**
 *  Clears the stored key files for any documents.
 *  @param sender sender of this action
 */
- (IBAction)clearRememberdKeyFiles:(id)sender;

/*
 * menu_bar_installed — finish the menu bar vault_install_main_menu built:
 * fill the Item menu and the File menu's New items from the context-menu
 * helper, watch the File menu to retitle Save, and follow the Remember Key
 * Files setting.
 */
- (void)menu_bar_installed;

- (void)lockAllDocuments;

- (void)showWelcomeWindow;
- (void)hideWelcomeWindow;

@end
