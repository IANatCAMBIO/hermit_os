/*
 * shared_menus.h — the menu bar's standard parts, so that every app has the
 * same ones, worded and ordered as macOS does: the end of the app menu, the
 * Edit items and the Window menu.  An app adds its own menus and items
 * around them (its commands' with shared_command_add_items).
 */

#import <Cocoa/Cocoa.h>

/*
 * shared_menu_item — a menu item for an action sent up the responder chain.
 *
 * Inputs:
 *   title  — its title
 *   action — the selector; NULL for an item that holds a submenu
 *   key    — key equivalent, @"" for none
 *   mods   — the shortcut's modifiers, the full mask
 *
 * Output: the item, its target nil.
 */
NSMenuItem *shared_menu_item(NSString *title, SEL action, NSString *key, NSEventModifierFlags mods);

/*
 * shared_menu_add — add a menu to the menu bar, or a submenu to a menu.
 *
 * Inputs:
 *   parent — the bar or the menu
 *   title  — the new menu's title
 *
 * Output: the new, empty menu.
 */
NSMenu *shared_menu_add(NSMenu *parent, NSString *title);

/*
 * shared_menu_add_app_items — the end of the app menu: Services, Hide, Hide
 * Others, Show All and Quit.
 *
 * Inputs:
 *   menu     — the app menu
 *   app_name — the app's name, for Hide and Quit
 */
void shared_menu_add_app_items(NSMenu *menu, NSString *app_name);

/*
 * shared_menu_add_edit_items — Undo, Redo, Cut, Copy, Paste, Delete and
 * Select All: AppKit's own actions, so they work in every text field.
 *
 * Inputs:
 *   menu — the Edit menu
 */
void shared_menu_add_edit_items(NSMenu *menu);

/*
 * shared_menu_add_full_screen — Enter Full Screen, for a View menu.
 *
 * Inputs:
 *   menu — the menu
 */
void shared_menu_add_full_screen(NSMenu *menu);

/*
 * shared_menu_add_window_menu — the Window menu: Minimize, Zoom, the app's
 * own items if it has any, Bring All to Front, and below them the open
 * windows, which AppKit lists.
 *
 * Inputs:
 *   bar   — the menu bar
 *   items — the app's own items, or nil
 */
void shared_menu_add_window_menu(NSMenu *bar, NSArray<NSMenuItem *> *items);
