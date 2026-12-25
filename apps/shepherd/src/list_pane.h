/*
 * list_pane.h — what the window's four lists have in common: a table of
 * records with sortable columns, a search, a menu, and rows that stay
 * selected as the list is read again.  Each list is a subclass that says
 * what its columns show.
 *
 * A record is an object with a row_id (an NSString) that is its own.
 */
#import <Cocoa/Cocoa.h>

/* One column. */
typedef struct {
    NSString * __unsafe_unretained ident;
    NSString * __unsafe_unretained title;
    NSString * __unsafe_unretained sort_key;    /* the record's property to sort by      */
    CGFloat min_w;
    BOOL ascending;                             /* the first click on the header sorts so */
    BOOL fills;                                 /* takes the room the others leave: one   */
    BOOL right;                                 /* numbers                                */
} list_column;

@interface list_pane : NSObject <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>

/* The pane's view, to place in the window. */
@property (nonatomic, readonly) NSView *view;

@property (nonatomic, readonly) NSTableView *table;

/* The records, as last given, and those of them shown, in order. */
@property (nonatomic, readonly, copy) NSArray *all_rows;
@property (nonatomic, readonly, copy) NSArray *rows;

/* The records selected; empty for none. */
@property (nonatomic, readonly) NSArray *selected;

/* Only rows with each of these words somewhere in them are shown. */
@property (nonatomic, copy) NSString *search;

/* Called on a double-click or Return with rows selected. */
@property (nonatomic, copy) void (^activated)(void);

/* Called when other rows are selected. */
@property (nonatomic, copy) void (^selection_changed)(void);

/*
 * init_with_columns:count:sorted_by:menu: — the pane, empty.
 *
 * Inputs:
 *   columns — the columns, left to right (static storage)
 *   count   — how many
 *   ident   — the column the list is sorted by at first
 *   menu    — the commands of a row's menu (shared_command_add_items)
 *
 * Output: the pane.
 */
- (instancetype)init_with_columns:(const list_column *)columns count:(size_t)count
                        sorted_by:(NSString *)ident menu:(NSArray<NSString *> *)menu;

/*
 * show_rows: — replace the records.  Nothing is redrawn if they look the same.
 *
 * Inputs:
 *   rows — the records
 */
- (void)show_rows:(NSArray *)rows;

/*
 * reshow — filter, sort and draw the records again: something about them or
 * about which are wanted has changed.
 */
- (void)reshow;

/* ── For a subclass ─────────────────────────────────────────────────────── */

/*
 * text_for:column: — what a cell shows.  To be overridden.
 *
 * Inputs:
 *   row   — the record
 *   ident — the column
 *
 * Output: the text; @"" for none.
 */
- (NSString *)text_for:(id)row column:(NSString *)ident;

/*
 * tip_for:column: — a cell's hover text; its own text unless overridden.
 *
 * Inputs:
 *   row, ident — text_for:column:'s
 *
 * Output: the text.
 */
- (NSString *)tip_for:(id)row column:(NSString *)ident;

/*
 * colour_for:column: — the colour of a cell's text; labelColor unless
 * overridden.
 *
 * Inputs:
 *   row, ident — text_for:column:'s
 *
 * Output: the colour, a dynamic one.
 */
- (NSColor *)colour_for:(id)row column:(NSString *)ident;

/*
 * wants: — whether a record belongs in the list now, the search aside; YES
 * unless overridden.
 *
 * Inputs:
 *   row — the record
 *
 * Output: YES to show it.
 */
- (BOOL)wants:(id)row;

@end

/*
 * list_count_text — a count of things, for a status bar.
 *
 * Inputs:
 *   count — how many
 *   noun  — one of them: @"session"
 *
 * Output: e.g. "1 session", "152 sessions".
 */
NSString *list_count_text(NSUInteger count, NSString *noun);

/*
 * list_token_text — a number of tokens, short.
 *
 * Inputs:
 *   tokens — the number
 *
 * Output: e.g. "950", "1k", "1.5k", "1.2M".
 */
NSString *list_token_text(int64_t tokens);
