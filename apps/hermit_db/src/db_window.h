/*
 * db_window.h — the window under the menu bar item: the Database section
 * of Notes' and Tasks' old Settings, now in one place, for the shared
 * database and the Vault database alike.
 *
 * The plate says how a database is (health, the file, what it holds, its
 * size and digest), and the switch under it says which of the two.  Which
 * file the Vault database is, is chosen in Settings (settings_window.h).
 *
 * The rest is about both at once, whichever the plate shows: when and where
 * backups are made and each one's last, and who has each open or left
 * something behind.  The toolbar has the
 * commands; the backups' schedule is in Settings (settings_window.h).  The
 * window can be made wider; its height is its content's.  Main thread only.
 */

#import <Cocoa/Cocoa.h>

#include "service.h"

@interface cdb_window : NSWindowController

/*
 * init_with_service: — build the window, sized to its content, and fill
 * it from the service.
 *
 * Inputs:
 *   service — the daemon (borrowed; it outlives the window)
 *
 * Output: the controller.
 */
- (instancetype)init_with_service:(cdb_service *)service;

/*
 * refresh — every line from the service: the plate, the backup line, the
 * toolbar's state.  Called when the service says a fact
 * moved and whenever the window is shown.
 */
- (void)refresh;

/*
 * show_below: — place the window under a view in the menu bar (its right
 * edge on the view's), bring it to the front of every app and make it key,
 * and read the file's size and digest again.
 *
 * Inputs:
 *   anchor — the menu bar item's button; nil centres the window instead
 */
- (void)show_below:(NSView *)anchor;

/*
 * show_which: — turn the plate to one of the databases.
 *
 * Inputs:
 *   which — the database
 */
- (void)show_which:(cdb_which)which;

/*
 * restore_from_backup: — Restore…, for the database shown: choose a file (the open panel starts in
 * the backup folder), confirm in a tool panel, then hand it to the
 * service (cdb_service_restore).
 *
 * Inputs:
 *   sender — the button or menu item (unused)
 */
- (void)restore_from_backup:(id)sender;

@end
