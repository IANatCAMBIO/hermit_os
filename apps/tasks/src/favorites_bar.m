#import "favorites_bar.h"
#import "commands.h"
#import "library_window.h"
#import "ui_util.h"

#include "task_config.h"
#include "task_pane.h"

/*
 * favorite_menu — a right-click on a favorite: Edit Tag… (a tag's only)
 * and Remove from Favorites.
 *
 * Inputs:
 *   button_id — the row (task_sel_button_id)
 *
 * Output:
 *   the menu.
 */
static NSMenu *
favorite_menu(int64_t button_id)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    if (button_id > 0) [menu addItem:shared_command_menu_item(@"edit-tag", @(button_id))];
    [menu addItem:shared_command_menu_item(@"remove-favorite", @(button_id))];
    return menu;
}

/*
 * tasks_favorites_new — see favorites_bar.h.
 */
shared_favorites_bar *
tasks_favorites_new(TasksLibraryWindow *library)
{
    shared_favorites_bar      *bar          = [[shared_favorites_bar alloc] initWithFrame:NSZeroRect];
    __weak TasksLibraryWindow *weak_library = library;
    bar.context_menu = ^NSMenu *(int64_t button_id) { return favorite_menu(button_id); };
    bar.reordered    = ^(const char *order) { task_config_set(TASK_CFG_FAVORITES_ORDER, order); };
    bar.chosen       = ^(int64_t button_id) { [weak_library select:task_sel_from_button_id(button_id)]; };
    return bar;
}

/*
 * tasks_favorites_reload — see favorites_bar.h.
 */
void
tasks_favorites_reload(shared_favorites_bar *bar, TasksLibraryWindow *library)
{
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *idents = [NSMutableArray array];
    for (guint i = 0; i < task_view_count(); i++) {
        const TaskView *view = task_view_nth(i);
        if (!task_view_is_favorite(view)) continue;
        [titles addObject:tasks_string(view->label)];
        [idents addObject:@(task_sel_button_id((task_sel_t){ task_sel_view, i }))];
    }
    GPtrArray *tags = task_db_tags(library.app->db, SHARED_TAGS_CARRIED);
    for (guint i = 0; i < tags->len; i++) {
        const shared_tag *tag = g_ptr_array_index(tags, i);
        if (!tag->favorite) continue;
        [titles addObject:tasks_tag_title(tag)];
        [idents addObject:@(tag->id)];
    }
    task_ptr_array_free_tags(tags);

    gchar *saved = task_config_get(TASK_CFG_FAVORITES_ORDER);
    [bar show_titles:titles idents:idents order:saved];
    g_free(saved);
    tasks_favorites_update_selection(bar, library);
}

/*
 * tasks_favorites_update_selection — see favorites_bar.h.
 */
void
tasks_favorites_update_selection(shared_favorites_bar *bar, TasksLibraryWindow *library)
{
    bar.selected = task_sel_button_id(library.selection);
}
