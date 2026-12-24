/*
 * rule_sidebar.m — see rule_sidebar.h.
 */
#import "rule_sidebar.h"

#import "rule_list.h"
#import "shared_sidebar.h"
#import "shared_ui.h"

/* The rows, top to bottom. */
static const struct {
    NSInteger kind;
    NSString *__unsafe_unretained label;
} rows[] = {
    { RULE_TYPE_ALL,      @"All Rules" },
    { RULE_TYPE_RECENT,   @"Last 24 Hours" },
    { RULE_TYPE_USER,     @"Made by You" },
    { RULE_TYPE_PASSIVE,  @"Passive Mode" },
    { RULE_TYPE_BASELINE, @"Already Installed" },
    { RULE_TYPE_APPLE,    @"Apple Programs" },
    { RULE_TYPE_DEFAULT,  @"Needed by macOS" },
};
static const NSInteger row_count = sizeof(rows) / sizeof(rows[0]);

@interface rule_sidebar () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation rule_sidebar {
    SharedTable *_table;
    NSArray<NSNumber *> *_counts;   /* one per row; empty before the first count */
}

/*
 * init — see rule_sidebar.h.
 */
- (instancetype)
init
{
    NSView *host;

    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }
    _kind = RULE_TYPE_ALL;
    _counts = @[];
    _table = [[SharedTable alloc] initWithFrame:NSZeroRect];
    _table.dataSource = self;
    _table.delegate = self;
    host = shared_sidebar_host(_table);
    [self addSubview:host];
    shared_ui_pin_edges(host, self);
    [_table reloadData];
    [self choose_kind:RULE_TYPE_ALL];
    return self;
}

/*
 * count_rules: — see rule_sidebar.h.
 */
- (void)
count_rules:(NSArray<Rule *> *)rules
{
    NSMutableArray<NSNumber *> *counts = [NSMutableArray array];

    for (NSInteger i = 0; i < row_count; i++) {
        [counts addObject:@(rule_list_of_kind(rules, rows[i].kind).count)];
    }
    if ([counts isEqualToArray:_counts]) {
        return;
    }
    _counts = counts;
    [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)row_count)]
                      columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

/*
 * choose_kind: — see rule_sidebar.h.
 */
- (void)
choose_kind:(NSInteger)kind
{
    for (NSInteger i = 0; i < row_count; i++) {
        if (rows[i].kind == kind) {
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)i] byExtendingSelection:NO];
        }
    }
}

/*
 * numberOfRowsInTableView: — a row per kind.
 *
 * Inputs:
 *   table — the table
 *
 * Output:
 *   how many.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return row_count;
}

/*
 * tableView:viewForTableColumn:row: — a kind and its count.
 *
 * Inputs:
 *   table  — the table
 *   column — its one column
 *   row    — the row
 *
 * Output:
 *   the cell.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return shared_sidebar_cell(table, rows[row].label, NO, _counts.count > 0 ? _counts[(NSUInteger)row] : nil, NO);
}

/*
 * tableViewSelectionDidChange: — another kind was chosen.
 *
 * Inputs:
 *   notification — the table's
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)notification
{
    if (_table.selectedRow < 0 || rows[_table.selectedRow].kind == _kind) {
        return;
    }
    _kind = rows[_table.selectedRow].kind;
    if (_kind_chosen != nil) {
        _kind_chosen();
    }
}

@end
