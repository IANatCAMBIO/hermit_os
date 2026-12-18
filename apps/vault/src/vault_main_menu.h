/*
 * vault_main_menu — Vault's menu bar, built in code (it was MacPass's
 * MainMenu interface file).
 */

#import <Cocoa/Cocoa.h>

@class MPAppDelegate;

/*
 * vault_install_main_menu — build the menu bar and make it the
 * application's: the App, File, Edit, Item, View, Window and Help menus,
 * with NSApp's Services, Windows and Help menus set, and the delegate's
 * menu outlets (Save, New Database, Fix Auto-Type, the Item, Import and
 * Export menus) filled in.
 *
 * Inputs:
 *   delegate — the application delegate; the target of the app-level
 *              items and the delegate of the Item, Import and Export menus
 */
void vault_install_main_menu(MPAppDelegate *delegate);
