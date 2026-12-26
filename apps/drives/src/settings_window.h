/*
 * settings_window.h — Drives' Settings: starting at login, notifications,
 * and the Google client.
 */
#import "shared_settings.h"

/* Posted on the main thread when another client was stored. */
extern NSString *const client_changed;

@interface settings_window : shared_settings_window

/*
 * shared — the one Settings window, made when first asked for.
 *
 * Output: its controller.
 */
+ (instancetype)shared;

@end
