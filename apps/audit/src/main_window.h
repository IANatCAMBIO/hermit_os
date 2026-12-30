/*
 * main_window.h — Audit's window: the System Baseline, what has changed since,
 * what has happened, and what a security audit found.
 */
#import <Cocoa/Cocoa.h>

#import "audit_view.h"

/* What the window shows. */
typedef NS_ENUM(NSInteger, window_view) {
    window_view_baseline,
    window_view_changes,
    window_view_activity,
    window_view_findings,
};

@interface main_window : NSWindowController <NSWindowDelegate>

/* What is shown.  At first the baseline, or the changes if the first look
 * finds any. */
@property (nonatomic, assign) window_view view_shown;

/* The security audit; its commands are its own. */
@property (nonatomic, readonly) audit_view *security;

/*
 * init_with_monitor: — the window, not yet shown.  Needs the commands
 * installed, for its toolbar and menus.
 *
 * Inputs:
 *   watcher — what it shows
 *
 * Output: the controller.
 */
- (instancetype)init_with_monitor:(monitor *)watcher;

/*
 * show_state — show the monitor's state as it is now.
 */
- (void)show_state;

/*
 * approve — make the Mac as it is now the System Baseline, after the user
 * confirms.
 */
- (void)approve;

/*
 * can_run — whether a security audit can be done now.
 *
 * Output: YES if so.
 */
- (BOOL)can_run;

/*
 * advise — have Claude Code look through what is shown, once the user agrees:
 * the baseline, the changes or the security audit.
 */
- (void)advise;

/*
 * can_advise — whether there is something to ask about, and no question is
 * under way.
 *
 * Output: YES if so.
 */
- (BOOL)can_advise;

/*
 * reveal — show the selected files in Files.
 */
- (void)reveal;

/*
 * can_reveal — whether something selected is a file or an app.
 *
 * Output: YES if so.
 */
- (BOOL)can_reveal;

/*
 * copy_details — put the selected rows on the clipboard, in full.
 */
- (void)copy_details;

/*
 * has_selection — whether a row is selected.
 *
 * Output: YES if so.
 */
- (BOOL)has_selection;

/*
 * search — go to the search field.
 */
- (void)search;

@end
