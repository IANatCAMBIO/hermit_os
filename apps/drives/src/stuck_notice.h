/*
 * stuck_notice.h — the notification that a mount has stopped answering, with
 * a Remount button.
 */
#import "mounts.h"

/*
 * stuck_notice_install — take the notifications' answers.  Once, at launch,
 * so that one answered while Drives was not running is heard.
 *
 * Inputs:
 *   remount — called on the main thread with the mount's identifier when its
 *             Remount is clicked
 *   open    — called when the notification itself is
 */
void stuck_notice_install(void (^remount)(NSString *ident), void (^open)(void));

/*
 * stuck_notice_show — tell the user, who is asked the first time whether
 * Drives may.
 *
 * Inputs:
 *   mount — the mount
 */
void stuck_notice_show(mount_record *mount);
