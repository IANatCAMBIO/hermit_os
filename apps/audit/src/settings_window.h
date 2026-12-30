/*
 * settings_window.h — Audit's Settings: starting at login, notifications, and
 * a checklist of what Audit needs to work.
 */
#import "setup.h"
#import "shared_settings.h"

/* The sections, for show_section:. */
extern NSString *const settings_section_general;
extern NSString *const settings_section_setup;

@interface settings_window : shared_settings_window

/* Called to have the user look through the list, and establish the baseline. */
@property (nonatomic, copy) void (^review)(void);

/*
 * init_with_monitor: — the window.
 *
 * Inputs:
 *   watcher — whose helper it tells about
 *
 * Output: its controller.
 */
- (instancetype)init_with_monitor:(monitor *)watcher;

/*
 * show_setup — bring the checklist up to date, if it is shown.
 */
- (void)show_setup;

/*
 * show_steps: — show a checklist.
 *
 * Inputs:
 *   steps — setup_steps'
 */
- (void)show_steps:(NSArray<setup_step *> *)steps;

@end
