/*
 * library_window — bookmarks and history in one window: a sidebar
 * (Bookmarks, the folder tree beneath it, History) and a list
 * (SharedTable) with a search field in the toolbar.  The list shows the
 * chosen folder's contents, folders among them with a folder icon and
 * bookmarks with their sites'; a search shows every match.  Every
 * sidebar folder starts folded when the window opens.  Double-click or
 * Return opens a bookmark in the front browser tab (the app delegate's
 * open-url) or steps into a folder; a title is edited in place.  Rows are
 * selected together and dragged onto a folder, in the sidebar or the list,
 * to file them there (onto Bookmarks for the top level).  New Folder
 * (⌥⌘N) makes a folder inside the one shown; ⌘⌫ deletes the selected
 * rows, a folder with everything in it, after a confirmation.  Rows come
 * from the shared database and refresh when it changes
 * (browser_store_changed_note).
 *
 * One library window per app, kept by the app delegate; closing hides it.
 */

#import <Cocoa/Cocoa.h>

#import "shared_ui.h"
#import "ui_util.h"

/* Which list the sidebar shows.                                             */
typedef NS_ENUM(NSInteger, browser_library_page) {
    browser_library_bookmarks,
    browser_library_history,
};

/* What a dragged bookmark row puts on the pasteboard: its id, as text.     */
extern NSPasteboardType const browser_bookmark_pasteboard_type;

@interface browser_library_window : NSWindowController <NSUserInterfaceValidations>

/* The sidebar (Bookmarks, its folders, History) and the list beside it,
 * readable so the UI check can look at their rows.                        */
@property (nonatomic, strong, readonly) SharedTable *sidebar;
@property (nonatomic, strong, readonly) SharedTable *table;

/* The folder whose contents the list shows; 0 = the top level.            */
@property (nonatomic, assign, readonly) int64_t folder_id;

/*
 * init_with_context: — the window, built and hidden.
 *
 * Inputs:
 *   context — the app's store
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_context:(browser_context *)context;

/*
 * show_page: — show the window on one of its lists.
 *
 * Inputs:
 *   page — bookmarks or history
 */
- (void)show_page:(browser_library_page)page;

/*
 * show_folder: — show a folder's contents (the sidebar follows).
 *
 * Inputs:
 *   folder_id — the folder, 0 for the top level
 */
- (void)show_folder:(int64_t)folder_id;

/*
 * refresh — read the rows again (the database changed).
 */
- (void)refresh;

/*
 * move_ids:to_folder:before: — file rows (bookmarks or folders) in a
 * folder, in their given order, before one of its rows or last: what a
 * drop does.  A move the store refuses (a folder into itself) is reported
 * and the rest go through.
 *
 * Inputs:
 *   ids       — the rows' ids
 *   folder_id — the folder, 0 for the top level
 *   before    — the row in it to place them before; 0 for last
 */
- (void)move_ids:(NSArray<NSNumber *> *)ids to_folder:(int64_t)folder_id before:(int64_t)before;

/*
 * run_command: — the action of the window-scope command items.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)run_command:(id)sender;

@end
