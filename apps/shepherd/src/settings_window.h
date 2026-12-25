/*
 * settings_window.h — Shepherd's Settings: what the menu bar shows, and where
 * backups are kept.
 */
#import "shared_settings.h"

@interface settings_window : shared_settings_window

/*
 * shared — the one Settings window, made when first asked for.
 *
 * Output: its controller.
 */
+ (instancetype)shared;

@end
