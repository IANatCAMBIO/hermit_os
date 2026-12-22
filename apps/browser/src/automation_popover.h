/*
 * automation_popover — the toolbar's antenna (Tools ▸ Automation): a
 * popover over automation (control.h).  Top to bottom: the master switch
 * that opens and closes the control socket, as Settings ▸ General's does,
 * with a line saying what that means; the log of this session's requests,
 * newest first, each with what it asked, when, who asked (the agent's
 * name and process, as a tab's banner gives them) and, when it failed,
 * the status; then Export Log…, which writes every request of the session
 * to a .log file where the user says, and Clear, which empties the list
 * shown here and nothing else (Export still writes what it held).
 *
 * The list follows the log while the popover is open.
 */

#import <Cocoa/Cocoa.h>

@class browser_context;

/*
 * browser_automation_popover — the popover.  Transient: it closes on a
 * click elsewhere.  Make a new one for each showing.
 */
@interface browser_automation_popover : NSPopover

/*
 * init_with_context:window: — build the popover over the app's controller.
 *
 * Inputs:
 *   context — the app's context (its control socket), held weakly
 *   window  — the window it hangs from, which Export's failure notice
 *             centres over
 *
 * Output:
 *   the popover.
 */
- (instancetype)init_with_context:(browser_context *)context window:(NSWindow *)window;

@end
