/*
 * main_window.h — Drives' window: the drives, and a toolbar to mount them.
 */
#import <Cocoa/Cocoa.h>

#import "drive_library.h"

@interface main_window : NSWindowController

/*
 * init_with_library: — the window, not yet shown.  Needs the commands
 * installed, for its toolbar and menus.
 *
 * Inputs:
 *   library — the drives; the window takes its changed
 *
 * Output: the controller.
 */
- (instancetype)init_with_library:(drive_library *)library;

/* Called when the drives have changed, once the window shows it. */
@property (nonatomic, copy) void (^shown)(void);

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
 * remount: — remount a drive and say if it failed.
 *
 * Inputs:
 *   ident — the mount's identifier; one that is gone is ignored
 */
- (void)remount:(NSString *)ident;

@end
