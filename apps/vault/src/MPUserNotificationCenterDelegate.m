//
//  MPUserNotificationCenterDelegate.m
//  MacPass
//
//  Created by Michael Starke on 05.12.17.
//  Copyright © 2017 HicknHack Software GmbH. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import "MPUserNotificationCenterDelegate.h"
#import "MPDocumentController.h"
#import "MPAutotypeDoctor.h"

NSString *const MPUserNotificationTypeKey = @"MPUserNotificationTypeKey";
NSString *const MPUserNotificationTypeAutotypeFeedback = @"MPUserNotificationTypeAutotypeFeedback";
NSString *const MPUserNotificationTypeAutotypeOpenDocumentRequest = @"MPUserNotificationTypeAutotypeOpenDocumentRequest";
NSString *const MPUserNotificationTypeRunAutotypeDoctor = @"MPUserNotificationTypeRunAutotypeDoctor";

/* The identifier of a notification's single button. */
static NSString *const vault_notification_action = @"vault.notification.action";

void
vault_post_notification(NSString *title, NSString *body, NSString *type, NSString *action_title)
{
  UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
  UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
  content.title = title;
  content.body = body;
  if(type) {
    content.userInfo = @{ MPUserNotificationTypeKey: type };
  }
  /* A button is a category with one action; categories are registered by
   * identifier, so each type with a button gets its own, made on first use. */
  if(type && action_title) {
    UNNotificationAction *action = [UNNotificationAction actionWithIdentifier:vault_notification_action
                                                                        title:action_title
                                                                      options:UNNotificationActionOptionForeground];
    UNNotificationCategory *category = [UNNotificationCategory categoryWithIdentifier:type
                                                                              actions:@[action]
                                                                    intentIdentifiers:@[]
                                                                              options:0];
    [center getNotificationCategoriesWithCompletionHandler:^(NSSet<UNNotificationCategory *> *categories) {
      NSMutableSet *all = [categories mutableCopy];
      [all addObject:category];
      [center setNotificationCategories:all];
    }];
    content.categoryIdentifier = type;
  }
  BOOL replaces = [type isEqualToString:MPUserNotificationTypeAutotypeFeedback];
  NSString *identifier = replaces ? MPUserNotificationTypeAutotypeFeedback : NSUUID.UUID.UUIDString;
  UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:identifier content:content trigger:nil];
  [center addNotificationRequest:request withCompletionHandler:nil];
}

@implementation MPUserNotificationCenterDelegate

/*
 * init — become the notification center's delegate and ask, once, for
 * permission to show banners (macOS remembers the answer).
 *
 * Output: the delegate.
 */
- (instancetype)init {
  self = [super init];
  if(self) {
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    center.delegate = self;
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                          completionHandler:^(BOOL granted, NSError *error) {}];
  }
  return self;
}

/*
 * userNotificationCenter:willPresentNotification:withCompletionHandler: —
 * whether a notification shows while Vault is the active app: Auto-Type
 * feedback and the Auto-Type Doctor prompt do (Auto-Type runs with Vault in
 * front), others only reach Notification Center.
 *
 * Inputs:
 *   center       — the notification center
 *   notification — the notification about to be delivered
 *   handler      — called with how to present it
 */
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))handler {
  NSString *type = notification.request.content.userInfo[MPUserNotificationTypeKey];
  BOOL shows = [type isEqualToString:MPUserNotificationTypeAutotypeFeedback]
            || [type isEqualToString:MPUserNotificationTypeRunAutotypeDoctor];
  handler(shows ? UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList
                : UNNotificationPresentationOptionList);
}

/*
 * userNotificationCenter:didReceiveNotificationResponse:withCompletionHandler:
 * — act on a click on a notification or its button: reopen the last
 * database for the Open Document prompt, run the Auto-Type Doctor for its
 * prompt.
 *
 * Inputs:
 *   center   — the notification center
 *   response — what the user clicked
 *   handler  — called when done
 */
- (void)userNotificationCenter:(UNUserNotificationCenter *)center
didReceiveNotificationResponse:(UNNotificationResponse *)response
         withCompletionHandler:(void (^)(void))handler {
  NSString *type = response.notification.request.content.userInfo[MPUserNotificationTypeKey];
  dispatch_async(dispatch_get_main_queue(), ^{
    if([type isEqualToString:MPUserNotificationTypeAutotypeOpenDocumentRequest]) {
      [((MPDocumentController*)NSDocumentController.sharedDocumentController) reopenLastDocument];
    }
    else if([type isEqualToString:MPUserNotificationTypeRunAutotypeDoctor]) {
      [MPAutotypeDoctor.defaultDoctor runChecksAndPresentResults];
    }
  });
  handler();
}

@end
