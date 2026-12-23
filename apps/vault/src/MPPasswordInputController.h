//
//  MPPasswordInputController.h
//  MacPass
//
//  Created by Michael Starke on 17.02.13.
//  Copyright (c) 2013 HicknHack Software GmbH. All rights reserved.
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

#import "MPViewController.h"
#import "KeePassKit/KeePassKit.h"

@class KPKCompositeKey;

@interface MPPasswordInputController : MPViewController <NSTouchBarDelegate>

/* How the handler answers a form: whether the key was taken, and why not. */
typedef void (^password_input_answer)(BOOL accepted, NSError *error);

/* What a form does with a key: called on Unlock, or on Cancel without one. The form waits, its controls
 * off, until answer is called, once and on the main thread; refused, it shows the reason. */
typedef void (^passwordInputCompletionBlock)(KPKCompositeKey *key, NSURL *keyFileURL, BOOL didCancel, password_input_answer answer);

- (void)requestPasswordWithMessage:(NSString *)message cancelLabel:(NSString *)cancelLabel completionHandler:(passwordInputCompletionBlock)completionHandler;

/*
 * use_key_file: — choose a key file, as dropping it on the path control
 * does. The database stays locked until the user clicks Unlock.
 *
 * Inputs:
 *   key_url — the key file
 *
 * Output: none
 */
- (void)use_key_file:(NSURL *)key_url;


@end
