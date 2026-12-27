/*
 * window_parts.h — what Sparrow's two list windows, the connections and the
 * rules, have in common: the window itself, the status bar, the search field
 * and the cells.
 */
#import <Cocoa/Cocoa.h>

/*
 * list_window_set_up — give a window its title, its toolbar (icons only,
 * fixed) and the frame it had last.  Call it before the content is built.
 *
 * Inputs:
 *   window   — the window
 *   title    — its title, which follows the app's name
 *   ident    — names its toolbar and its saved frame
 *   delegate — the window's and the toolbar's
 */
void list_window_set_up(NSWindow *window, NSString *title, NSString *ident,
                        id<NSWindowDelegate, NSToolbarDelegate> delegate);

/*
 * list_window_fill — put the panes in a window, and a status bar under them.
 *
 * Inputs:
 *   window  — the window
 *   panes   — the split view
 *   status  — receives the bar's left label
 *   message — receives its right one
 */
void list_window_fill(NSWindow *window, NSView *panes, NSTextField *__strong *status,
                      NSTextField *__strong *message);

/*
 * list_window_search_item — the toolbar's search field.
 *
 * Inputs:
 *   ident    — the item's identifier
 *   delegate — the field's
 *
 * Output:
 *   the item.
 */
NSSearchToolbarItem *list_window_search_item(NSToolbarItemIdentifier ident, id<NSSearchFieldDelegate> delegate);

/*
 * list_cell — a table's cell: one line of text, after an icon if wanted.
 *
 * Inputs:
 *   table    — the table; a cell it has no more use for is taken again
 *   ident    — the cell's identifier, a column's
 *   has_icon — whether it has an image view
 *
 * Output:
 *   the cell, to be filled.
 */
NSTableCellView *list_cell(NSTableView *table, NSString *ident, BOOL has_icon);
