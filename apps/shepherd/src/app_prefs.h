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
 * app_prefs_backup_dir — the folder backups are kept in: the one chosen in
 * Settings, else Shepherd's own under ~/Library/Application Support/Hermit OS.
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
