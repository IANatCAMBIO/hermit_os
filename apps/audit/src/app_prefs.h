/*
 * app_prefs.h — what Audit remembers, in the user defaults.
 */
#import <Foundation/Foundation.h>

/*
 * app_prefs_register — the defaults, once at launch.
 */
void app_prefs_register(void);

/*
 * app_prefs_notify — whether to notify the user of changes and events.
 *
 * Output: YES unless switched off.
 */
BOOL app_prefs_notify(void);

/*
 * app_prefs_set_notify — choose that.
 *
 * Inputs:
 *   notify — app_prefs_notify's
 */
void app_prefs_set_notify(BOOL notify);
