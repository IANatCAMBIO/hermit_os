/*
 * shared_notice.m — notifications in macOS's Notification Center.
 */
#import "shared_notice.h"

#import <UserNotifications/UserNotifications.h>

/* The one category, of notifications with the button, and its action. */
static NSString *const button_ident = @"button";

/* Hears what is done with the notifications. */
@interface shared_notice_listener : NSObject <UNUserNotificationCenterDelegate>
@property (nonatomic, copy) void (^clicked)(NSString *ident, BOOL on_button);
@end

@implementation shared_notice_listener

/*
 * userNotificationCenter:willPresentNotification:withCompletionHandler: —
 * show it while the app is in front too.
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
 * — one was clicked, or its button.
 *
 * Inputs:
 *   center   — not used
 *   response — which
 *   done     — called when it is dealt with
 */
- (void)
userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response withCompletionHandler:(void (^)(void))done
{
    NSString *ident = response.notification.request.identifier;
    BOOL on_button = [response.actionIdentifier isEqualToString:button_ident];
    BOOL on_itself = [response.actionIdentifier isEqualToString:UNNotificationDefaultActionIdentifier];

    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.clicked != nil && (on_button || on_itself)) {
            self.clicked(ident, on_button);
        }
        done();
    });
}

@end

/*
 * notification_center — macOS's, which only a program in a bundle has.
 *
 * Output: the center, or nil.
 */
static UNUserNotificationCenter *
notification_center(void)
{
    return NSBundle.mainBundle.bundleIdentifier != nil ? UNUserNotificationCenter.currentNotificationCenter : nil;
}

/*
 * shared_notice_install — see shared_notice.h.
 */
void
shared_notice_install(NSString *button, void (^clicked)(NSString *ident, BOOL on_button))
{
    static shared_notice_listener *listener;        /* the center does not keep it */
    UNUserNotificationCenter *center = notification_center();

    listener = [[shared_notice_listener alloc] init];
    listener.clicked = clicked;
    center.delegate = listener;
    if (center != nil && button != nil) {
        UNNotificationAction *action = [UNNotificationAction actionWithIdentifier:button_ident title:button
                                                                          options:UNNotificationActionOptionNone];

        [center setNotificationCategories:[NSSet setWithObject:
            [UNNotificationCategory categoryWithIdentifier:button_ident actions:@[ action ] intentIdentifiers:@[]
                                                   options:UNNotificationCategoryOptionNone]]];
    }
}

/*
 * shared_notice_look — see shared_notice.h.
 */
void
shared_notice_look(void (^done)(shared_notice_permission permission))
{
    UNUserNotificationCenter *center = notification_center();

    if (center == nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            done(shared_notice_undecided);
        });
        return;
    }
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        BOOL shown = settings.alertSetting == UNNotificationSettingEnabled ||
                     settings.notificationCenterSetting == UNNotificationSettingEnabled;
        shared_notice_permission permission = settings.authorizationStatus == UNAuthorizationStatusNotDetermined
            ? shared_notice_undecided
            : settings.authorizationStatus == UNAuthorizationStatusAuthorized && shown ? shared_notice_allowed
                                                                                       : shared_notice_refused;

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
    UNUserNotificationCenter *center = notification_center();

    if (center == nil) {
        done(NO);
        return;
    }
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                          completionHandler:^(BOOL granted, NSError *error) {
        done(granted);
    }];
}

/*
 * shared_notice_ask — see shared_notice.h.
 */
void
shared_notice_ask(void (^done)(void))
{
    request_leave(^(BOOL granted) {
        if (done != nil) {
            dispatch_async(dispatch_get_main_queue(), done);
        }
    });
}

/*
 * shared_notice_show — see shared_notice.h.
 */
void
shared_notice_show(NSString *ident, NSString *title, NSString *text, BOOL sound, void (^done)(BOOL taken))
{
    void (^tell)(BOOL) = ^(BOOL taken) {
        if (done != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                done(taken);
            });
        }
    };

    request_leave(^(BOOL granted) {
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];

        if (!granted) {
            tell(NO);
            return;
        }
        content.title = title;
        content.body = text;
        content.sound = sound ? UNNotificationSound.defaultSound : nil;
        content.categoryIdentifier = button_ident;      /* not a category, without a button: ignored */
        [notification_center() addNotificationRequest:
            [UNNotificationRequest requestWithIdentifier:ident ?: NSUUID.UUID.UUIDString content:content trigger:nil]
                                withCompletionHandler:^(NSError *error) {
            tell(error == nil);
        }];
    });
}
