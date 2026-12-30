/*
 * timer_window.h — the one window: the tomato, the time left, the pomodoros
 * completed, the task worked on and the Start button, under a toolbar with the rest.
 */
#import <Cocoa/Cocoa.h>

#import "pomodoro_timer.h"
#import "task_book.h"

@interface timer_window : NSWindowController

/*
 * init_with_timer:tasks: — build the window.  The commands are installed, and the
 * app delegate that runs them set, before this.
 *
 * Inputs:
 *   timer — the timer it shows
 *   tasks — the tasks to choose from
 *
 * Output:
 *   the controller, its window not yet shown.
 */
- (instancetype)init_with_timer:(pomodoro_timer *)timer tasks:(task_book *)tasks;

/*
 * refresh — show the timer's state.
 */
- (void)refresh;

/*
 * refresh_tasks — show the tasks to choose from, and the one chosen; no menu
 * when there are none to be had (task_book.h).
 */
- (void)refresh_tasks;

@end

/*
 * timer_window_start_title — what the Start button and its menu item say.
 *
 * Inputs:
 *   timer — the timer
 *
 * Output:
 *   "Start", or "Pause" while it runs.
 */
NSString *timer_window_start_title(pomodoro_timer *timer);
