/*
 * list_pane.m — what the window's four lists have in common.
 */
#import "list_pane.h"

#import "shared_commands.h"
#import "shared_ui.h"

#include "look.h"

@implementation list_pane {
    const list_column *_columns;
    size_t _column_count;
    SharedTable *_table;
    NSScrollView *_scroll;
    NSString *_drawn;       /* everything the table showed when it was last filled */
}

/*
 * init_with_columns:count:sorted_by:menu: — see list_pane.h.
 */
- (instancetype)
init_with_columns:(const list_column *)columns count:(size_t)count sorted_by:(NSString *)ident
menu:(NSArray<NSString *> *)menu
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _columns = columns;
    _column_count = count;
    _all_rows = @[];
    _rows = @[];
    _search = @"";
    _table = [[SharedTable alloc] initWithFrame:NSZeroRect];
    _table.rowHeight = look_row_h;
    _table.style = NSTableViewStyleFullWidth;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    _table.allowsMultipleSelection = YES;
    for (size_t i = 0; i < count; i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:columns[i].ident];

        column.title = columns[i].title;
        column.minWidth = columns[i].min_w;
        column.resizingMask = columns[i].fills ? NSTableColumnAutoresizingMask : NSTableColumnUserResizingMask;
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:columns[i].sort_key
                                                                       ascending:columns[i].ascending];
        column.headerCell.alignment = columns[i].right ? NSTextAlignmentRight : NSTextAlignmentLeft;
        [_table addTableColumn:column];
        if ([columns[i].ident isEqualToString:ident]) {
            _table.sortDescriptors = @[ column.sortDescriptorPrototype ];
        }
    }
    _table.menu = [[NSMenu alloc] initWithTitle:@""];
    _table.menu.delegate = self;
    shared_command_add_items(_table.menu, menu);
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(row_activated:);
    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.documentView = _table;
    _scroll.hasVerticalScroller = YES;
    _scroll.hasHorizontalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    return self;
}

/*
 * view — see list_pane.h.
 */
- (NSView *)
view
{
    return _scroll;
}

/*
 * table — see list_pane.h.
 */
- (NSTableView *)
table
{
    return _table;
}

/*
 * selected — see list_pane.h.
 */
- (NSArray *)
selected
{
    return [_rows objectsAtIndexes:_table.selectedRowIndexes];
}

/*
 * setSearch: — see list_pane.h.
 */
- (void)
setSearch:(NSString *)search
{
    _search = [search copy];
    [self reshow];
}

/*
 * show_rows: — see list_pane.h.
 */
- (void)
show_rows:(NSArray *)rows
{
    _all_rows = [rows copy];
    [self reshow];
}

/*
 * row_text: — everything a record's row shows.
 *
 * Inputs:
 *   row — the record
 *
 * Output: the cells' texts, a tab after each.
 */
- (NSString *)
row_text:(id)row
{
    NSMutableString *text = [NSMutableString string];

    for (size_t i = 0; i < _column_count; i++) {
        [text appendFormat:@"%@\t", [self text_for:row column:_columns[i].ident]];
    }
    return text;
}

/*
 * reshow — see list_pane.h.
 */
- (void)
reshow
{
    NSMutableArray *shown = [NSMutableArray array];
    NSMutableString *drawn = [NSMutableString string];
    NSArray<NSString *> *words = [_search componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    /* Rows that compare equal keep one order from one read to the next. */
    NSArray *order = [_table.sortDescriptors arrayByAddingObject:
        [NSSortDescriptor sortDescriptorWithKey:@"row_id" ascending:YES]];

    for (id row in _all_rows) {
        NSString *text = [self row_text:row];
        BOOL wanted = [self wants:row];

        for (NSString *word in words) {
            wanted = wanted && (word.length == 0 || [text localizedCaseInsensitiveContainsString:word]);
        }
        if (wanted) {
            [shown addObject:row];
        }
    }
    [shown sortUsingDescriptors:order];
    for (id row in shown) {
        [drawn appendFormat:@"%@%@\n", [self row_text:row], [row valueForKey:@"row_id"]];
    }

    NSArray *before = [_rows valueForKey:@"row_id"];

    _rows = shown;
    if ([drawn isEqualToString:_drawn]) {
        return;
    }
    _drawn = drawn;
    shared_ui_reload_keeping_selection(_table, before, [shown valueForKey:@"row_id"]);

    __weak list_pane *weak_self = self;

    shared_ui_fit_columns(_table, NO, ^NSString *(NSTableColumn *column, NSInteger row) {
        list_pane *pane = weak_self;

        return row < (NSInteger)pane.rows.count ? [pane text_for:pane.rows[(NSUInteger)row] column:column.identifier]
                                                : @"";
    });
}

/*
 * row_activated: — a double-click on a row, or Return.
 *
 * Inputs:
 *   sender — the table
 */
- (void)
row_activated:(SharedTable *)sender
{
    if (shared_ui_activated_rows(sender).count > 0 && self.activated != nil) {
        self.activated();
    }
}

/* ── The table ──────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — how many records are shown.
 *
 * Inputs:
 *   table — the table
 *
 * Output: the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)_rows.count;
}

/*
 * tableView:sortDescriptorsDidChange: — a click on a header.
 *
 * Inputs:
 *   table — the table
 *   old   — the order before
 */
- (void)
tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old
{
    [self reshow];
}

/*
 * tableViewSelectionDidChange: — other rows are selected.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    if (self.selection_changed != nil) {
        self.selection_changed();
    }
}

/*
 * menuNeedsUpdate: — a right-click on a row that is not selected selects it:
 * the menu's commands are about the selection.
 *
 * Inputs:
 *   menu — the rows' menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    NSInteger row = _table.clickedRow;

    if (row >= 0 && ![_table isRowSelected:row]) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    }
}

/*
 * tableView:viewForTableColumn:row: — a cell: a line of text, centred in the
 * row's height.
 *
 * Inputs:
 *   table  — the table
 *   column — the column
 *   index  — the row
 *
 * Output: the cell.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index
{
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:nil];
    id row = _rows[(NSUInteger)index];

    if (cell == nil) {
        NSTextField *label = [NSTextField labelWithString:@""];

        label.font = [NSFont systemFontOfSize:shared_look_ui_font];
        label.alignment = column.headerCell.alignment;
        label.lineBreakMode = NSLineBreakByTruncatingTail;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = column.identifier;
        cell.textField = label;
        [cell addSubview:label];
        [NSLayoutConstraint activateConstraints:@[
            [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:shared_look_cell_pad_h],
            [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-shared_look_cell_pad_h],
            [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    cell.textField.stringValue = [self text_for:row column:column.identifier];
    cell.textField.textColor = [self colour_for:row column:column.identifier];
    cell.toolTip = [self tip_for:row column:column.identifier];
    return cell;
}

/* ── What a subclass overrides ──────────────────────────────────────────── */

/*
 * text_for:column: — see list_pane.h.
 */
- (NSString *)
text_for:(id)row column:(NSString *)ident
{
    return @"";
}

/*
 * tip_for:column: — see list_pane.h.
 */
- (NSString *)
tip_for:(id)row column:(NSString *)ident
{
    return [self text_for:row column:ident];
}

/*
 * colour_for:column: — see list_pane.h.
 */
- (NSColor *)
colour_for:(id)row column:(NSString *)ident
{
    return NSColor.labelColor;
}

/*
 * wants: — see list_pane.h.
 */
- (BOOL)
wants:(id)row
{
    return YES;
}

@end

/*
 * list_count_text — see list_pane.h.
 */
NSString *
list_count_text(NSUInteger count, NSString *noun)
{
    return [NSString stringWithFormat:@"%lu %@%@", (unsigned long)count, noun, count == 1 ? @"" : @"s"];
}

/*
 * list_token_text — see list_pane.h.
 */
NSString *
list_token_text(int64_t tokens)
{
    static const struct {
        double size;
        const char *letter;
    } units[] = { { 1e9, "B" }, { 1e6, "M" }, { 1e3, "k" } };

    for (size_t i = 0; i < sizeof(units) / sizeof(units[0]); i++) {
        /* A little less than a unit would round up to "1000k". */
        if (tokens >= units[i].size * 0.99995 && tokens >= 1000) {
            int64_t tenths = llround((double)tokens / units[i].size * 10);

            return tenths % 10 == 0 ? [NSString stringWithFormat:@"%lld%s", tenths / 10, units[i].letter]
                                    : [NSString stringWithFormat:@"%lld.%lld%s", tenths / 10, tenths % 10,
                                                                 units[i].letter];
        }
    }
    return [NSString stringWithFormat:@"%lld", tokens];
}
