//
//  MPUserNotificationCenterDelegate.h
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

#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>

FOUNDATION_EXTERN NSString *const MPUserNotificationTypeKey;
FOUNDATION_EXTERN NSString *const MPUserNotificationTypeAutotypeFeedback;
FOUNDATION_EXTERN NSString *const MPUserNotificationTypeAutotypeOpenDocumentRequest;
FOUNDATION_EXTERN NSString *const MPUserNotificationTypeRunAutotypeDoctor;

/*
 * MPUserNotificationCenterDelegate — Vault's notifications, through the
 * UserNotifications framework (MacPass used NSUserNotification, removed
 * from macOS's supported API). It asks for permission to show banners,
 * shows Auto-Type feedback and the Auto-Type Doctor prompt even while Vault
 * is in front, and acts on a click: reopening the last database, or running
 * the Auto-Type Doctor.
 */
@interface MPUserNotificationCenterDelegate : NSObject <UNUserNotificationCenterDelegate>

@end

/*
 * vault_post_notification — show a notification now.
 *
 * Notifications of the type MPUserNotificationTypeAutotypeFeedback replace
 * the previous one of that type, so Auto-Type feedback does not pile up;
 * others are kept until the user clears them.
 *
 * Inputs:
 *   title        — the notification's title
 *   body         — its text
 *   type         — one of the MPUserNotificationType constants, or nil for
 *                  a plain notification; decides the click action
 *   action_title — the title of the notification's button, or nil for
 *                  none (only the Open Document and Auto-Type Doctor
 *                  types have a button)
 */
void vault_post_notification(NSString *title, NSString *body, NSString *type, NSString *action_title);
