/*
 * settings_window.h — AppCleaner's Settings: how loosely files are matched to
 * apps, and whether Claude Code reviews orphan scans.
 */
#import "shared_settings.h"

@interface settings_window : shared_settings_window

/*
 * shared — the one Settings window, made when first asked for.
 *
 * Output:
 *   its controller.
 */
+ (instancetype)shared;

@end
