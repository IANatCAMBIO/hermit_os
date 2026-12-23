/*
 * cleaner_window.h — AppCleaner's window: the dropzone or the list of apps
 * under a toolbar, and what deleting apps and clearing up orphan files do,
 * from the scan to the report.
 */
#import <Cocoa/Cocoa.h>

@interface cleaner_window : NSWindowController

/* YES while files are on their way to the Trash. */
@property (nonatomic, assign, readonly) BOOL deleting;

/* Set while deleting: answer the application's pending Quit when done — NO,
 * so that the report can be read, if something could not be deleted. */
@property (nonatomic, assign) BOOL quit_when_done;

/*
 * init — the window, as it was last (list or dropzone), not yet shown. Needs
 * the commands installed, for its toolbar.
 *
 * Output:
 *   the controller.
 */
- (instancetype)init;

/*
 * reload_apps — read the application folders again, in the background, and
 * show what is there; does nothing while the dropzone is shown.
 */
- (void)reload_apps;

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
 * Output:
 *   YES if it is one of the window's and can.
 */
- (BOOL)validate_command:(id)item;

@end
