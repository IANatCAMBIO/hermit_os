/*
 * notice.h — Audit's notifications.
 */
#import <Foundation/Foundation.h>

/*
 * notice_install — be told when one is clicked.  Once, at launch.
 *
 * Inputs:
 *   open — called on the main thread for a click
 */
void notice_install(void (^open)(void));

/* Whether macOS shows Audit's notifications. */
typedef NS_ENUM(NSInteger, notice_permission) {
    notice_undecided,           /* the user was not asked yet */
    notice_refused,
    notice_allowed,
};

/*
 * notice_look — find out whether they are shown.  Asks nobody.
 *
 * Inputs:
 *   done — called on the main thread with the answer
 */
void notice_look(void (^done)(notice_permission permission));

/*
 * notice_ask — have macOS ask the user, if it has not yet.
 *
 * Inputs:
 *   done — called on the main thread once there is an answer
 */
void notice_ask(void (^done)(void));

/*
 * notice_show — show one.  macOS asks the user for leave the first time.
 *
 * Inputs:
 *   title — the headline
 *   text  — the rest
 */
void notice_show(NSString *title, NSString *text);
