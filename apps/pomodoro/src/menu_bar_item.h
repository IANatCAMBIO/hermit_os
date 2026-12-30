/*
 * menu_bar_item.h — Pomodoro in the menu bar while its window is minimized
 * (shared_menu_bar.h): a tomato, and the time left beside it.
 */
#import "pomodoro_timer.h"
#import "shared_menu_bar.h"

@interface menu_bar_item : shared_menu_bar_item

/*
 * init_with_window:timer: — make the item, out of sight until the window is
 * minimized.  Needs the commands installed, for its menu.
 *
 * Inputs:
 *   window — the timer's window
 *   timer  — the timer it shows
 *
 * Output:
 *   the item.
 */
- (instancetype)init_with_window:(NSWindow *)window timer:(pomodoro_timer *)timer;

/*
 * refresh — show the timer as it is now.
 */
- (void)refresh;

@end
