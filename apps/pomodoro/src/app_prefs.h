/*
 * app_prefs.h — the two options, kept in the user defaults.  Both are off
 * until chosen.
 */
#import <Foundation/Foundation.h>

/* Posted on the main thread when either is set. */
extern NSString *const app_prefs_changed;

/*
 * app_prefs_do_not_disturb, app_prefs_ticking — whether a running pomodoro
 * turns Do Not Disturb on, and whether it ticks.
 *
 * Output:
 *   YES if so.
 */
BOOL app_prefs_do_not_disturb(void);
BOOL app_prefs_ticking(void);

/*
 * app_prefs_set_do_not_disturb, app_prefs_set_ticking — choose that.
 *
 * Inputs:
 *   on — the choice
 */
void app_prefs_set_do_not_disturb(BOOL on);
void app_prefs_set_ticking(BOOL on);
