/*
 * settings_window.h — Settings: the backups' schedule and folder, one set
 * for both databases, and whether the app starts at login.  The schedule is
 * kept in the shared database's shared_settings, where the backups read it,
 * so the controls are off while that database is closed.  Main thread only.
 */

#import "shared_settings.h"

#include "service.h"

@interface cdb_settings_window : shared_settings_window

/*
 * init_with_service: — build the window, hidden.
 *
 * Inputs:
 *   service — the daemon (borrowed; it outlives the window)
 *
 * Output: the controller.
 */
- (instancetype)init_with_service:(cdb_service *)service;

/*
 * refresh — bring every control up to date with the service.  Called when
 * the service says a fact moved.
 */
- (void)refresh;

@end
