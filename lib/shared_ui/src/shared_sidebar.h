/*
 * shared_sidebar.h — what the two library windows' sidebars have in common:
 * the list on the sidebar material, a row's cell (label, count, star), and
 * the questions asked about a tag.  The rows, what selecting one does and
 * the menus are each app's.
 */

#import <Cocoa/Cocoa.h>

/*
 * shared_sidebar_host — make a table a sidebar's: one column, source-list
 * rows, no header, always one row selected; and put it in a scroll view over
 * the sidebar material.
 *
 * Inputs:
 *   table — the table (a shared_ui SharedTable or a subclass), with its data
 *           source and delegate
 *
 * Output: the view to place in the window.
 */
NSView *shared_sidebar_host(NSTableView *table);

/*
 * shared_sidebar_cell — a row's cell: its label, at the right its count, and
 * past that a star for a favorite.  To VoiceOver the row is one text: the
 * bare name, the count and "favorite".
 *
 * Inputs:
 *   table    — the sidebar's table
 *   label    — the row's label (shared_ui_tag_label)
 *   header   — YES for a heading over the rows below it: small, bold, grey
 *   count    — the count, or nil for none
 *   favorite — whether to show the star
 *
 * Output: the cell.
 */
NSTableCellView *shared_sidebar_cell(NSTableView *table, NSString *label, BOOL header, NSNumber *count, BOOL favorite);

/*
 * shared_sidebar_label_width — the width a cell's content needs, for a
 * sidebar that fits its rows.
 *
 * Inputs:
 *   label, header, count — shared_sidebar_cell's
 *
 * Output: the width in points, the cell's own margins and the star's place
 *         included.
 */
CGFloat shared_sidebar_label_width(NSString *label, BOOL header, NSNumber *count);

/*
 * shared_tag_panel_show — the Edit Tag panel: the name, which is fixed, an
 * emoji (a slot of one character that opens the picker) and whether the tag
 * is in the Favorites bar.
 *
 * Inputs:
 *   window   — the window to show it over
 *   name     — the tag's name
 *   emoji    — its emoji, @"" for none
 *   favorite — whether it is a favorite
 *   save     — called on OK with the emoji, trimmed, and the choice; returns
 *              nil when done, or what went wrong, which the panel then shows
 */
void shared_tag_panel_show(NSWindow *window, NSString *name, NSString *emoji, BOOL favorite,
                           NSString *(^save)(NSString *emoji, BOOL favorite));

/*
 * shared_tag_confirm_clear — ask before a tag is taken off everything an app
 * keeps.
 *
 * Inputs:
 *   window — the window to ask over
 *   name   — the tag's name
 *   count  — how many carry it in this app
 *   ours   — what this app keeps, one of them: @"note"
 *   theirs — the other app's: @"task"
 *   done   — called with the answer
 */
void shared_tag_confirm_clear(NSWindow *window, NSString *name, NSUInteger count, NSString *ours, NSString *theirs,
                              void (^done)(BOOL confirmed));
