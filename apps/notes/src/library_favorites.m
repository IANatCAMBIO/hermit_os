/*
 * library_favorites.m — which rows are in the library's Favorites bar, and
 * what its buttons do (library_favorites.h; the bar: shared_favorites.h).
 *
 * A button carries its row's favorite id (on_library_sb_fav_id): a tag's
 * id, or a negative number standing for a view, so one bar and one saved
 * order hold both.
 */

#import "library_favorites.h"

#import "library_commands.h"
#import "library_sidebar.h"
#import "shared_favorites.h"
#import "ui_util.h"

#include "config.h"
#include "db.h"

/* The setting holding the bar's order: row ids (on_library_sb_fav_id),
 * comma separated. */
static const char * const order_key = "favorites_order";

/* ── The favorite views ──────────────────────────────────────────────── */

/*
 * fixed_row_key — the setting holding whether a fixed row is in the bar.
 *
 * Inputs:
 *   kind — the row's kind
 *
 * Output: the key, or NULL for a row that cannot be a favorite.
 */
static const char *
fixed_row_key(on_sb_kind_t kind)
{
    switch (kind) {
    case on_sb_all:         return "favorite_all_notes";
    case on_sb_pinned:      return "favorite_pinned_notes";
    case on_sb_actions:     return "favorite_action_items";
    case on_sb_tag:                          /* the database's flag        */
    case on_sb_tags_header:
    case on_sb_trash:       return NULL;
    }
}

/*
 * on_library_favorite_row — see library_favorites.h.
 */
BOOL
on_library_favorite_row(on_sb_kind_t kind)
{
    const char *key = fixed_row_key(kind);
    return key != NULL && on_app_config_get_bool(key, FALSE);
}

/*
 * on_library_favorite_row_set — see library_favorites.h.
 */
void
on_library_favorite_row_set(on_sb_kind_t kind, BOOL favorite)
{
    const char *key = fixed_row_key(kind);
    if (key != NULL) on_app_config_set(key, favorite ? "1" : "0");
}

/* ── The bar ─────────────────────────────────────────────────────────── */

/* The bar of the (one) library window; its window owns it. */
static __weak shared_favorites_bar *favorites_bar;

/*
 * favorite_menu — a right-click on a favorite: Edit Tag… when it stands for
 * a tag (a view has nothing to edit), and Remove from Favorites, commands
 * carrying the row.
 *
 * Inputs:
 *   fav_id — the row's id in the bar (on_library_sb_fav_id)
 *
 * Output: the menu.
 */
static NSMenu *
favorite_menu(int64_t fav_id)
{
    on_sb_ref_t ref  = on_library_sb_fav_ref(fav_id);
    id          row  = on_library_sb_ref_value(ref.kind, ref.ident);
    NSMenu     *menu = [[NSMenu alloc] initWithTitle:@""];
    if (ref.kind == on_sb_tag) [menu addItem:shared_command_menu_item(@"edit-tag", row)];
    [menu addItem:shared_command_menu_item(@"remove-favorite", row)];
    return menu;
}

/*
 * on_library_favorites_new — see library_favorites.h.
 */
NSView *
on_library_favorites_new(NotesLibrary *lib)
{
    shared_favorites_bar *bar      = [[shared_favorites_bar alloc] initWithFrame:NSZeroRect];
    __weak NotesLibrary  *weak_lib = lib;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.context_menu = ^NSMenu *(int64_t fav_id) { return favorite_menu(fav_id); };
    bar.reordered    = ^(const char *order) { on_app_config_set(order_key, order); };
    bar.chosen       = ^(int64_t fav_id) {
        NotesLibrary *open = weak_lib;
        on_sb_ref_t   ref  = on_library_sb_fav_ref(fav_id);
        if (open != nil) on_library_sidebar_select(open, ref.kind, ref.ident);
    };
    favorites_bar = bar;
    on_library_favorites_refresh(lib);
    return bar;
}

/*
 * on_library_favorites_refresh — see library_favorites.h.
 */
void
on_library_favorites_refresh(NotesLibrary *lib)
{
    if (lib.app->db == NULL) return;
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *idents = [NSMutableArray array];

    /* The views the user put in the bar, in the sidebar's order: one the
     * sidebar is not listing (no pinned note, no action item) has no
     * button here, as a favorite tag no note carries has none.          */
    for (size_t i = 0; i < ON_SB_FAV_ROWS; i++) {
        on_sb_ref_t ref = { on_library_sb_fav_rows[i], 0 };
        if (!on_library_favorite_row(ref.kind) || !on_library_sb_row_shown(lib, ref.kind)) continue;
        [titles addObject:on_library_sb_row_label(ref.kind)];
        [idents addObject:@(on_library_sb_fav_id(ref))];
    }
    /* Then the tags Notes shows (the sidebar's), by name: a favorite no
     * note carries, Tasks' alone or gone, has no button here.           */
    GList *tags = on_db_tag_list(lib.app->db, SHARED_TAGS_CARRIED);
    for (GList *l = tags; l != NULL; l = l->next) {
        const shared_tag *t = l->data;
        if (!t->favorite) continue;
        [titles addObject:shared_ui_tag_label(@(t->emoji), @(t->name))];
        [idents addObject:@(on_library_sb_fav_id((on_sb_ref_t){ on_sb_tag, t->id }))];
    }
    on_db_tag_list_free(tags);

    gchar *saved = on_app_config_get(order_key);
    [favorites_bar show_titles:titles idents:idents order:saved];
    g_free(saved);
    on_library_favorites_update_selection(lib);
}

/*
 * on_library_favorites_update_selection — see library_favorites.h.
 */
void
on_library_favorites_update_selection(NotesLibrary *lib)
{
    favorites_bar.selected = on_library_sb_fav_id((on_sb_ref_t){ lib.sel_kind, lib.sel_id });
}
