/*
 * settings_window.h — Shepherd's Settings: where backups are kept.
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
