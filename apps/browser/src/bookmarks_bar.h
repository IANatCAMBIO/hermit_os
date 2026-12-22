/*
 * bookmarks_bar — the strip of bookmark buttons under the toolbar, as the
 * Files app has one.  It shows the one folder BROWSER_BOOKMARKS_TOOLBAR: a
 * recessed button per bookmark in it, with the site's icon, and one per
 * folder inside it that drops its contents down as a menu, folders within
 * as submenus.  Every other bookmark is in the Bookmarks menu and the
 * Library only.  The bar follows the shared database and the favicons, and
 * View ▸ Show/Hide Bookmarks Bar shows or hides it (every window at once,
 * as a setting).  It is a title-bar accessory, so it sits between the
 * toolbar and the tab bar.  More bookmarks than fit scroll sideways under
 * the mouse wheel or the trackpad, with no scroll bar: an arrow at the
 * right edge says there is more that way, and a click on it scrolls a
 * bar's width.  The nested-menu builder the bar and the Bookmarks menu
 * share lives here too.
 */

#import <Cocoa/Cocoa.h>

#import "ui_util.h"

/*
 * browser_bookmark_menu_fill — add a folder's contents to a menu in their
 * order: a bookmark as an open-url item with its site's icon, a folder as
 * a submenu filled the same way.
 *
 * Inputs:
 *   menu     — the menu to fill
 *   list     — the whole tree, as browser_store_bookmarks gives it
 *   parent   — the folder's id (0 for the top level)
 *   favicons — the icons
 */
void browser_bookmark_menu_fill(NSMenu *menu, const browser_bookmark_list *list, int64_t parent,
                                browser_favicons *favicons);

/*
 * browser_bookmark_panel — the one bookmark panel, for Add Bookmark (⌘D)
 * and the Library's Edit Bookmark…: a headerless tool panel asking the
 * title, the address and the folder.  The folder list offers the top
 * level (Bookmarks), the Bookmarks Toolbar folder (even before it exists)
 * and every folder's path; a new folder, nested or not, is typed ("Work /
 * Clients") and made on saving.  The address is read as the address field
 * reads it ("example.com" gains "https://"); words that are not an address
 * are refused.  A refusal or a store error is shown in the panel, which
 * stays open.  Saving posts browser_store_touched.
 *
 * Inputs:
 *   over        — the window to show the panel over
 *   store       — the store to write to
 *   bookmark_id — the bookmark to edit, or 0 to add a new one
 *   title       — the title to start with
 *   url         — the address to start with
 *   parent_id   — the folder to start with, 0 for the top level; an edit
 *                 that picks another folder moves the bookmark to its end
 */
void browser_bookmark_panel(NSWindow *over, browser_store *store, int64_t bookmark_id,
                            NSString *title, NSString *url, int64_t parent_id);

@interface browser_bookmarks_bar : NSView

/* Called with the bookmark's URL when one of the bar's own buttons is
 * clicked, and whether it goes in a new tab (⌘ held) or the current one.
 * A folder's items go through the app's open-url command instead.       */
@property (nonatomic, copy) void (^selection_handler)(NSURL *url, BOOL new_tab);

/*
 * init_with_context: — build the bar over the context's store and icons,
 * listening for changes to both.
 *
 * Inputs:
 *   context — the app's context
 *
 * Output:
 *   the bar, filled.
 */
- (instancetype)init_with_context:(browser_context *)context;

/*
 * buttons — the bookmark and folder buttons, left to right.
 *
 * Output:
 *   the buttons.
 */
- (NSArray<NSButton *> *)buttons;

@end
