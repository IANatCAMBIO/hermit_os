/*
 * app_prefs.h — the options and the task worked on, kept in the user
 * defaults.  Do Not Disturb and ticking are off until chosen, tasks on.
 */
#import <Foundation/Foundation.h>

/* Posted on the main thread when an option is set. */
extern NSString *const app_prefs_changed;

/*
 * app_prefs_do_not_disturb, app_prefs_ticking, app_prefs_tasks — whether a
 * running pomodoro turns Do Not Disturb on, whether it ticks, and whether
 * pomodoros are worked on tasks.
 *
 * Output:
 *   YES if so.
 */
BOOL app_prefs_do_not_disturb(void);
BOOL app_prefs_ticking(void);
BOOL app_prefs_tasks(void);

/*
 * app_prefs_set_do_not_disturb, app_prefs_set_ticking, app_prefs_set_tasks —
 * choose that.
 *
 * Inputs:
 *   on — the choice
 */
void app_prefs_set_do_not_disturb(BOOL on);
void app_prefs_set_ticking(BOOL on);
void app_prefs_set_tasks(BOOL on);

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
