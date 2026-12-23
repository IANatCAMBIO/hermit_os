/*
 * shared_favorites.h — the Favorites bar Notes and Tasks show under the
 * toolbar: a strip across the whole window with a button per favorite tag
 * or view, that pans sideways, and whose buttons drag into another order.
 */

#import <Cocoa/Cocoa.h>

/* ── The buttons ────────────────────────────────────────────────────────── */

/*
 * shared_favorite_button — a button in a Favorites bar standing for a tag.
 * It knows its tag's id and paints a lit background while on (the
 * accessory-bar bezel shows its pressed look only while the mouse is
 * held).  A press that moves less than shared_look_drag_slop is a click
 * and sends the action as a plain button's would.  A press that moves
 * further DRAGS the button along its strip to reorder it among the other
 * buttons there (its siblings of this class): they slide aside as its
 * leading edge passes their middle, it drops into the gap on release, and
 * `reordered` is told the new order, left to right, for the bar to save.
 * A right-click or control-click asks `context_menu` for the menu.
 */
@interface shared_favorite_button : NSButton
@property (nonatomic, assign) int64_t tag_id;
@property (nonatomic, copy) void (^reordered)(NSArray<shared_favorite_button *> *order);
@property (nonatomic, copy) NSMenu *(^context_menu)(shared_favorite_button *button);

/*
 * init_with_title:tag_id: — the button for a tag: its title in the apps'
 * text size, the accessory-bar bezel, a toggle; as wide as its title plus
 * shared_look_favorite_text_pad, at least shared_look_favorite_btn_min_w;
 * placed by shared_place_favorites.
 *
 * Inputs:
 *   title  — the tag's label (shared_ui_tag_label)
 *   tag_id — its tag
 *
 * Output: the button.
 */
- (instancetype)init_with_title:(NSString *)title tag_id:(int64_t)tag_id;
@end

/*
 * shared_place_favorites — lay a bar's buttons out in a row: from
 * shared_look_favorites_pad on the left, each at its own width,
 * shared_look_favorite_gap apart, centred in a strip
 * shared_look_favorites_bar_h tall.
 *
 * Inputs:
 *   buttons  — left to right
 *   animated — slide them into place (a drag) or put them there (a reload)
 *
 * Output: the row's width, with the padding at both ends: the strip's
 *         least width.
 */
CGFloat shared_place_favorites(NSArray<shared_favorite_button *> *buttons, BOOL animated);

/* ── The bar ────────────────────────────────────────────────────────────── */

/*
 * shared_favorites_bar — the bar.  The app gives it the favorites with
 * show_titles:idents:order: and answers its blocks; it holds neither the
 * selection nor which rows are favorites.  A wheel or two-finger swipe,
 * either way, pans the strip.  With no favorite the bar says how to make
 * one.
 *
 * It keeps its own height (shared_look_favorites_bar_h and a 1 pt rule
 * below) whatever height the window gives it, and is clipped, so it can
 * slide away.
 */
@interface shared_favorites_bar : NSView
/* A favorite was clicked: the app selects its row.                          */
@property (nonatomic, copy) void (^chosen)(int64_t ident);
/* A button was dragged into place: the new order for the app to save, as
 * shared_order_text writes it.                                              */
@property (nonatomic, copy) void (^reordered)(const char *order);
/* The menu of a right-click on a favorite.                                  */
@property (nonatomic, copy) NSMenu *(^context_menu)(int64_t ident);
/* The selected row, whose button is lit; one with no button lights none.    */
@property (nonatomic, assign) int64_t selected;

/*
 * show_titles:idents:order: — the buttons, replacing those there.
 *
 * Inputs:
 *   titles — the labels, in the order the favorites have by themselves
 *   idents — what each stands for, as the blocks and `selected` name it;
 *            never 0
 *   order  — the saved order (`reordered`), or NULL; a favorite it does not
 *            name goes at the end
 */
- (void)show_titles:(NSArray<NSString *> *)titles idents:(NSArray<NSNumber *> *)idents order:(const char *)order;
@end
