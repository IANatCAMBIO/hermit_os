/*
 * ui_util — the small AppKit helpers every Browser window shares, so each
 * exists once: core text as NSString, the app's icon, and the context the
 * windows work in (the store, the content blocker, the plugins).
 *
 * Main thread only.
 */

#import <Cocoa/Cocoa.h>

#import "adblock.h"
#import "autofill.h"
#import "vault.h"
#import "control.h"
#import "favicons.h"
#import "plugins.h"
#import "shared_ui.h"

#include "store.h"

/* Posted on the main thread when Browser's rows in the shared database
 * (bookmarks, history, sites) changed: by another app, which the app
 * delegate's poll (browser_store_changed) notices, or by this app, whose
 * writes the poll never reports (the store counts them as seen), so every
 * write made here is followed by browser_store_touched.  Every window
 * rereads on it: the bookmarks bar, the Library, the star.              */
extern NSNotificationName const browser_store_changed_note;

/*
 * browser_store_touched — this app wrote to its rows: post
 * browser_store_changed_note so every window rereads.  Main thread only.
 */
void browser_store_touched(void);

/*
 * browser_installed_safari_version — Safari's CFBundleShortVersionString,
 * or the system's major.minor when Safari's bundle cannot be read.  Reads
 * the disk: windows use browser_context's safari_version, read once.
 *
 * Output:
 *   the version, never nil.
 */
NSString *browser_installed_safari_version(void);

/*
 * browser_context — what every window is given: the one store, the one
 * content blocker, the one plugin set.  Owned by the app delegate for the
 * life of the app.
 */
@interface browser_context : NSObject
@property (nonatomic, assign, readonly) browser_store   *store;
@property (nonatomic, strong, readonly) browser_adblock *adblock;
@property (nonatomic, strong, readonly) browser_plugins *plugins;
@property (nonatomic, strong, readonly) browser_autofill *autofill;
@property (nonatomic, strong, readonly) browser_vault  *vault;
@property (nonatomic, strong, readonly) browser_favicons *favicons;
@property (nonatomic, strong, readonly) browser_control  *control;    /* automation; listens after start */

/*
 * safari_version — the installed Safari's version ("26.6.2"), read once at
 * launch, for the User-Agent string (user_agent.h); the system's version
 * when Safari's cannot be read (Safari's number follows the system's).
 */
@property (nonatomic, copy, readonly) NSString *safari_version;

/*
 * bookmarks_bar_shown — the View ▸ Bookmarks Bar setting, which every
 * window follows; writing it posts browser_store_changed_note.
 */
@property (nonatomic, assign) BOOL bookmarks_bar_shown;

/*
 * url_in_title — the Settings ▸ General switch that puts the page's
 * address after its title in every window's title bar ("Title — URL");
 * off by default.  Writing it posts browser_store_changed_note, on which
 * the windows retitle.
 */
@property (nonatomic, assign) BOOL url_in_title;

/*
 * back_cache — the Settings ▸ Loading switch that keeps the page a tab
 * left (and its web content process) suspended in memory, so Back shows
 * it at once; on by default.  Off, a tab holds only its current page and
 * Back loads the previous address again.  Writing it posts
 * browser_store_changed_note, on which every tab applies it.
 */
@property (nonatomic, assign) BOOL back_cache;

/*
 * connect_early, link_prefetch, speculation_rules — the Settings ▸ Loading
 * switches that start on the next page before it is asked for; all off by
 * default, and never in force in a private window.  connect_early opens a
 * connection to another site while the mouse rests on a link to it;
 * link_prefetch and speculation_rules let WebKit fetch what a page names in
 * <link rel=prefetch> and in its speculation rules.  Writing one posts
 * browser_store_changed_note, on which every tab applies it.
 */
@property (nonatomic, assign) BOOL connect_early;
@property (nonatomic, assign) BOOL link_prefetch;
@property (nonatomic, assign) BOOL speculation_rules;

/*
 * redirect_guard — the Settings ▸ Content Blocking switch that has Browser
 * ask before a page the blocker stopped something on sends the tab to
 * another site without a click; on by default.  Writing it posts
 * browser_store_changed_note.
 */
@property (nonatomic, assign) BOOL redirect_guard;

/*
 * redirect_sites — the answers remembered for it: a site's host to YES (it
 * may send the tab elsewhere) or NO.  Writing it posts
 * browser_store_changed_note; an empty one forgets them all.
 */
@property (nonatomic, copy) NSDictionary<NSString *, NSNumber *> *redirect_sites;

/*
 * toolbar_buttons — the Settings ▸ Toolbar choice: the identifiers of the
 * buttons every window's toolbar shows, in browser_toolbar_buttons' order;
 * unset, the buttons that table shows by default.  Writing it posts
 * browser_store_changed_note, on which every toolbar follows; writing nil
 * goes back to the defaults.
 */
@property (nonatomic, copy) NSArray<NSString *> *toolbar_buttons;

/*
 * unseen_downloads — how many downloads finished since Show Downloads was
 * last opened, in any window: the Downloads button's badge.  Counted in
 * memory only, from zero at launch.
 */
@property (nonatomic, assign) NSUInteger unseen_downloads;

/*
 * init_with_store: — the context over an open store: the blocker, the
 * plugins and the automation controller are made here (plugins load at
 * once; the blocker and the controller wait for their start).
 *
 * Inputs:
 *   store — the open store
 *
 * Output:
 *   the context.
 */
- (instancetype)init_with_store:(browser_store *)store;
@end

/*
 * browser_toolbar_button — one button the toolbar can show: a command
 * (the command table's identifier: its symbol, tooltip and action), the
 * name Settings ▸ Toolbar gives it, and whether it is shown before the user
 * chooses.  The address field and the ⋯ menu are always there and are not
 * in the table.
 */
typedef struct {
    NSString * __unsafe_unretained ident;
    NSString * __unsafe_unretained label;
    BOOL                           shown_by_default;
} browser_toolbar_button;

/*
 * browser_toolbar_buttons — the toolbar's optional buttons, in the order
 * they stand in it: the navigation buttons (before the address field),
 * then the content blocker's shield and the ⋯ menu's commands (after it,
 * before the menu).
 *
 * Inputs:
 *   count — out: how many
 *
 * Output:
 *   the table (static storage).
 */
const browser_toolbar_button *browser_toolbar_buttons(size_t *count);

/*
 * browser_toolbar_leading_count — how many of browser_toolbar_buttons
 * stand before the address field.
 */
extern const size_t browser_toolbar_leading_count;

/*
 * browser_string — an NSString from text the C core returned.  THE way to
 * bring core text into AppKit: @() returns nil for bytes that are not
 * valid UTF-8, and a nil string handed to a control raises.
 *
 * Inputs:
 *   text — NUL-terminated bytes; NULL is allowed
 *
 * Output:
 *   the string; text that is not UTF-8 is read as Latin-1; @"" for NULL.
 */
NSString *browser_string(const char *text);

/*
 * browser_html_escape — text made safe inside HTML: &, < and > become
 * entities, for the pages Browser writes itself (the error page, View
 * Source).
 *
 * Inputs:
 *   text — the text, not nil
 *
 * Output:
 *   the escaped text.
 */
NSString *browser_html_escape(NSString *text);

/*
 * browser_form — labelled controls in two aligned columns, as a panel
 * asks for a few values: the labels ("Title:") right-aligned at the left,
 * the controls at the right, a row per pair, the apps' text size.
 *
 * Inputs:
 *   labels   — the label texts
 *   controls — one control per label
 *
 * Output:
 *   the grid.
 */
NSGridView *browser_form(NSArray<NSString *> *labels, NSArray<NSView *> *controls);

/*
 * browser_in_new_tab — whether a page the user just picked (a bookmark, a
 * history item) should open in a new tab rather than the current one: it
 * should when ⌘ is held, as for a link in a page.
 *
 * Output:
 *   YES with ⌘ down at the moment of asking.
 */
BOOL browser_in_new_tab(void);

/*
 * browser_http_status — the status code of a fetch's response.
 *
 * Inputs:
 *   response — the response, nil allowed
 *
 * Output:
 *   the HTTP status, or 200 for a response that is not HTTP's (a file URL).
 */
NSInteger browser_http_status(NSURLResponse *response);

/*
 * browser_table — the start of every table here: a SharedTable with its
 * owner as data source and delegate, in a scroll view with a vertical
 * scroller that Auto Layout places.
 *
 * Inputs:
 *   owner — the data source and delegate
 *
 * Output:
 *   the table (its scroll view is its enclosingScrollView).
 */
SharedTable *browser_table(id<NSTableViewDataSource, NSTableViewDelegate> owner);

/* The identifier of a settings table's checkbox column.                  */
extern NSString *const browser_settings_col_on;

/*
 * browser_settings_table — a Settings table: alternating rows, text
 * columns user-resizable after the first (which takes the slack), and a
 * checkbox column (browser_settings_col_on) first when asked for, in a
 * bezelled scroll view at least the settings' table height tall and
 * hugging its height loosely, so a taller Settings window goes to the
 * table; Settings pins its width to the pane's.  A double-click sends the
 * owner row_activated: when it has one.
 *
 * Inputs:
 *   owner      — the data source, delegate and target
 *   checkboxes — YES for the checkbox column
 *   columns    — the text columns' identifiers and titles, alternating
 *
 * Output:
 *   the table (its scroll view is its enclosingScrollView).
 */
SharedTable *browser_settings_table(id<NSTableViewDataSource, NSTableViewDelegate> owner, BOOL checkboxes,
                                    NSArray<NSString *> *columns);

/*
 * browser_settings_text_cell — a reusable one-line text cell for a
 * Settings table, truncated at the tail.
 *
 * Inputs:
 *   table — the table asking
 *   owner — the cell's owner (the delegate)
 *
 * Output:
 *   the cell; set its textField's stringValue.
 */
NSTableCellView *browser_settings_text_cell(NSTableView *table, id owner);

/*
 * browser_small_button — a small push button, as Settings' buttons under
 * a table.
 *
 * Inputs:
 *   title  — its title
 *   target — receives the action
 *   action — sent on a click
 *
 * Output:
 *   the button.
 */
NSButton *browser_small_button(NSString *title, id target, SEL action);

/*
 * browser_app_icon — the app's own artwork (the bundled PNG) at a size, for
 * the Dock tile and the About panel (shared_ui_app_icon).
 *
 * Inputs:
 *   size — edge length in points
 *
 * Output:
 *   the shared image, or nil when the bundle has no icon.
 */
NSImage *browser_app_icon(CGFloat size);

/*
 * browser_popup_button — a pop-up menu of fixed choices in the apps' text
 * size: Settings' search-engine menu, the bookmark panel's folder menu.
 *
 * Inputs:
 *   titles — the choices, in index order
 *   target — receives the action
 *   action — sent when the selection changes
 *
 * Output:
 *   the pop-up, its first choice selected.
 */
NSPopUpButton *browser_popup_button(NSArray<NSString *> *titles, id target, SEL action);

/*
 * browser_text_field — an editable field in the apps' text size, for a
 * tool panel or Settings.
 *
 * Inputs:
 *   value       — the initial text
 *   placeholder — grey text while empty; may be nil
 *   width       — the field's width
 *
 * Output:
 *   the field.
 */
NSTextField *browser_text_field(NSString *value, NSString *placeholder, CGFloat width);

/*
 * browser_show_error — a failure in a tool panel over a window.
 *
 * Inputs:
 *   window — to centre over; nil for the screen
 *   title  — what failed
 *   err    — the core's words (freed here), or NULL
 */
void browser_show_error(NSWindow *window, NSString *title, char *err);
