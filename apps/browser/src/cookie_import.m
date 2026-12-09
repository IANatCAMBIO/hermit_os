/*
 * cookie_import.m — see cookie_import.h.
 */

#import "cookie_import.h"

#import <WebKit/WebKit.h>

#include "firefox_import.h"

/*
 * cookie_from — an NSHTTPCookie for a Firefox cookie.
 *
 * Inputs:
 *   c — the cookie
 *
 * Output:
 *   the cookie, or nil when Foundation refuses its parts.
 */
static NSHTTPCookie *
cookie_from(const firefox_cookie *c)
{
    NSMutableDictionary<NSHTTPCookiePropertyKey, id> *props = [NSMutableDictionary dictionary];
    props[NSHTTPCookieName]    = @(c->name);
    props[NSHTTPCookieValue]   = @(c->value);
    props[NSHTTPCookieDomain]  = @(c->host);
    props[NSHTTPCookiePath]    = @(c->path);
    props[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)c->expiry];
    if (c->secure) {
        props[NSHTTPCookieSecure] = @YES;
    }
    if (c->http_only) {
        props[@"HttpOnly"] = @YES;
    }
    if (c->same_site == 1) {
        props[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteLax;
    } else if (c->same_site == 2) {
        props[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteStrict;
    }
    return [NSHTTPCookie cookieWithProperties:props];
}

/*
 * browser_import_firefox_cookies — see cookie_import.h.
 */
void
browser_import_firefox_cookies(NSString *profile, void (^done)(NSUInteger added, NSString *error))
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        firefox_cookie *cookies = NULL;
        size_t count = 0;
        char  *err   = NULL;
        if (firefox_cookies(profile.fileSystemRepresentation, &cookies, &count, &err) != 0) {
            NSString *why = err != NULL ? @(err) : @"could not read the cookies";
            free(err);
            dispatch_async(dispatch_get_main_queue(), ^{ done(0, why); });
            return;
        }
        NSMutableArray<NSHTTPCookie *> *made = [NSMutableArray arrayWithCapacity:count];
        for (size_t i = 0; i < count; i++) {
            NSHTTPCookie *cookie = cookie_from(&cookies[i]);
            if (cookie != nil) {
                [made addObject:cookie];
            }
        }
        firefox_cookies_free(cookies, count);
        dispatch_async(dispatch_get_main_queue(), ^{
            WKHTTPCookieStore *store = WKWebsiteDataStore.defaultDataStore.httpCookieStore;
            if (made.count == 0) {
                done(0, nil);
                return;
            }
            /* Each set is asynchronous; the last one's completion reports. */
            __block NSUInteger pending = made.count;
            for (NSHTTPCookie *cookie in made) {
                [store setCookie:cookie completionHandler:^{
                    if (--pending == 0) {
                        done(made.count, nil);
                    }
                }];
            }
        });
    });
}
