/*
 * app_prefs.h — what AppCleaner remembers, in the user defaults.
 */
#import <Foundation/Foundation.h>

extern NSString *const pref_list_mode;     /* BOOL: the list, not the dropzone            */
extern NSString *const pref_sensitivity;   /* integer: SCAN_SENSITIVITY_*                 */
extern NSString *const pref_ask_claude;    /* BOOL: Claude Code reviews orphan scans      */
extern NSString *const pref_leave_stub;    /* BOOL: the review panel's last "Leave a stub .app" */
extern NSString *const pref_review_width;  /* the two review panels' widths, kept apart:  */
extern NSString *const pref_orphan_width;  /* one that suits an app's files is cramped for a disk's worth */

/*
 * app_prefs_register — the defaults, once at launch.
 */
void app_prefs_register(void);

/*
 * app_prefs_sensitivity — the match sensitivity to scan with.
 *
 * Output:
 *   a SCAN_SENSITIVITY_* value, the default if what is stored is not one.
 */
int app_prefs_sensitivity(void);
