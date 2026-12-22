/*
 * library_window.m — see library_window.h.
 */

#import "library_window.h"
#import "app_delegate.h"
#import "commands.h"
#import "bookmarks_bar.h"
#import "favicons.h"
#import "ui_util.h"
#import "look.h"
#import "shared_tool_panel.h"

#include "identity.h"

NSPasteboardType const browser_bookmark_pasteboard_type = @"io.camb.browser.bookmark-id";

/* The toolbar's identifiers.                                                */
static NSString *const toolbar_ident = @"browser.library";
static NSString *const search_ident  = @"browser.library.search";

/* The sidebar's row kinds.                                                  */
typedef NS_ENUM(NSInteger, side_kind) {
    side_bookmarks,          /* the top level                                 */
    side_folder,             /* one folder                                    */
    side_history,
};

/* One sidebar row.                                                          */
@interface side_row : NSObject
@property (nonatomic, assign) side_kind kind;
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, assign) int64_t   folder_id;   /* side_folder's id     */
@property (nonatomic, assign) NSInteger depth;       /* its nesting          */
@property (nonatomic, assign) BOOL      has_folders; /* folders inside: it can fold */
@property (nonatomic, assign) BOOL      folded;      /* folded: its folders are not listed */
@end
@implementation side_row
@end

/* One list row: a bookmark, a folder, or a visit.                           */
@interface list_row : NSObject
@property (nonatomic, assign) int64_t   row_id;
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *url;         /* '' for a folder      */
@property (nonatomic, assign) BOOL      is_folder;
@property (nonatomic, assign) BOOL      from_history; /* a visit, not a bookmark or folder */
@property (nonatomic, assign) int64_t   parent_id;   /* a bookmark's folder, 0 = the top level */
@property (nonatomic, assign) int64_t   visits;
@property (nonatomic, assign) int64_t   when;        /* created or last visit */
@end
@implementation list_row
/*
 * key — what tells this row from every other, in either list.
 *
 * Output:
 *   the key.
 */
- (NSString *)
key
{
    return [NSString stringWithFormat:@"%@%lld", self.from_history ? @"h" : @"b", (long long)self.row_id];
}
@end

/* The list's columns.                                                       */
static NSString *const col_title  = @"title";
static NSString *const col_url    = @"url";
static NSString *const col_visits = @"visits";
static NSString *const col_when   = @"when";

@interface browser_library_window () <NSTableViewDataSource, NSTableViewDelegate, NSToolbarDelegate,
                                      NSSearchFieldDelegate, NSWindowDelegate, NSMenuItemValidation>
@property (nonatomic, strong) browser_context *context;
@property (nonatomic, strong) SharedTable *sidebar;
@property (nonatomic, strong) SharedTable *table;
@property (nonatomic, strong) SharedSplitController *split;
@property (nonatomic, strong) NSSearchField *search_field;
@property (nonatomic, strong) NSTextField *status_label;
@property (nonatomic, strong) NSArray<side_row *> *side_rows;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *unfolded;   /* the ids of the sidebar folders unfolded since the window opened; the rest are folded */
@property (nonatomic, strong) NSArray<list_row *> *rows;
@property (nonatomic, assign) browser_library_page page;
@property (nonatomic, assign) int64_t folder_id;
@property (nonatomic, assign) BOOL syncing_sidebar;   /* reloading it: its selection notices are ours */
@property (nonatomic, assign) BOOL fetching_icons;    /* a Fetch Missing Icons is running: the status bar is its */
@end

static const shared_command_handler_t *library_commands(size_t *n);

@implementation browser_library_window

/*
 * init_with_context: — see library_window.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, browser_look_library_w, browser_look_library_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    if ((self = [super initWithWindow:window]) == nil) {
        return nil;
    }
    _context = context;
    _rows    = @[];
    _unfolded = [NSMutableSet set];
    window.title        = @"Library";
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.delegate     = self;
    window.minSize      = NSMakeSize(browser_look_library_min_w, browser_look_library_min_h);
    window.tabbingMode  = NSWindowTabbingModeDisallowed;
    window.releasedWhenClosed = NO;
    [window center];
    [self build_layout];
    [self build_toolbar];
    [self refresh];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(store_changed:)
                                               name:browser_store_changed_note object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(icon_changed:)
                                               name:browser_favicon_changed object:nil];
    return self;
}

/*
 * dealloc — stop listening.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * make_table: — a SharedTable in a scroll view, a drop target for dragged
 * bookmark rows.
 *
 * Inputs:
 *   source_list — YES for the sidebar's look
 *
 * Output:
 *   the table (its scroll view is its enclosingScrollView).
 */
- (SharedTable *)
make_table:(BOOL)source_list
{
    SharedTable *table = browser_table(self);
    table.allowsMultipleSelection = !source_list;
    table.allowsEmptySelection    = !source_list;
    if (source_list) {
        table.style      = NSTableViewStyleSourceList;
        table.headerView = nil;
    } else {
        table.usesAlternatingRowBackgroundColors = YES;
        table.allowsColumnReordering = NO;
        table.doubleAction = @selector(row_activated:);
        table.target       = self;
        [table setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
    }
    [table registerForDraggedTypes:@[browser_bookmark_pasteboard_type]];
    return table;
}

/*
 * add_column:title:width:fill:editable: — a list column.
 *
 * Inputs:
 *   ident    — the column's identifier (col_*)
 *   title    — its header
 *   width    — its first width
 *   fill     — YES for THE fill column (shared_ui_fit_columns)
 *   editable — YES when its cells edit in place
 */
- (void)
add_column:(NSString *)ident title:(NSString *)title width:(CGFloat)width fill:(BOOL)fill editable:(BOOL)editable
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:ident];
    column.title    = title;
    column.width    = width;
    column.minWidth = fill ? browser_look_library_title_min : browser_look_library_column_min;
    column.editable = editable;
    column.resizingMask = fill ? NSTableColumnAutoresizingMask : NSTableColumnUserResizingMask;
    [self.table addTableColumn:column];
}

/*
 * build_layout — the sidebar and the list in a split view, the status bar
 * under them, a context menu on each table.
 */
- (void)
build_layout
{
    self.sidebar = [self make_table:YES];
    NSTableColumn *side_column = [[NSTableColumn alloc] initWithIdentifier:@"side"];
    [self.sidebar addTableColumn:side_column];

    self.table = [self make_table:NO];
    [self add_column:col_title  title:@"Title"      width:260 fill:YES  editable:YES];
    [self add_column:col_url    title:@"Address"    width:300 fill:NO   editable:NO];
    [self add_column:col_visits title:@"Visits"     width:60  fill:NO   editable:NO];
    [self add_column:col_when   title:@"Last Visit" width:140 fill:NO   editable:NO];

    SharedSplitController *split = [[SharedSplitController alloc] init];
    NSSplitViewItem *side = [NSSplitViewItem sidebarWithViewController:[self controller_for:self.sidebar.enclosingScrollView]];
    side.canCollapse      = YES;
    side.minimumThickness = shared_look_sidebar_min_w;
    side.holdingPriority  = NSLayoutPriorityDefaultLow + 1;
    [split addSplitViewItem:side];
    [split addSplitViewItem:shared_ui_pane_item(self.table.enclosingScrollView, 300)];
    split.view.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *root = self.window.contentView;
    [root addSubview:split.view];
    /* A 1 pt rule, then the status bar with its label centred on the bar
     * alone (the browser window's layout). */
    NSView *status = [[NSView alloc] initWithFrame:NSZeroRect];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:status];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    rule.boxType = NSBoxSeparator;
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:rule];
    self.status_label = shared_ui_status_label(status, status.centerYAnchor, NSTextAlignmentLeft);
    [NSLayoutConstraint activateConstraints:@[
        [split.view.topAnchor constraintEqualToAnchor:root.topAnchor],
        [split.view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [split.view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [rule.topAnchor constraintEqualToAnchor:split.view.bottomAnchor],
        [rule.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1],
        [status.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [status.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [status.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [status.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [self.status_label.leadingAnchor constraintEqualToAnchor:status.leadingAnchor constant:shared_look_status_inset],
        [self.status_label.trailingAnchor constraintLessThanOrEqualToAnchor:status.trailingAnchor constant:-shared_look_status_inset],
    ]];
    self.split = split;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    [menu addItem:shared_command_menu_item(@"open-url", nil)];
    [menu addItem:[self copy_item]];
    [menu addItem:shared_command_menu_item(@"edit-item", nil)];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_command_menu_item(@"new-folder", nil)];
    [menu addItem:shared_command_menu_item(@"delete-item", nil)];
    self.table.menu = menu;

    NSMenu *side_menu = [[NSMenu alloc] initWithTitle:@""];
    [side_menu addItem:shared_command_menu_item(@"new-folder", nil)];
    NSMenuItem *delete_folder = [[NSMenuItem alloc] initWithTitle:@"Delete Folder…" action:@selector(delete_clicked_folder:)
                                                    keyEquivalent:@""];
    delete_folder.target = self;
    [side_menu addItem:delete_folder];
    self.sidebar.menu = side_menu;
}

/*
 * copy_item — the context menu's Copy Address.
 *
 * Output:
 *   the item.
 */
- (NSMenuItem *)
copy_item
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Copy Address" action:@selector(copy_address:) keyEquivalent:@""];
    item.target = self;
    return item;
}

/*
 * controller_for: — a view controller around a view (a split item wants one).
 *
 * Inputs:
 *   view — the view
 *
 * Output:
 *   the controller.
 */
- (NSViewController *)
controller_for:(NSView *)view
{
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = view;
    return controller;
}

/*
 * build_toolbar — New Folder, Delete, Fetch Missing Icons and the search
 * field.
 */
- (void)
build_toolbar
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:toolbar_ident];
    toolbar.delegate                = self;
    toolbar.displayMode             = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbar = toolbar;
}

/*
 * toolbar_idents — the items, left to right.
 *
 * Output:
 *   the identifiers.
 */
static NSArray<NSToolbarItemIdentifier> *
toolbar_idents(void)
{
    return @[ @"new-folder", @"delete-item", @"fetch-icons", NSToolbarFlexibleSpaceItemIdentifier, search_ident ];
}

/*
 * toolbarDefaultItemIdentifiers: — the items shown.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *
 * Output:
 *   toolbar_idents().
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

/*
 * toolbarAllowedItemIdentifiers: — the same set.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *
 * Output:
 *   toolbar_idents().
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — the search
 * field or a command button.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *   ident   — the item's identifier
 *   flag    — unused
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident willBeInsertedIntoToolbar:(BOOL)flag
{
    if ([ident isEqualToString:search_ident]) {
        NSSearchToolbarItem *item = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
        item.label = @"Search";
        item.searchField.delegate = self;
        item.searchField.placeholderString = @"Search";
        item.searchField.sendsSearchStringImmediately = YES;
        [item.searchField.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
        self.search_field = item.searchField;
        return item;
    }
    return shared_command_toolbar_item(ident);
}

/* ── Data ───────────────────────────────────────────────────────────────── */

/*
 * refresh — see library_window.h.
 */
- (void)
refresh
{
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &all, NULL);
    [self refresh_sidebar:&all];
    [self refresh_rows:&all];
    browser_bookmark_list_free(&all);
}

/*
 * refresh_sidebar: — Bookmarks, the folder tree, History; the selection
 * kept.  A folder the list showed that is gone falls back to the top
 * level.  A folded folder's folders are left out (every folder starts
 * folded); the folder shown is never hidden that way, so its ancestors
 * unfold first.
 *
 * Inputs:
 *   all — the whole tree
 */
- (void)
refresh_sidebar:(const browser_bookmark_list *)all
{
    NSMutableArray<side_row *> *rows = [NSMutableArray array];
    side_row *top = [[side_row alloc] init];
    top.kind  = side_bookmarks;
    top.title = @"Bookmarks";
    [rows addObject:top];
    /* The list comes parents first, so a folder's depth is its parent's + 1,
     * and it is hidden when its parent is folded or hidden. */
    NSMutableDictionary<NSNumber *, NSNumber *> *depths  = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *, NSNumber *> *parents = [NSMutableDictionary dictionary];
    NSMutableSet<NSNumber *> *hidden = [NSMutableSet set];
    NSMutableSet<NSNumber *> *with_folders = [NSMutableSet set];
    BOOL shown_exists = self.folder_id == 0;
    for (size_t i = 0; i < all->count; i++) {
        const browser_bookmark *b = &all->items[i];
        if (browser_bookmark_is_folder(b)) {
            parents[@(b->id)] = @(b->parent_id);
            [with_folders addObject:@(b->parent_id)];
            shown_exists = shown_exists || b->id == self.folder_id;
        }
    }
    if (!shown_exists) {
        self.folder_id = 0;
    }
    for (NSNumber *parent = parents[@(self.folder_id)]; parent != nil && parent.longLongValue != 0; parent = parents[parent]) {
        [self.unfolded addObject:parent];
    }
    for (size_t i = 0; i < all->count; i++) {
        const browser_bookmark *b = &all->items[i];
        if (!browser_bookmark_is_folder(b)) {
            continue;
        }
        NSNumber *parent = @(b->parent_id);
        if (b->parent_id != 0 && ([hidden containsObject:parent] || ![self.unfolded containsObject:parent])) {
            [hidden addObject:@(b->id)];
            continue;
        }
        side_row *row   = [[side_row alloc] init];
        row.kind        = side_folder;
        row.folder_id   = b->id;
        row.title       = browser_string(b->title);
        row.depth       = b->parent_id == 0 ? 1 : depths[parent].integerValue + 1;
        row.has_folders = [with_folders containsObject:@(b->id)];
        row.folded      = ![self.unfolded containsObject:@(b->id)];
        depths[@(b->id)] = @(row.depth);
        [rows addObject:row];
    }
    side_row *history = [[side_row alloc] init];
    history.kind  = side_history;
    history.title = @"History";
    [rows addObject:history];
    self.side_rows = rows;
    /* reloadData and the selection below both post selection notices;
     * they would read the state back off the sidebar before it is set. */
    self.syncing_sidebar = YES;
    [self.sidebar reloadData];
    [self select_side_row];
    self.syncing_sidebar = NO;
}

/*
 * select_side_row — select the sidebar row for the page and folder shown.
 */
- (void)
select_side_row
{
    NSUInteger index = 0;
    for (NSUInteger i = 0; i < self.side_rows.count; i++) {
        side_row *row = self.side_rows[i];
        if (self.page == browser_library_history ? row.kind == side_history
            : (self.folder_id == 0 ? row.kind == side_bookmarks
                                   : row.kind == side_folder && row.folder_id == self.folder_id)) {
            index = i;
            break;
        }
    }
    [self.sidebar selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
}

/*
 * matches — does a bookmark row match the search text (title or URL,
 * case-insensitively)?
 *
 * Inputs:
 *   b      — the row
 *   search — the text, non-empty
 *
 * Output:
 *   YES or NO.
 */
static BOOL
matches(const browser_bookmark *b, NSString *search)
{
    return [browser_string(b->title) localizedCaseInsensitiveContainsString:search]
        || [browser_string(b->url) localizedCaseInsensitiveContainsString:search];
}

/*
 * refresh_rows: — the list for the page, folder and search: the shown
 * folder's contents in order, or every row matching the search.
 *
 * Inputs:
 *   all — the whole tree
 */
- (void)
refresh_rows:(const browser_bookmark_list *)all
{
    NSString *search = self.search_field.stringValue ?: @"";
    NSMutableArray<list_row *> *rows = [NSMutableArray array];
    NSUInteger folders = 0;
    if (self.page == browser_library_bookmarks) {
        for (size_t i = 0; i < all->count; i++) {
            const browser_bookmark *b = &all->items[i];
            if (search.length > 0 ? !matches(b, search) : b->parent_id != self.folder_id) {
                continue;
            }
            list_row *row = [[list_row alloc] init];
            row.row_id    = b->id;
            row.title     = browser_string(b->title);
            row.url       = browser_string(b->url);
            row.is_folder = browser_bookmark_is_folder(b);
            row.parent_id = b->parent_id;
            row.when      = b->created_at;
            folders      += row.is_folder;
            [rows addObject:row];
        }
    } else {
        browser_visit_list list = { 0 };
        browser_store_history(self.context.store, search.length > 0 ? search.UTF8String : NULL,
                              (size_t)browser_look_history_rows, &list, NULL);
        for (size_t i = 0; i < list.count; i++) {
            list_row *row = [[list_row alloc] init];
            row.row_id = list.items[i].id;
            row.title  = browser_string(list.items[i].title);
            row.url    = browser_string(list.items[i].url);
            row.visits = list.items[i].visits;
            row.from_history = YES;
            row.when   = list.items[i].last_visit;
            [rows addObject:row];
        }
        browser_visit_list_free(&list);
    }
    NSArray<NSString *> *before = [self.rows valueForKey:@"key"];
    self.rows = rows;
    BOOL history = self.page == browser_library_history;
    [self.table tableColumnWithIdentifier:col_visits].hidden = !history;
    [self.table tableColumnWithIdentifier:col_when].title    = history ? @"Last Visit" : @"Added";
    shared_ui_reload_keeping_selection(self.table, before, [rows valueForKey:@"key"]);
    NSUInteger pages = rows.count - folders;
    NSString  *count = [NSString stringWithFormat:@"%lu %@", (unsigned long)pages,
                        history ? (pages == 1 ? @"page" : @"pages") : (pages == 1 ? @"bookmark" : @"bookmarks")];
    if (folders > 0) {
        count = [count stringByAppendingFormat:@", %lu %@", (unsigned long)folders, folders == 1 ? @"folder" : @"folders"];
    }
    if (!self.fetching_icons) {
        shared_ui_status_show(self.status_label, count, NO);
    }
    /* The date column's floor is its widest date, so a long Address gives
     * way before a date truncates. */
    NSString *(^text)(NSTableColumn *, NSInteger) = ^NSString *(NSTableColumn *column, NSInteger row) {
        return [self cell_text:column.identifier row:row];
    };
    NSTableColumn *when = [self.table tableColumnWithIdentifier:col_when];
    when.minWidth = browser_look_library_column_min;
    when.minWidth = shared_ui_fitted_width(self.table, when, text);
    shared_ui_fit_columns(self.table, YES, text);
}

/*
 * cell_text:row: — what a cell shows.
 *
 * Inputs:
 *   ident — the column
 *   row   — the row
 *
 * Output:
 *   the text.
 */
- (NSString *)
cell_text:(NSString *)ident row:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.rows.count) {
        return @"";
    }
    list_row *item = self.rows[(NSUInteger)row];
    if ([ident isEqualToString:col_title]) {
        return item.title.length > 0 ? item.title : item.url;
    }
    if ([ident isEqualToString:col_url]) {
        return item.url;
    }
    if ([ident isEqualToString:col_visits]) {
        return [NSString stringWithFormat:@"%lld", item.visits];
    }
    return item.when > 0 ? shared_ui_format_date(item.when, shared_ui_date_list) : @"";
}

/*
 * store_changed: — the rows changed, here (browser_store_touched) or in
 * another app: reread while shown.
 *
 * Inputs:
 *   note — browser_store_changed_note (unused)
 */
- (void)
store_changed:(NSNotification *)note
{
    if (self.window.isVisible) {
        [self refresh];
    }
}

/*
 * icon_changed: — a site's icon became known: the rows for its pages show
 * it; the list is not rebuilt.
 *
 * Inputs:
 *   note — browser_favicon_changed, its userInfo naming the host
 */
- (void)
icon_changed:(NSNotification *)note
{
    NSString *host = note.userInfo[@"host"];
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [self.rows enumerateObjectsUsingBlock:^(list_row *row, NSUInteger i, BOOL *stop) {
        if (!row.is_folder && [browser_favicon_host(row.url) isEqualToString:host]) {
            [rows addIndex:i];
        }
    }];
    NSInteger column = [self.table columnWithIdentifier:col_title];
    if (rows.count > 0 && column >= 0) {
        [self.table reloadDataForRowIndexes:rows columnIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)column]];
    }
}

/*
 * icon_urls — the pages Fetch Missing Icons asks icons for: the list
 * shown, with every bookmark inside its folders (so the top level asks
 * for the whole library), or the matches of a search, or the History rows.
 *
 * Output:
 *   the URLs, folders' '' left out.
 */
- (NSArray<NSString *> *)
icon_urls
{
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    if (self.page == browser_library_history || (self.search_field.stringValue ?: @"").length > 0) {
        for (list_row *row in self.rows) {
            if (!row.is_folder && row.url.length > 0) {
                [urls addObject:row.url];
            }
        }
        return urls;
    }
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &all, NULL);
    /* Parents come before their children, so one pass knows whether a
     * row's parent lies inside the folder shown. */
    NSMutableSet<NSNumber *> *inside = [NSMutableSet setWithObject:@(self.folder_id)];
    for (size_t i = 0; i < all.count; i++) {
        const browser_bookmark *b = &all.items[i];
        if (![inside containsObject:@(b->parent_id)]) {
            continue;
        }
        if (browser_bookmark_is_folder(b)) {
            [inside addObject:@(b->id)];
        } else if (b->url != NULL && b->url[0] != '\0') {
            [urls addObject:browser_string(b->url)];
        }
    }
    browser_bookmark_list_free(&all);
    return urls;
}

/*
 * fetch_icons — Fetch Missing Icons: the icons of the sites in the list
 * that have none are downloaded; the status bar counts them, then says
 * how many came and how many sites have none, until the list next
 * changes.  The rows redraw as each icon arrives (icon_changed:).
 */
- (void)
fetch_icons
{
    self.fetching_icons = YES;
    __weak browser_library_window *weak_self = self;
    [self.context.favicons fetch_for_urls:[self icon_urls]
                                 progress:^(NSUInteger done, NSUInteger total, NSUInteger fetched, NSUInteger missing) {
        browser_library_window *self = weak_self;
        if (self == nil) {
            return;
        }
        if (done < total) {
            shared_ui_status_show(self.status_label, [NSString stringWithFormat:@"Fetching icons: %lu of %lu sites",
                                             (unsigned long)done, (unsigned long)total], NO);
            return;
        }
        self.fetching_icons = NO;
        NSString *text = [NSString stringWithFormat:@"Fetched %lu %@", (unsigned long)fetched, fetched == 1 ? @"icon" : @"icons"];
        if (missing > 0) {
            text = [text stringByAppendingFormat:@"; %lu %@ none", (unsigned long)missing, missing == 1 ? @"site has" : @"sites have"];
        }
        shared_ui_status_show(self.status_label, text, NO);
        [self.window.toolbar validateVisibleItems];
    }];
}

/*
 * show_page: — see library_window.h.  Opening the window folds every
 * sidebar folder again.
 */
- (void)
show_page:(browser_library_page)page
{
    if (!self.window.isVisible) {
        [self.unfolded removeAllObjects];
    }
    self.page      = page;
    self.folder_id = 0;
    [self refresh];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

/*
 * show_folder: — see library_window.h.
 */
- (void)
show_folder:(int64_t)folder_id
{
    self.page      = browser_library_bookmarks;
    self.folder_id = folder_id;
    [self refresh];
}

/* ── Tables ─────────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — rows of either table.
 *
 * Inputs:
 *   table — the sidebar or the list
 *
 * Output:
 *   the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return table == self.sidebar ? (NSInteger)self.side_rows.count : (NSInteger)self.rows.count;
}

/*
 * leading_constraint — the constraint that places one of a cell's views
 * from the cell's left edge, to indent a sidebar folder by its depth.
 *
 * Inputs:
 *   cell — the cell
 *   view — the icon or the folding triangle
 *
 * Output:
 *   the constraint, or nil.
 */
static NSLayoutConstraint *
leading_constraint(NSTableCellView *cell, NSView *view)
{
    for (NSLayoutConstraint *c in cell.constraints) {
        if (c.firstItem == view && c.firstAttribute == NSLayoutAttributeLeading) {
            return c;
        }
    }
    return nil;
}

/*
 * fold_button — a sidebar cell's folding triangle.
 *
 * Inputs:
 *   cell — the cell
 *
 * Output:
 *   the button.
 */
static NSButton *
fold_button(NSTableCellView *cell)
{
    for (NSView *sub in cell.subviews) {
        if ([sub.identifier isEqualToString:@"fold"]) {
            return (NSButton *)sub;
        }
    }
    return nil;
}

/*
 * fold_clicked: — the triangle before a sidebar folder: fold or unfold its
 * folders.
 *
 * Inputs:
 *   sender — the triangle, its tag the row
 */
- (void)
fold_clicked:(NSButton *)sender
{
    NSUInteger index = (NSUInteger)sender.tag;
    if (index >= self.side_rows.count || self.side_rows[index].kind != side_folder) {
        return;
    }
    NSNumber *id = @(self.side_rows[index].folder_id);
    if ([self.unfolded containsObject:id]) {
        [self.unfolded removeObject:id];
    } else {
        [self.unfolded addObject:id];
    }
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &all, NULL);
    [self refresh_sidebar:&all];
    browser_bookmark_list_free(&all);
}

/*
 * tableView:viewForTableColumn:row: — a cell: an icon and a label; the
 * label editable for a bookmark's title and folder.  A sidebar folder
 * with folders in it has the folding triangle before its icon.
 *
 * Inputs:
 *   table  — the sidebar or the list
 *   column — the column
 *   row    — the row
 *
 * Output:
 *   the cell view.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    BOOL      side  = table == self.sidebar;
    NSString *ident = side ? @"side" : column.identifier;
    NSTableCellView *cell = [table makeViewWithIdentifier:ident owner:self];
    if (cell == nil) {
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = ident;
        NSTextField *label = [NSTextField labelWithString:@""];
        label.font = [NSFont systemFontOfSize:side ? NSFont.systemFontSize : shared_look_ui_font];
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:label];
        cell.textField = label;
        NSLayoutXAxisAnchor *lead = cell.leadingAnchor;
        CGFloat lead_pad = side ? 0 : shared_look_cell_pad_h;
        if (side) {
            /* The folding triangle, in the indent before a nested folder's
             * icon (AppKit's disclosure button, on when unfolded); hidden
             * for a row with nothing to fold. */
            NSButton *fold = [NSButton buttonWithTitle:@"" target:self action:@selector(fold_clicked:)];
            fold.bezelStyle = NSBezelStyleDisclosure;
            [fold setButtonType:NSButtonTypeOnOff];
            fold.translatesAutoresizingMaskIntoConstraints = NO;
            fold.identifier = @"fold";
            [cell addSubview:fold];
            [NSLayoutConstraint activateConstraints:@[
                [fold.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
                [fold.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [fold.widthAnchor constraintEqualToConstant:browser_look_library_disclosure],
            ]];
        }
        if (side || [ident isEqualToString:col_title]) {
            /* The row's icon: the site's, a folder, the sidebar's symbols. */
            NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
            icon.translatesAutoresizingMaskIntoConstraints = NO;
            icon.imageScaling = NSImageScaleProportionallyUpOrDown;
            [cell addSubview:icon];
            cell.imageView = icon;
            [NSLayoutConstraint activateConstraints:@[
                [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:lead_pad],
                [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [icon.widthAnchor constraintEqualToConstant:browser_look_favicon],
                [icon.heightAnchor constraintEqualToConstant:browser_look_favicon],
            ]];
            lead     = icon.trailingAnchor;
            lead_pad = shared_look_cell_pad_h;
        }
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:lead constant:lead_pad],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:side ? 0 : -shared_look_cell_pad_h],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
        if (!side) {
            label.target = self;
            label.action = @selector(cell_edited:);
        }
    }
    if (side) {
        side_row *item = self.side_rows[(NSUInteger)row];
        cell.textField.stringValue = item.title;
        cell.textField.editable    = NO;
        cell.imageView.image = shared_ui_symbol(item.kind == side_folder ? @"folder" : item.kind == side_history ? @"clock" : @"book",
                                                browser_look_favicon);
        leading_constraint(cell, cell.imageView).constant = (CGFloat)item.depth * browser_look_library_indent;
        NSButton *fold = fold_button(cell);
        fold.hidden = !item.has_folders;
        fold.state  = item.folded ? NSControlStateValueOff : NSControlStateValueOn;
        fold.tag    = row;
        leading_constraint(cell, fold).constant = (CGFloat)item.depth * browser_look_library_indent - browser_look_library_disclosure;
    } else {
        list_row *item = (NSUInteger)row < self.rows.count ? self.rows[(NSUInteger)row] : nil;
        cell.textField.stringValue = [self cell_text:column.identifier row:row];
        if (cell.imageView != nil) {
            cell.imageView.image = item.is_folder ? shared_ui_symbol(@"folder", browser_look_favicon)
                                 : [self.context.favicons icon_for_url:item.url] ?: [browser_favicons placeholder];
        }
        cell.textField.editable    = column.editable && self.page == browser_library_bookmarks;
        cell.textField.tag         = (NSInteger)item.row_id;
        cell.textField.alignment   = [column.identifier isEqualToString:col_visits] ? NSTextAlignmentRight : NSTextAlignmentLeft;
    }
    return cell;
}

/*
 * tableViewSelectionDidChange: — a sidebar row chosen: show its list.
 *
 * Inputs:
 *   note — the table's notification
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    if (note.object != self.sidebar || self.sidebar.selectedRow < 0 || self.syncing_sidebar) {
        return;
    }
    side_row *row = self.side_rows[(NSUInteger)self.sidebar.selectedRow];
    self.page      = row.kind == side_history ? browser_library_history : browser_library_bookmarks;
    self.folder_id = row.kind == side_folder ? row.folder_id : 0;
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &all, NULL);
    [self refresh_rows:&all];
    browser_bookmark_list_free(&all);
}

/*
 * cell_edited: — a title was edited in place: save it.
 *
 * Inputs:
 *   field — the cell's label (its tag is the row's id, so a refresh that
 *           reordered the rows mid-edit cannot send the change to another
 *           bookmark)
 */
- (void)
cell_edited:(NSTextField *)field
{
    int64_t row_id = field.tag;
    NSUInteger index = [self.rows indexOfObjectPassingTest:^BOOL(list_row *row, NSUInteger i, BOOL *stop) {
        return row.row_id == row_id;
    }];
    if (index == NSNotFound || self.page != browser_library_bookmarks) {
        return;
    }
    list_row *item = self.rows[index];
    NSString *value = [field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    char *err = NULL;
    if (browser_store_bookmark_update(self.context.store, item.row_id, value.UTF8String, item.url.UTF8String, &err) != 0) {
        browser_show_error(self.window, @"Could not change the bookmark", err);   /* frees err */
    }
    browser_store_touched();
}

/*
 * row_activated: — double-click or Return: open the bookmarks in the
 * browser, each in a new tab (several at once must not replace one
 * another), or step into a folder.
 *
 * Inputs:
 *   sender — the table
 */
- (void)
row_activated:(id)sender
{
    NSIndexSet *rows = shared_ui_activated_rows(self.table);
    if (rows.count == 1 && self.rows[rows.firstIndex].is_folder) {
        [self show_folder:self.rows[rows.firstIndex].row_id];
        return;
    }
    [rows enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        if (self.rows[index].is_folder) {
            return;
        }
        [(browser_app_delegate *)NSApp.delegate open_url:[NSURL URLWithString:self.rows[index].url] new_tab:YES];
    }];
}

/*
 * copy_address: — the context menu's Copy Address: the selected URLs, one
 * per line.
 *
 * Inputs:
 *   sender — the item (unused)
 */
- (void)
copy_address:(id)sender
{
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    [self.table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        if (!self.rows[index].is_folder) {
            [urls addObject:self.rows[index].url];
        }
    }];
    if (urls.count > 0) {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:[urls componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
    }
}

/*
 * controlTextDidChange: — the search field: filter.
 *
 * Inputs:
 *   note — the field's notification
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    if (note.object == self.search_field) {
        browser_bookmark_list all = { 0 };
        browser_store_bookmarks(self.context.store, NULL, &all, NULL);
        [self refresh_rows:&all];
        browser_bookmark_list_free(&all);
    }
}

/* ── Drag and drop ──────────────────────────────────────────────────────── */

/*
 * tableView:pasteboardWriterForRow: — a bookmark or folder row is dragged
 * as its id.
 *
 * Inputs:
 *   table — the list (the sidebar's rows do not drag)
 *   row   — the row
 *
 * Output:
 *   the pasteboard item, or nil for a row that does not drag.
 */
- (id<NSPasteboardWriting>)
tableView:(NSTableView *)table pasteboardWriterForRow:(NSInteger)row
{
    if (table != self.table || self.page != browser_library_bookmarks || (NSUInteger)row >= self.rows.count) {
        return nil;
    }
    NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
    [item setString:[NSString stringWithFormat:@"%lld", self.rows[(NSUInteger)row].row_id] forType:browser_bookmark_pasteboard_type];
    return item;
}

/*
 * drop_folder:row:operation: — the folder a drop at a table position
 * files into: a sidebar row that is a folder (or Bookmarks, the top
 * level), a list row that is a folder.
 *
 * Inputs:
 *   table     — the sidebar or the list
 *   row       — the row proposed
 *   operation — on the row or above it
 *
 * Output:
 *   the folder's id, 0 for the top level, or -1 when the position takes
 *   no drop.
 */
- (int64_t)
drop_folder:(NSTableView *)table row:(NSInteger)row operation:(NSTableViewDropOperation)operation
{
    if (operation != NSTableViewDropOn || row < 0) {
        return -1;
    }
    if (table == self.sidebar) {
        side_row *side = (NSUInteger)row < self.side_rows.count ? self.side_rows[(NSUInteger)row] : nil;
        return side.kind == side_bookmarks ? 0 : side.kind == side_folder ? side.folder_id : -1;
    }
    list_row *item = (NSUInteger)row < self.rows.count ? self.rows[(NSUInteger)row] : nil;
    return item.is_folder ? item.row_id : -1;
}

/*
 * dragged_ids — the ids on a drag's pasteboard.
 *
 * Inputs:
 *   info — the drag
 *
 * Output:
 *   the ids.
 */
static NSArray<NSNumber *> *
dragged_ids(id<NSDraggingInfo> info)
{
    NSMutableArray<NSNumber *> *ids = [NSMutableArray array];
    for (NSPasteboardItem *item in info.draggingPasteboard.pasteboardItems) {
        NSString *text = [item stringForType:browser_bookmark_pasteboard_type];
        if (text.length > 0) {
            [ids addObject:@(text.longLongValue)];
        }
    }
    return ids;
}

/*
 * reorders:row:operation: — is a drop at this place a reordering of the
 * folder shown (between two rows of the list, or on a bookmark row,
 * which puts the dragged rows before it) rather than a filing in a
 * folder?  Only the list, on the bookmarks page, outside a search (its
 * rows come from many folders) reorders.
 *
 * Inputs:
 *   table     — the sidebar or the list
 *   row       — the row proposed
 *   operation — on it or above it
 *
 * Output:
 *   YES for a reordering.
 */
- (BOOL)
reorders:(NSTableView *)table row:(NSInteger)row operation:(NSTableViewDropOperation)operation
{
    if (table != self.table || self.page != browser_library_bookmarks || self.search_field.stringValue.length > 0) {
        return NO;
    }
    return operation == NSTableViewDropAbove || [self drop_folder:table row:row operation:operation] < 0;
}

/*
 * tableView:validateDrop:proposedRow:proposedDropOperation: — bookmark
 * rows may be dropped on a folder (a sidebar row, or a folder row in the
 * list), never into a folder being dragged, or between the rows of the
 * folder shown to reorder it.
 *
 * Inputs:
 *   table     — the sidebar or the list
 *   info      — the drag
 *   row       — the row under the mouse
 *   operation — on it or above it
 *
 * Output:
 *   NSDragOperationMove, or none.
 */
- (NSDragOperation)
tableView:(NSTableView *)table validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
    proposedDropOperation:(NSTableViewDropOperation)operation
{
    NSArray<NSNumber *> *ids = dragged_ids(info);
    if (ids.count == 0) {
        return NSDragOperationNone;
    }
    if ([self reorders:table row:row operation:operation]) {
        [table setDropRow:row dropOperation:NSTableViewDropAbove];
        return NSDragOperationMove;
    }
    int64_t folder = [self drop_folder:table row:row operation:NSTableViewDropOn];
    if (folder < 0 || [ids containsObject:@(folder)]) {
        return NSDragOperationNone;
    }
    [table setDropRow:row dropOperation:NSTableViewDropOn];
    return NSDragOperationMove;
}

/*
 * tableView:acceptDrop:row:dropOperation: — file the dragged rows in the
 * folder dropped on, or place them before the row dropped above (last,
 * below the last row).
 *
 * Inputs:
 *   table     — the sidebar or the list
 *   info      — the drag
 *   row       — the row dropped on or above
 *   operation — on it or above it
 *
 * Output:
 *   YES when the rows were moved.
 */
- (BOOL)
tableView:(NSTableView *)table acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation
{
    if ([self reorders:table row:row operation:operation]) {
        int64_t before = row >= 0 && (NSUInteger)row < self.rows.count ? self.rows[(NSUInteger)row].row_id : 0;
        [self move_ids:dragged_ids(info) to_folder:self.folder_id before:before];
        return YES;
    }
    int64_t folder = [self drop_folder:table row:row operation:operation];
    if (folder < 0) {
        return NO;
    }
    [self move_ids:dragged_ids(info) to_folder:folder before:0];
    return YES;
}

/*
 * move_ids:to_folder:before: — see library_window.h.  Each row goes in
 * right before `before`, so a group keeps its order; a row dropped above
 * itself stays.
 */
- (void)
move_ids:(NSArray<NSNumber *> *)ids to_folder:(int64_t)folder_id before:(int64_t)before
{
    char *first = NULL;
    browser_store_batch_begin(self.context.store, NULL);
    for (NSNumber *id_number in ids) {
        char *err = NULL;
        if (id_number.longLongValue == before) {
            continue;
        }
        if (browser_store_bookmark_move(self.context.store, id_number.longLongValue, folder_id, before, &err) != 0 && first == NULL) {
            first = err;
        } else {
            free(err);
        }
    }
    browser_store_batch_end(self.context.store, 1, NULL);
    if (first != NULL) {
        browser_show_error(self.window, @"Could not move every item", first);   /* frees it */
    }
    browser_store_touched();
}

/* ── Editing, folders and deletion ──────────────────────────────────────── */

/*
 * edited_row — the bookmark Edit Bookmark… works on: the one selected
 * list row, when it is a bookmark (not a folder, not a history page).
 *
 * Output:
 *   the row, or nil.
 */
- (list_row *)
edited_row
{
    if (self.page != browser_library_bookmarks || self.table.numberOfSelectedRows != 1) {
        return nil;
    }
    list_row *row = self.rows[(NSUInteger)self.table.selectedRow];
    return row.is_folder ? nil : row;
}

/*
 * edit_selected — Edit Bookmark…: the bookmark panel over the Library,
 * filled with the selected bookmark's title, address and folder.
 */
- (void)
edit_selected
{
    list_row *row = [self edited_row];
    if (row != nil) {
        browser_bookmark_panel(self.window, self.context.store, row.row_id, row.title, row.url, row.parent_id);
    }
}


/*
 * new_folder — New Folder: a panel asks for the name; the folder goes
 * inside the one shown and is shown selected.
 */
- (void)
new_folder
{
    NSTextField *name = browser_text_field(@"", @"Name", browser_look_settings_field_w);
    NSStackView *content = shared_ui_vstack(@[name], shared_look_settings_row_gap);
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &all, NULL);
    char *path = browser_bookmark_list_path(&all, self.folder_id);
    NSString *where = path != NULL && path[0] != '\0' ? [NSString stringWithFormat:@"Inside %@.", browser_string(path)]
                                                       : @"At the top level of your bookmarks.";
    free(path);
    browser_bookmark_list_free(&all);
    int64_t parent = self.folder_id;
    __weak browser_library_window *weak_self = self;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:@"New Folder" headline:@"New Folder" subtitle:where
                                                        symbol:@"folder.badge.plus" content:content buttons:@[@"Create", @"Cancel"]
                                                   destructive:-1 handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        char *err = NULL;
        int64_t made = browser_store_folder_add(weak_self.context.store, name.stringValue.UTF8String, parent, time(NULL), &err);
        if (made < 0) {
            NSString *why = browser_string(err);
            free(err);
            return why;
        }
        browser_store_touched();
        NSUInteger row = [weak_self.rows indexOfObjectPassingTest:^BOOL(list_row *r, NSUInteger i, BOOL *stop) {
            return r.row_id == made;
        }];
        if (row != NSNotFound) {
            [weak_self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
            [weak_self.table scrollRowToVisible:(NSInteger)row];
        }
        return nil;
    }];
    [panel show_over:self.window];
    [panel.window makeFirstResponder:name];
}

/*
 * delete_clicked_folder: — the sidebar's Delete Folder…: the folder under
 * the context menu's click.
 *
 * Inputs:
 *   sender — the item (unused)
 */
- (void)
delete_clicked_folder:(id)sender
{
    side_row *row = [self clicked_side_row];
    if (row.kind == side_folder) {
        [self delete_rows:@[@(row.folder_id)] folders:1 bookmarks:0 history:NO name:row.title];
    }
}

/*
 * clicked_side_row — the sidebar row a context menu was opened on, else
 * the selected one.
 *
 * Output:
 *   the row, or nil.
 */
- (side_row *)
clicked_side_row
{
    NSInteger row = self.sidebar.clickedRow >= 0 ? self.sidebar.clickedRow : self.sidebar.selectedRow;
    return row >= 0 && (NSUInteger)row < self.side_rows.count ? self.side_rows[(NSUInteger)row] : nil;
}

/*
 * delete_selected — Delete: the selected list rows, or, with the sidebar
 * focused, the folder selected there.
 */
- (void)
delete_selected
{
    if (self.window.firstResponder == self.sidebar) {
        side_row *row = [self clicked_side_row];
        if (row.kind == side_folder) {
            [self delete_rows:@[@(row.folder_id)] folders:1 bookmarks:0 history:NO name:row.title];
        }
        return;
    }
    NSMutableArray<NSNumber *> *ids = [NSMutableArray array];
    __block NSUInteger folders = 0, bookmarks = 0;
    __block NSString  *name = nil;
    [self.table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger index, BOOL *stop) {
        list_row *item = self.rows[index];
        [ids addObject:@(item.row_id)];
        name = item.title.length > 0 ? item.title : item.url;
        if (item.is_folder) {
            folders++;
        } else {
            bookmarks++;
        }
    }];
    if (ids.count > 0) {
        [self delete_rows:ids folders:folders bookmarks:bookmarks history:self.page == browser_library_history
                     name:ids.count == 1 ? name : nil];
    }
}

/*
 * delete_rows:folders:bookmarks:history:name: — confirm, then remove rows: a
 * folder with everything in it.
 *
 * Inputs:
 *   ids       — the rows
 *   folders   — how many of them are folders (for the question)
 *   bookmarks — how many are bookmarks or pages
 *   history   — YES when they are history pages
 *   name      — the row's name when there is only one, else nil
 */
- (void)
delete_rows:(NSArray<NSNumber *> *)ids folders:(NSUInteger)folders bookmarks:(NSUInteger)bookmarks history:(BOOL)history name:(NSString *)name
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (bookmarks > 0) {
        [parts addObject:bookmarks == 1 ? (history ? @"this page from your history" : @"this bookmark")
                       : [NSString stringWithFormat:@"%lu %@", (unsigned long)bookmarks, history ? @"pages from your history" : @"bookmarks"]];
    }
    if (folders > 0) {
        [parts addObject:folders == 1 ? @"this folder" : [NSString stringWithFormat:@"%lu folders", (unsigned long)folders]];
    }
    NSString *what = [parts componentsJoinedByString:@" and "];
    if (name != nil) {
        what = [NSString stringWithFormat:history ? @"“%@” from your history" : folders > 0 ? @"the folder “%@”" : @"the bookmark “%@”",
                name];
    }
    NSString *note = folders > 0 ? @"Everything inside a folder goes with it." : nil;
    __weak browser_library_window *weak_self = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Delete %@?", what], note, @"Delete", YES, ^(BOOL confirmed) {
        if (!confirmed) {
            return;
        }
        for (NSNumber *id_number in ids) {
            if (history) {
                browser_store_history_remove(weak_self.context.store, id_number.longLongValue, NULL);
            } else {
                browser_store_bookmark_remove(weak_self.context.store, id_number.longLongValue, NULL);
            }
        }
        browser_store_touched();
    });
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * run_command: — see library_window.h.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)
run_command:(id)sender
{
    size_t n = 0;
    shared_command_run(library_commands(&n), n, self, sender);
}

/*
 * validateMenuItem: — the context menus' own items.
 *
 * Inputs:
 *   item — the item
 *
 * Output:
 *   YES to enable.
 */
- (BOOL)
validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(delete_clicked_folder:)) {
        return [self clicked_side_row].kind == side_folder;
    }
    return [self validateUserInterfaceItem:item];
}

/*
 * validateUserInterfaceItem: — enable the window's command items and Copy
 * Address.
 *
 * Inputs:
 *   item — the item
 *
 * Output:
 *   YES to enable.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (item.action == @selector(copy_address:)) {
        return self.table.selectedRow >= 0;
    }
    size_t n = 0;
    BOOL   handled = NO;
    BOOL   enabled = shared_command_validate(library_commands(&n), n, self, item, &handled);
    return handled ? enabled : YES;
}

/*
 * run_delete_item — Delete the selected rows.
 *
 * Inputs:
 *   target — the library window
 *   sender — unused
 */
static void
run_delete_item(id target, id sender)
{
    [(browser_library_window *)target delete_selected];
}

/*
 * validate_delete_item — Delete needs a selection: list rows, or a folder
 * in the focused sidebar.
 *
 * Inputs:
 *   target — the library window
 *   item   — unused
 *   state  — unused
 *
 * Output:
 *   YES with a selection.
 */
static BOOL
validate_delete_item(id target, id item, SharedCommandState *state)
{
    browser_library_window *window = target;
    if (window.window.firstResponder == window.sidebar) {
        return [window clicked_side_row].kind == side_folder;
    }
    return window.table.selectedRow >= 0;
}

/*
 * run_edit_item — Edit Bookmark… on the selected bookmark.
 *
 * Inputs:
 *   target — the library window
 *   sender — unused
 */
static void
run_edit_item(id target, id sender)
{
    [(browser_library_window *)target edit_selected];
}

/*
 * validate_edit_item — Edit Bookmark… needs exactly one bookmark selected.
 *
 * Inputs:
 *   target — the library window
 *   item   — unused
 *   state  — unused
 *
 * Output:
 *   YES with one bookmark selected.
 */
static BOOL
validate_edit_item(id target, id item, SharedCommandState *state)
{
    return [(browser_library_window *)target edited_row] != nil;
}

/*
 * run_new_folder — New Folder.
 *
 * Inputs:
 *   target — the library window
 *   sender — unused
 */
static void
run_new_folder(id target, id sender)
{
    [(browser_library_window *)target new_folder];
}

/*
 * validate_new_folder — a folder is made among bookmarks, not history.
 *
 * Inputs:
 *   target — the library window
 *   item   — unused
 *   state  — unused
 *
 * Output:
 *   YES on the bookmarks page.
 */
static BOOL
validate_new_folder(id target, id item, SharedCommandState *state)
{
    return ((browser_library_window *)target).page == browser_library_bookmarks;
}

/*
 * run_fetch_icons — Fetch Missing Icons.
 *
 * Inputs:
 *   target — the library window
 *   sender — unused
 */
static void
run_fetch_icons(id target, id sender)
{
    [(browser_library_window *)target fetch_icons];
}

/*
 * validate_fetch_icons — one run at a time, and only with pages listed.
 *
 * Inputs:
 *   target — the library window
 *   item   — unused
 *   state  — unused
 *
 * Output:
 *   YES when idle and the list is not empty.
 */
static BOOL
validate_fetch_icons(id target, id item, SharedCommandState *state)
{
    browser_library_window *window = target;
    return !window.fetching_icons && window.rows.count > 0;
}

/*
 * run_find — Find: the cursor goes to the search field.
 *
 * Inputs:
 *   target — the library window
 *   sender — unused
 */
static void
run_find(id target, id sender)
{
    browser_library_window *window = target;
    [window.window makeFirstResponder:window.search_field];
}

static const shared_command_handler_t handlers[] = {
    { @"delete-item", run_delete_item, validate_delete_item },
    { @"edit-item",   run_edit_item,   validate_edit_item },
    { @"new-folder",  run_new_folder,  validate_new_folder },
    { @"fetch-icons", run_fetch_icons, validate_fetch_icons },
    { @"find",        run_find,        NULL },
};

/*
 * library_commands — the handler table.
 *
 * Inputs:
 *   n — receives how many
 *
 * Output:
 *   the table.
 */
static const shared_command_handler_t *
library_commands(size_t *n)
{
    *n = sizeof handlers / sizeof handlers[0];
    return handlers;
}

@end
