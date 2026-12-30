/*
 * app_prefs.h — the two options, both off until chosen, and the task worked
 * on, kept in the user defaults.
 */
#import <Foundation/Foundation.h>

/* Posted on the main thread when either option is set. */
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

/*
 * app_prefs_task — the task worked on, by its row in the shared database.
 *
 * Output:
 *   the row; 0 for none.
 */
int64_t app_prefs_task(void);

/*
 * app_prefs_set_task — remember it.
 *
 * Inputs:
 *   ident — the row, or 0
 */
void app_prefs_set_task(int64_t ident);
