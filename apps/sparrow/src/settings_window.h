/*
 * settings_window.h — Settings: what is allowed without asking, the modes,
 * the lists, the profiles, and the app itself.  All but starting at login and
 * the list of known threats belong to the profile in use and are kept by the extension, so they can be
 * changed only while the firewall is on.
 */
#import "firewall.h"
#import "shared_settings.h"
#import "threat_list.h"

@interface settings_window : shared_settings_window

/*
 * init_with_firewall:threats:uninstall: — the window, hidden.
 *
 * Inputs:
 *   firewall  — whose settings
 *   threats   — the list of known threats
 *   uninstall — run by the Uninstall button
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_firewall:(firewall *)firewall threats:(threat_list *)threats
                         uninstall:(dispatch_block_t)uninstall;

@end
