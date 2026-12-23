#import <Cocoa/Cocoa.h>
#import "shared_favorites.h"

@class TasksLibraryWindow;

/*
 * favorites_bar — the Favorites bar (shared_favorites.h) as Tasks fills it:
 * one button per FAVORITE view (TASK_CFG_FAVORITE_VIEWS) and tag
 * (shared_tag.favorite) in the order the user dragged them into
 * (TASK_CFG_FAVORITES_ORDER), new favorites at the end: views, then tags by
 * name.  Clicking a button selects its view or tag through
 * [library select:]; the selected one's is lit.  A right-click offers Edit
 * Tag… (a tag's emoji, the "edit-tag" command) and Remove from Favorites.
 *
 * It owns neither the selection, which lives on the window, nor the tags,
 * which are the database's.
 */

/*
 * tasks_favorites_new — build the bar, empty.
 *
 * Inputs:
 *   library — the window hosting it; held weakly
 *
 * Output:
 *   the bar; the window owns it, places it and sets its height.
 */
shared_favorites_bar *tasks_favorites_new(TasksLibraryWindow *library);

/*
 * tasks_favorites_reload — rebuild the buttons from the settings and the
 * database.
 *
 * Inputs:
 *   bar     — the bar
 *   library — its window
 */
void tasks_favorites_reload(shared_favorites_bar *bar, TasksLibraryWindow *library);

/*
 * tasks_favorites_update_selection — light the selected row's button, the
 * buttons as they are.
 *
 * Inputs:
 *   bar     — the bar
 *   library — its window
 */
void tasks_favorites_update_selection(shared_favorites_bar *bar, TasksLibraryWindow *library);
