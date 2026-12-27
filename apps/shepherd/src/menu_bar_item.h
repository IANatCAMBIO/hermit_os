/*
 * menu_bar_item.h — Shepherd in the menu bar: a sign for what the running
 * sessions are up to, and the tokens used today or, if Settings says so, the
 * app's icon.  The window hides into it (shared_menu_bar.h).
 */
#import "instances.h"
#import "shared_menu_bar.h"

@interface menu_bar_item : shared_menu_bar_item

/*
 * init_with_window: — put the item in the menu bar.  Needs the commands
 * installed, for its menu.
 *
 * Inputs:
 *   window — the main window
 *
 * Output: the item.
 */
- (instancetype)init_with_window:(NSWindow *)window;

/*
 * show_instances: — bring the sign up to date.
 *
 * Inputs:
 *   instances — what is running
 */
- (void)show_instances:(NSArray<instance_record *> *)instances;

/*
 * show_tokens: — bring the tokens used today up to date.
 *
 * Inputs:
 *   tokens — the number
 */
- (void)show_tokens:(int64_t)tokens;

@end
