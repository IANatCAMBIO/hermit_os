/*
 * stuck_notice.m — the notification that a mount has stopped answering.
 */
#import "stuck_notice.h"

#import <UserNotifications/UserNotifications.h>

static NSString *const category = @"stuck";
static NSString *const remount_action = @"remount";

/* Hears what is done with the notifications. */
@interface notice_listener : NSObject <UNUserNotificationCenterDelegate>
@property (nonatomic, copy) void (^remount)(NSString *ident);
@property (nonatomic, copy) void (^open)(void);
@end

@implementation notice_listener

/*
 * userNotificationCenter:willPresentNotification:withCompletionHandler: —
 * show it while Drives is the front app too.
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
 * — the notification was clicked, or its button.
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
    NSString *ident = response.notification.request.identifier, *action = response.actionIdentifier;

    dispatch_async(dispatch_get_main_queue(), ^{
        if ([action isEqualToString:remount_action]) {
            self.remount(ident);
        } else if ([action isEqualToString:UNNotificationDefaultActionIdentifier]) {
            self.open();
        }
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
 * stuck_notice_install — see stuck_notice.h.
 */
void
stuck_notice_install(void (^remount)(NSString *ident), void (^open)(void))
{
    static notice_listener *listener;       /* the center does not keep it */
    UNUserNotificationCenter *center = notification_center();
    UNNotificationAction *action = [UNNotificationAction actionWithIdentifier:remount_action title:@"Remount"
                                                                      options:UNNotificationActionOptionNone];

    listener = [[notice_listener alloc] init];
    listener.remount = remount;
    listener.open = open;
    center.delegate = listener;
    if (center != nil) {
        [center setNotificationCategories:[NSSet setWithObject:
            [UNNotificationCategory categoryWithIdentifier:category actions:@[ action ] intentIdentifiers:@[]
                                                   options:UNNotificationCategoryOptionNone]]];
    }
}

/*
 * stuck_notice_show — see stuck_notice.h.
 */
void
stuck_notice_show(mount_record *mount)
{
    UNUserNotificationCenter *center = notification_center();
    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];

    content.title = [NSString stringWithFormat:@"“%@” has stopped answering", mount.name];
    content.body = @"Remounting it usually helps. Files in Google Drive are not touched.";
    content.sound = UNNotificationSound.defaultSound;
    content.categoryIdentifier = category;
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                          completionHandler:^(BOOL granted, NSError *error) {
        if (granted) {
            [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:mount.ident content:content
                                                                                trigger:nil]
                     withCompletionHandler:nil];
        }
    }];
}
