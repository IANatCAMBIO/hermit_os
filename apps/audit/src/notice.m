/*
 * notice.m — Audit's notifications.
 */
#import "notice.h"

#import <UserNotifications/UserNotifications.h>

/* Hears what is done with the notifications. */
@interface notice_listener : NSObject <UNUserNotificationCenterDelegate>
@property (nonatomic, copy) void (^open)(void);
@end

@implementation notice_listener

/*
 * userNotificationCenter:willPresentNotification:withCompletionHandler: —
 * show it while Audit is the front app too.
 *
 * Inputs:
 *   center       — not used
 *   notification — not used
 *   show         — called with how to show it
 */
- (void)
userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification
withCompletionHandler:(void (^)(UNNotificationPresentationOptions))show
{
    show(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList);
}

/*
 * userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:
 * — one was clicked.
 *
 * Inputs:
 *   center   — not used
 *   response — not used
 *   done     — called when it is dealt with
 */
- (void)
userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response withCompletionHandler:(void (^)(void))done
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.open();
        done();
    });
}

@end

/*
 * notification_center — macOS's, which only a program in a bundle has.
 *
 * Output: the center, or nil (a test).
 */
static UNUserNotificationCenter *
notification_center(void)
{
    return NSBundle.mainBundle.bundleIdentifier != nil ? UNUserNotificationCenter.currentNotificationCenter : nil;
}

/*
 * notice_install — see notice.h.
 */
void
notice_install(void (^open)(void))
{
    static notice_listener *listener;       /* the center does not keep it */

    listener = [[notice_listener alloc] init];
    listener.open = open;
    notification_center().delegate = listener;
}

/*
 * notice_look — see notice.h.
 */
void
notice_look(void (^done)(notice_permission permission))
{
    UNUserNotificationCenter *center = notification_center();

    if (center == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            done(notice_undecided);
        });
        return;
    }
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        BOOL shown = settings.alertSetting == UNNotificationSettingEnabled ||
                     settings.notificationCenterSetting == UNNotificationSettingEnabled;
        notice_permission permission = settings.authorizationStatus == UNAuthorizationStatusNotDetermined
            ? notice_undecided
            : settings.authorizationStatus == UNAuthorizationStatusAuthorized && shown ? notice_allowed : notice_refused;

        dispatch_async(dispatch_get_main_queue(), ^{
            done(permission);
        });
    }];
}

/*
 * request_leave — ask macOS for leave to notify; it asks the user only once.
 *
 * Inputs:
 *   done — called, on any thread, with whether there is leave
 */
static void
request_leave(void (^done)(BOOL granted))
{
    [notification_center() requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                                         completionHandler:^(BOOL granted, NSError *error) {
        done(granted);
    }];
}

/*
 * notice_ask — see notice.h.
 */
void
notice_ask(void (^done)(void))
{
    request_leave(^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), done);
    });
}

/*
 * notice_show — see notice.h.
 */
void
notice_show(NSString *title, NSString *text)
{
    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];

    content.title = title;
    content.body = text;
    content.sound = UNNotificationSound.defaultSound;
    request_leave(^(BOOL granted) {
        if (granted) {
            [notification_center() addNotificationRequest:
                [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil]
                                    withCompletionHandler:nil];
        }
    });
}
