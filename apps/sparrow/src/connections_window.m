/*
 * connections_window.m — see connections_window.h.
 */
#import "connections_window.h"

#import "connection_inspector.h"
#import "connection_list.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_menus.h"
#import "shared_ui.h"
#import "window_parts.h"

#include "look.h"

static NSString *const search_ident     = @"search";
static NSString *const inspector_w_key  = @"inspector_width";    /* its width when last dragged */
static NSString *const no_inspector_key = @"inspector_hidden";

/* The columns, left to right. */
static const struct {
    NSString *const __unsafe_unretained *ident;
    NSString *__unsafe_unretained title;
    CGFloat width;
    BOOL is_number;
} columns[] = {
    { &connection_column_name,     @"Program / Destination", 200.0, NO },
    { &connection_column_state,    @"State",                 75.0,  NO },
    { &connection_column_sockets,  @"Open",                  45.0,  YES },
    { &connection_column_received, @"Received",              75.0,  YES },
    { &connection_column_sent,     @"Sent",                  75.0,  YES },
    { &connection_column_last,     @"Last Active",           90.0,  YES },
};
static const size_t column_count = sizeof(columns) / sizeof(columns[0]);

/*
 * toolbar_idents — the toolbar, left to right.
 *
 * Output:
 *   the items' identifiers.
 */
static NSArray<NSToolbarItemIdentifier> *
toolbar_idents(void)
{
    return @[ @"toggle-firewall", @"pause-connections", @"clear-closed", @"expand-all", @"collapse-all",
              NSToolbarFlexibleSpaceItemIdentifier, @"toggle-inspector", search_ident ];
}

/*
 * connection_outline — an outline that selects on the mouse-down, as
 * SharedTable does.
 */
@interface connection_outline : NSOutlineView
@end

@implementation connection_outline

/*
 * mouseDown: — select the row, then go on as usual.
 *
 * Inputs:
 *   event — the mouse-down
 */
- (void)
mouseDown:(NSEvent *)event
{
    shared_ui_select_on_mouse_down(self, event);
    [super mouseDown:event];
}

@end

/*
 * fill_cell — bring a cell to what its row shows now.
 *
 * Inputs:
 *   cell   — the cell
 *   row    — the program or connection
 *   column — the column
 */
static void
fill_cell(NSTableCellView *cell, id<connection_row> row, NSString *column)
{
    NSString *text = connection_cell(row, column);
    NSColor *colour = row.state == connection_closed ? NSColor.secondaryLabelColor : NSColor.labelColor;

    if (![cell.textField.stringValue isEqualToString:text]) {
        cell.textField.stringValue = text;
    }
    if (cell.textField.textColor != colour) {
        cell.textField.textColor = colour;
    }
}

@interface connections_window () <NSWindowDelegate, NSToolbarDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate,
                                  NSSearchFieldDelegate, NSMenuDelegate, NSUserInterfaceValidations>
@end

@implementation connections_window {
    connection_list *_list;
    NSArray<connection_program *> *_programs;   /* those shown, in order            */
    NSArray<NSArray<connection *> *> *_shown;   /* the rows under each of them, as the
                                                   outline has them                 */
    connection_outline *_outline;
    NSMenu *_column_menu;
    connection_inspector *_inspector;
    NSSplitViewItem *_inspector_item;
    SharedSplitController *_split;
    NSSearchField *_search;
    NSTextField *_status;                       /* the bar's left: how many        */
    NSTextField *_since;                        /* its right: when the list begins */
    NSTimer *_timer;                            /* nil while nothing is read       */
    BOOL _paused;
}

/*
 * init — see connections_window.h.
 */
- (instancetype)
init
{
    NSWindow *window = [[shared_menu_bar_window alloc]
        initWithContentRect:NSMakeRect(0, 0, look_connections_w, look_connections_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered defer:YES];
    __weak connections_window *weak_self;

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    weak_self = self;
    _programs = @[];
    _shown = @[];
    _list = [[connection_list alloc] init];
    _list.changed = ^{ [weak_self refresh]; };
    window.contentMinSize = NSMakeSize(look_connections_min_w, look_connections_min_h);
    list_window_set_up(window, @"Connections", @"connections", self);
    [self build_content];
    return self;
}

/*
 * build_content — the list, the inspector, and the status bar under both.
 */
- (void)
build_content
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    CGFloat inspector_w = [defaults doubleForKey:inspector_w_key];
    CGFloat width;

    [self build_outline];
    scroll.documentView = _outline;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;
    _inspector = [[connection_inspector alloc] init];
    _split = [[SharedSplitController alloc] init];
    _split.width_changed = ^(NSInteger index, NSInteger new_width) {
        [NSUserDefaults.standardUserDefaults setDouble:new_width forKey:inspector_w_key];
    };
    _inspector_item = shared_ui_pane_item(_inspector, look_inspector_min_w);
    _inspector_item.canCollapse = YES;
    _inspector_item.holdingPriority = NSLayoutPriorityDefaultLow + 1;
    [_split addSplitViewItem:shared_ui_pane_item(scroll, look_list_min_w)];
    [_split addSplitViewItem:_inspector_item];
    list_window_fill(self.window, _split.view, &_status, &_since);
    width = NSWidth(_split.view.bounds) - _split.splitView.dividerThickness;
    [_split.splitView setPosition:width - (inspector_w > 0 ? inspector_w : look_inspector_w) ofDividerAtIndex:0];
    _inspector_item.collapsed = [defaults boolForKey:no_inspector_key];
}

/*
 * build_outline — the programs with their connections under them, and the
 * menus of its rows and its header.
 */
- (void)
build_outline
{
    _outline = [[connection_outline alloc] initWithFrame:NSZeroRect];
    _outline.rowHeight = look_row_h;
    _outline.style = NSTableViewStyleFullWidth;
    _outline.usesAlternatingRowBackgroundColors = YES;
    _outline.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    _outline.autoresizesOutlineColumn = NO;
    for (size_t i = 0; i < column_count; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:*columns[i].ident];
        BOOL is_name = i == 0;

        column.title = columns[i].title;
        column.width = columns[i].width;
        column.minWidth = is_name ? columns[i].width / 2 : columns[i].width / 1.5;
        column.headerCell.alignment = columns[i].is_number ? NSTextAlignmentRight : NSTextAlignmentLeft;
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:*columns[i].ident
                                                                       ascending:!columns[i].is_number];
        [_outline addTableColumn:column];
        if (is_name) {
            _outline.outlineTableColumn = column;
        }
    }
    _outline.sortDescriptors = @[ [NSSortDescriptor sortDescriptorWithKey:connection_column_last ascending:NO] ];
    _outline.autosaveName = @"connections";
    _outline.autosaveTableColumns = YES;
    _outline.menu = [[NSMenu alloc] initWithTitle:@""];
    [_outline.menu addItem:shared_menu_item(@"Copy Address", @selector(copy:), @"", 0)];
    shared_command_add_items(_outline.menu, @[ @"show-in-finder" ]);
    _column_menu = [[NSMenu alloc] initWithTitle:@""];
    _column_menu.delegate = self;
    _outline.headerView.menu = _column_menu;
    _outline.dataSource = self;
    _outline.delegate = self;
    _outline.target = self;
    _outline.doubleAction = @selector(row_activated:);
}

/* ── Reading ───────────────────────────────────────────────────────────── */

/*
 * start_reading — read the connections now and then, if the window is up, the
 * list is not paused, and it is not done already.
 */
- (void)
start_reading
{
    if (_timer != nil || _paused || !self.window.visible) {
        return;
    }
    _timer = [NSTimer scheduledTimerWithTimeInterval:look_read_every_s target:_list selector:@selector(read)
                                            userInfo:nil repeats:YES];
    _timer.tolerance = look_read_leeway_s;
    if (_since.stringValue.length == 0) {
        shared_ui_status_show(_since, [@"Since " stringByAppendingString:
                                           shared_ui_format_date((int64_t)time(NULL), @"HH:mm:ss")], NO);
    }
    [_list read];
}

/*
 * stop_reading — read no more.
 */
- (void)
stop_reading
{
    [_timer invalidate];
    _timer = nil;
}

/*
 * windowDidBecomeKey:, windowDidChangeOcclusionState: — the window has come
 * up, or can be seen again: read, and show what was missed.
 *
 * Inputs:
 *   notification — the window's
 */
- (void)
windowDidBecomeKey:(NSNotification *)notification
{
    [self start_reading];
}

- (void)
windowDidChangeOcclusionState:(NSNotification *)notification
{
    [self start_reading];
    [self refresh];
}

/*
 * windowWillClose: — stop, and let go of the list.
 *
 * Inputs:
 *   notification — the window's
 */
- (void)
windowWillClose:(NSNotification *)notification
{
    [self stop_reading];
    _paused = NO;
    [_list drop_all];
    _programs = @[];
    _shown = @[];
    [_outline reloadData];
    [_inspector show:nil];
    shared_ui_status_show(_since, nil, NO);
}

/* ── What it shows ─────────────────────────────────────────────────────── */

/*
 * take_in:shown: — bring the outline from the rows it has to those there are,
 * moving the ones that only changed places.
 *
 * Inputs:
 *   before       — the programs it has, in order
 *   shown_before — the rows under each of them
 */
- (void)
take_in:(NSArray<connection_program *> *)before shown:(NSArray<NSArray<connection *> *> *)shown_before
{
    NSMutableArray<connection_program *> *rows = [before mutableCopy];
    NSIndexSet *gone = [before indexesOfObjectsPassingTest:^BOOL(connection_program *program, NSUInteger i, BOOL *stop) {
        return ![self->_programs containsObject:program];
    }];

    [_outline beginUpdates];
    [_outline removeItemsAtIndexes:gone inParent:nil withAnimation:NSTableViewAnimationEffectNone];
    [rows removeObjectsAtIndexes:gone];
    for (NSUInteger i = 0; i < _programs.count; i++) {
        NSUInteger from = [rows indexOfObject:_programs[i]];

        if (from == NSNotFound) {
            [_outline insertItemsAtIndexes:[NSIndexSet indexSetWithIndex:i] inParent:nil
                             withAnimation:NSTableViewAnimationEffectNone];
        } else if (from != i) {
            [_outline moveItemAtIndex:(NSInteger)from inParent:nil toIndex:(NSInteger)i inParent:nil];
            [rows removeObjectAtIndex:from];
        }
        if (from != i) {
            [rows insertObject:_programs[i] atIndex:i];
        }
    }
    [_outline endUpdates];
    for (NSUInteger i = 0; i < _programs.count; i++) {
        NSUInteger at = [before indexOfObject:_programs[i]];

        if (at != NSNotFound && ![_shown[i] isEqualToArray:shown_before[at]]) {
            [_outline reloadItem:_programs[i] reloadChildren:YES];
        }
    }
}

/*
 * refresh — show the list as it is now.  A window nobody can see is left
 * alone until it can be.  Building rows is what costs most, so only those
 * that are new or in another place are.
 */
- (void)
refresh
{
    NSSortDescriptor *order = _outline.sortDescriptors.firstObject;
    NSArray<connection_program *> *before = _programs;
    NSArray<NSArray<connection *> *> *shown_before = _shown;

    if ((self.window.occlusionState & NSWindowOcclusionStateVisible) == 0) {
        return;
    }
    _programs = [_list arrange:_search.stringValue ?: @"" key:order.key ascending:order.ascending];
    _shown = [_programs valueForKey:@"shown"];
    if (![_programs isEqualToArray:before] || ![_shown isEqualToArray:shown_before]) {
        [self reload:^{ [self take_in:before shown:shown_before]; }];
    }
    [self refill_cells];
    [_inspector show:[self selected_row]];
    [self show_status];
}

/*
 * reload: — the rows have changed: take them in, with the same one selected.
 * What is expanded stays so; a search expands what it finds.
 *
 * Inputs:
 *   take_in — has the outline read what has changed
 */
- (void)
reload:(dispatch_block_t)take_in
{
    id selected = [self selected_row];
    NSInteger row;

    take_in();
    if (_search.stringValue.length > 0) {
        [_outline expandItem:nil expandChildren:YES];
    }
    row = selected == nil ? -1 : [_outline rowForItem:selected];
    if (row >= 0) {
        [_outline selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    } else {
        [_outline deselectAll:nil];
    }
}

/*
 * refill_cells — bring what the visible rows say up to date.
 */
- (void)
refill_cells
{
    NSRange rows = [_outline rowsInRect:_outline.visibleRect];

    for (NSUInteger row = rows.location; row < NSMaxRange(rows); row++) {
        id<connection_row> item = [_outline itemAtRow:(NSInteger)row];

        for (NSInteger column = 0; column < _outline.numberOfColumns; column++) {
            NSTableCellView *cell = [_outline viewAtColumn:column row:(NSInteger)row makeIfNecessary:NO];

            if (cell != nil) {
                fill_cell(cell, item, _outline.tableColumns[(NSUInteger)column].identifier);
            }
        }
    }
}

/*
 * show_status — the status bar's left: how much there is, or why nothing.
 */
- (void)
show_status
{
    NSUInteger open = [_list open_count];
    NSString *text = _list.problem;

    if (text == nil) {
        text = [NSString stringWithFormat:@"%lu program%@, %lu open connection%@%@", (unsigned long)_programs.count,
                                          _programs.count == 1 ? @"" : @"s", (unsigned long)open,
                                          open == 1 ? @"" : @"s", _paused ? @" (paused)" : @""];
    }
    if (![_status.stringValue isEqualToString:text]) {
        shared_ui_status_show(_status, text, NO);
    }
}

/*
 * selected_row — the row selected.
 *
 * Output:
 *   a program or a connection; nil for none.
 */
- (id)
selected_row
{
    return _outline.selectedRow < 0 ? nil : [_outline itemAtRow:_outline.selectedRow];
}

/*
 * outlineView:numberOfChildrenOfItem:, :child:ofItem:, :isItemExpandable: —
 * the programs, and under each its connections.
 *
 * Inputs:
 *   outline — the outline
 *   item    — a row; nil for the top
 *   index   — which child
 *
 * Output:
 *   how many; the child; whether it can have any.
 */
- (NSInteger)
outlineView:(NSOutlineView *)outline numberOfChildrenOfItem:(id)item
{
    return (NSInteger)(item == nil ? _programs.count : ((connection_program *)item).shown.count);
}

- (id)
outlineView:(NSOutlineView *)outline child:(NSInteger)index ofItem:(id)item
{
    return item == nil ? _programs[(NSUInteger)index] : ((connection_program *)item).shown[(NSUInteger)index];
}

- (BOOL)
outlineView:(NSOutlineView *)outline isItemExpandable:(id)item
{
    return [item isKindOfClass:connection_program.class];
}

/*
 * outlineView:viewForTableColumn:item: — a cell, for a program with its icon.
 *
 * Inputs:
 *   outline — the outline
 *   column  — the column
 *   item    — the row
 *
 * Output:
 *   the cell.
 */
- (NSView *)
outlineView:(NSOutlineView *)outline viewForTableColumn:(NSTableColumn *)column item:(id)item
{
    BOOL is_name = [column.identifier isEqualToString:connection_column_name];
    BOOL has_icon = is_name && [item isKindOfClass:connection_program.class];
    NSTableCellView *cell = list_cell(outline, has_icon ? @"program" : column.identifier, has_icon);

    cell.textField.alignment = column.headerCell.alignment;
    if (has_icon) {
        cell.imageView.image = ((connection_program *)item).icon;
    }
    fill_cell(cell, item, column.identifier);
    return cell;
}

/*
 * outlineView:sortDescriptorsDidChange: — a header was clicked.
 *
 * Inputs:
 *   outline — the outline
 *   old     — the order before
 */
- (void)
outlineView:(NSOutlineView *)outline sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old
{
    [self refresh];
}

/*
 * outlineViewSelectionDidChange: — another row is selected.
 *
 * Inputs:
 *   notification — the outline's
 */
- (void)
outlineViewSelectionDidChange:(NSNotification *)notification
{
    [_inspector show:[self selected_row]];
}

/*
 * controlTextDidChange: — typing in the search field: search once it pauses.
 *
 * Inputs:
 *   notification — the field's
 */
- (void)
controlTextDidChange:(NSNotification *)notification
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh) object:nil];
    [self performSelector:@selector(refresh) withObject:nil afterDelay:look_search_wait_s];
}

/*
 * menuNeedsUpdate: — the header's menu: the columns, those shown ticked.  The
 * first is always there.
 *
 * Inputs:
 *   menu — the menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    [menu removeAllItems];
    for (NSTableColumn *column in _outline.tableColumns) {
        NSMenuItem *item;

        if (column == _outline.outlineTableColumn) {
            continue;
        }
        item = [menu addItemWithTitle:column.title action:@selector(toggle_column:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = column;
        item.state = column.hidden ? NSControlStateValueOff : NSControlStateValueOn;
    }
}

/*
 * toggle_column: — hide a column, or show it again.
 *
 * Inputs:
 *   sender — its item in the header's menu
 */
- (void)
toggle_column:(NSMenuItem *)sender
{
    NSTableColumn *column = sender.representedObject;

    column.hidden = !column.hidden;
    [_outline sizeToFit];
}

/* ── Its commands ──────────────────────────────────────────────────────── */

/*
 * target_row — the row a menu's command is about: the one right-clicked, else
 * the one selected.
 *
 * Output:
 *   a program or a connection; nil for none.
 */
- (id)
target_row
{
    return _outline.clickedRow < 0 ? [self selected_row] : [_outline itemAtRow:_outline.clickedRow];
}

/*
 * row_activated: — a double-click on a program: show or hide its connections.
 *
 * Inputs:
 *   sender — the outline
 */
- (void)
row_activated:(id)sender
{
    id item = _outline.clickedRow < 0 ? nil : [_outline itemAtRow:_outline.clickedRow];

    if ([_outline isItemExpanded:item]) {
        [_outline.animator collapseItem:item];
    } else if (item != nil) {
        [_outline.animator expandItem:item];
    }
}

/*
 * copy: — Copy, and Copy Address in a row's menu.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
copy:(id)sender
{
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:((connection *)[self target_row]).address
                                      forType:NSPasteboardTypeString];
}

/*
 * run_pause — Pause or Resume.
 *
 * Inputs (as each of these):
 *   target — the controller
 *   sender — the item
 */
static void
run_pause(id target, id sender)
{
    connections_window *window = target;

    window->_paused = !window->_paused;
    if (window->_paused) {
        [window stop_reading];
    } else {
        [window start_reading];
    }
    [window show_status];
}

/*
 * run_clear — Remove Closed Connections.
 */
static void
run_clear(id target, id sender)
{
    connections_window *window = target;

    [window->_list drop_closed];
    [window refresh];
}

/*
 * run_expand — Expand All.
 */
static void
run_expand(id target, id sender)
{
    [((connections_window *)target)->_outline expandItem:nil expandChildren:YES];
}

/*
 * run_collapse — Collapse All.
 */
static void
run_collapse(id target, id sender)
{
    [((connections_window *)target)->_outline collapseItem:nil collapseChildren:YES];
}

/*
 * run_inspector — Hide Inspector or Show Inspector.
 */
static void
run_inspector(id target, id sender)
{
    connections_window *window = target;
    BOOL hide = !window->_inspector_item.collapsed;

    window->_inspector_item.animator.collapsed = hide;
    [NSUserDefaults.standardUserDefaults setBool:hide forKey:no_inspector_key];
}

/*
 * run_show_in_finder — Show Program in Finder.
 */
static void
run_show_in_finder(id target, id sender)
{
    id row = [target target_row];
    connection_program *program = [row isKindOfClass:connection.class] ? ((connection *)row).program : row;

    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:program.path] ]];
}

/*
 * run_find — Find…: to the search field.
 */
static void
run_find(id target, id sender)
{
    connections_window *window = target;

    [window.window makeFirstResponder:window->_search];
}

/*
 * pause_look — Pause, worded for what it will do.
 *
 * Inputs (as each of these):
 *   target — the controller
 *   item   — the item
 *   state  — its look
 *
 * Output:
 *   YES when it can run.
 */
static BOOL
pause_look(id target, id item, SharedCommandState *state)
{
    if (((connections_window *)target)->_paused) {
        shared_command_state_set(state, @"Resume", @"play.fill", NO);
    }
    return YES;
}

/*
 * inspector_look — Hide Inspector, the same.
 */
static BOOL
inspector_look(id target, id item, SharedCommandState *state)
{
    if (((connections_window *)target)->_inspector_item.collapsed) {
        shared_command_state_set(state, @"Show Inspector", nil, NO);
    }
    return YES;
}

/*
 * has_program — for Show Program in Finder.
 */
static BOOL
has_program(id target, id item, SharedCommandState *state)
{
    id row = [target target_row];
    connection_program *program = [row isKindOfClass:connection.class] ? ((connection *)row).program : row;

    return [program.path hasPrefix:@"/"];
}

static const shared_command_handler_t handlers[] = {
    { @"pause-connections", run_pause,          pause_look },
    { @"clear-closed",      run_clear,          NULL },
    { @"expand-all",        run_expand,         NULL },
    { @"collapse-all",      run_collapse,       NULL },
    { @"toggle-inspector",  run_inspector,      inspector_look },
    { @"show-in-finder",    run_show_in_finder, has_program },
    { @"find",              run_find,           NULL },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_command: — run the command an item stands for.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validateUserInterfaceItem: — whether an item's command can run now.
 *
 * Inputs:
 *   item — the item
 *
 * Output:
 *   YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (item.action == @selector(copy:)) {
        return [[self target_row] isKindOfClass:connection.class];
    }
    if (item.action == @selector(toggle_column:)) {
        return YES;
    }
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── The toolbar ───────────────────────────────────────────────────────── */

/*
 * toolbarAllowedItemIdentifiers:, toolbarDefaultItemIdentifiers: — the
 * toolbar is fixed: both are the same list.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's
 * item, or the search field.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the item's identifier
 *   inserted — whether it is for the toolbar itself
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    NSSearchToolbarItem *item;

    if (![ident isEqualToString:search_ident]) {
        return shared_command_toolbar_item(ident);
    }
    item = list_window_search_item(ident, self);
    _search = item.searchField;
    return item;
}

@end
