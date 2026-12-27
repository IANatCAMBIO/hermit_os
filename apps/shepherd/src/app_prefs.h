/*
 * app_prefs.h — what Shepherd remembers, in the user defaults.
 */
#import <Foundation/Foundation.h>

extern NSString *const pref_sidebar_width;  /* integer: points */

/*
 * app_prefs_register — the defaults, once at launch.
 */
void app_prefs_register(void);

/*
 * app_prefs_data_path — a path in Shepherd's own folder, under
 * ~/Library/Application Support/Hermit OS.
 *
 * Inputs:
 *   name — the file's or folder's name there
 *
 * Output: its path; it may not exist yet.
 */
NSString *app_prefs_data_path(NSString *name);

/*
 * app_prefs_backup_dir — the folder backups are kept in: the one chosen in
 * Settings, else the one in Shepherd's own folder.
 *
 * Output: its path; it may not exist yet.
 */
NSString *app_prefs_backup_dir(void);

/*
 * app_prefs_set_backup_dir — choose that folder.  The archives in the old one
 * stay there.
 *
 * Inputs:
 *   dir — the folder, or nil for Shepherd's own
 */
void app_prefs_set_backup_dir(NSString *dir);

/* Posted on the main thread when it is chosen. */
extern NSString *const backup_dir_changed;

/*
 * app_prefs_menu_bar_icon — what the menu bar shows.
 *
 * Output: YES for Shepherd's icon, NO for the tokens used today.
 */
BOOL app_prefs_menu_bar_icon(void);

/*
 * app_prefs_set_menu_bar_icon — choose that.
 *
 * Inputs:
 *   icon — app_prefs_menu_bar_icon's
 */
void app_prefs_set_menu_bar_icon(BOOL icon);

/* Posted on the main thread when it is chosen. */
extern NSString *const menu_bar_changed;

/*
 * app_prefs_chart_days — how many days the graph of the tokens used shows.
 *
 * Output: the number last chosen, else 7.
 */
NSInteger app_prefs_chart_days(void);

/*
 * app_prefs_set_chart_days — choose that.
 *
 * Inputs:
 *   days — how many, > 0
 */
void app_prefs_set_chart_days(NSInteger days);
