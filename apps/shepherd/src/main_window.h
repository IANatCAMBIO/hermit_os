/*
 * main_window.h — Shepherd's window: a sidebar, and the list it picks: what
 * is running, the sessions, the tokens used each day, the context files over
 * an editor, the backups.
 */
#import <Cocoa/Cocoa.h>

#import "day_tokens.h"
#import "instances.h"

@interface main_window : NSWindowController

/* Given what is running each time it has been read, on the main thread,
 * whether or not the window can be seen. */
@property (nonatomic, copy) void (^instances_read)(NSArray<instance_record *> *instances);

/*
 * init — the window, not yet shown, reading what is running.  Needs the
 * commands installed, for its toolbar and menus.
 *
 * Output: the controller.
 */
- (instancetype)init;

/*
 * run_command: — run the window's command an item stands for, if it is one.
 *
 * Inputs:
 *   sender — the item
 */
- (void)run_command:(id)sender;

/*
 * validate_command: — whether an item's command can run now, giving the item
 * its current look.
 *
 * Inputs:
 *   item — the item
 *
 * Output: YES if it is one of the window's and can.
 */
- (BOOL)validate_command:(id)item;

/*
 * show_usage: — bring the tokens used each day up to date.
 *
 * Inputs:
 *   days — the days, as day_tokens reads them
 */
- (void)show_usage:(NSArray<usage_day *> *)days;

/*
 * refresh — read again what the list shown is of.
 */
- (void)refresh;

/*
 * may_quit — whether the app can quit at once.  If not, it is seen to: a
 * restore or a backup is finished, or the user is asked about changes not
 * saved; the application's replyToApplicationShouldTerminate: is then called.
 *
 * Output: what applicationShouldTerminate: should answer.
 */
- (NSApplicationTerminateReply)may_quit;

@end
