/*
 * cookie_import — Firefox's cookies into WebKit's cookie store: the
 * Objective-C end of the Firefox import (firefox_import.h reads them).
 * Only the app's persistent data store takes them; private windows keep
 * none.
 */

#import <Foundation/Foundation.h>

/*
 * browser_import_firefox_cookies — read a profile's valid cookies on a
 * background queue and set each in WKWebsiteDataStore.defaultDataStore's
 * cookie store on the main queue.
 *
 * Inputs:
 *   profile — the profile folder
 *   done    — called on the main queue with how many were set, or an
 *             error message
 */
void browser_import_firefox_cookies(NSString *profile, void (^done)(NSUInteger added, NSString *error));
