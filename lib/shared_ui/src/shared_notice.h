/*
 * shared_notice.h — notifications in macOS's Notification Center (Audit,
 * Drives, Tasks).  A program outside a bundle, such as a test, has no
 * Notification Center: there they are shown to nobody.
 */
#import <Foundation/Foundation.h>

/*
 * shared_notice_install — show the notifications while the app is in front
 * too, and be told of clicks.  Once, at launch, so that one clicked while the
 * app was not running is heard.
 *
 * Inputs:
 *   button  — the title of the button each of them has; nil for none
 *   clicked — called on the main thread with the notification's ident, and
 *             whether its button was clicked rather than itself; nil if macOS
 *             bringing the app to the front is enough
 */
void shared_notice_install(NSString *button, void (^clicked)(NSString *ident, BOOL on_button));

/* Whether macOS shows the app's notifications. */
typedef NS_ENUM(NSInteger, shared_notice_permission) {
    shared_notice_undecided,    /* the user was not asked yet */
    shared_notice_refused,
    shared_notice_allowed,
};

/*
 * shared_notice_look — find out whether they are shown.  Asks nobody.
 *
 * Inputs:
 *   done — called on the main thread with the answer
 */
void shared_notice_look(void (^done)(shared_notice_permission permission));

/*
 * shared_notice_ask — have macOS ask the user, if it has not yet.
 *
 * Inputs:
 *   done — called on the main thread once there is an answer; may be nil
 */
void shared_notice_ask(void (^done)(void));

/*
 * shared_notice_show — show one.  macOS asks the user for leave the first
 * time.
 *
 * Inputs:
 *   ident — what clicked is given; one still shown with the same is replaced.
 *           nil for one of its own
 *   title — the headline
 *   text  — the rest
 *   sound — whether macOS plays its sound
 *   done  — called on the main thread with whether macOS took it; may be nil
 */
void shared_notice_show(NSString *ident, NSString *title, NSString *text, BOOL sound, void (^done)(BOOL taken));
