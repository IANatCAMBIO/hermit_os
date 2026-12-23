/*
 * review_panel.h — the one place AppCleaner asks before anything is deleted:
 * a window with a heading per app, whose checkbox covers its whole group, and
 * under it a row per file with its own checkbox, its size and its full path.
 *
 * As a tool panel it is not modal, Return is Cancel, and Escape or the close
 * box dismisses it; unlike one it can be resized, the list taking the room.
 */
#import <Cocoa/Cocoa.h>

#import "delete_plan.h"

@interface review_panel : NSObject

@property (nonatomic, copy) NSString *title;            /* the window's */
@property (nonatomic, copy) NSString *question;         /* the bold line */
@property (nonatomic, copy) NSString *warning;          /* in a yellow banner; nil for none */
@property (nonatomic, copy) NSArray<NSImage *> *icons;  /* shown side by side at the top */
@property (nonatomic, assign) CGFloat list_h;           /* the list's height before the window is resized */
@property (nonatomic, copy) NSString *width_key;        /* the user default that remembers the width */
@property (nonatomic, assign) BOOL offers_stub;         /* show "Leave a stub .app", usable while a bundle is ticked */
@property (nonatomic, assign) BOOL leaves_stub;         /* its state, before and after */
@property (nonatomic, strong, readonly) NSPanel *window;  /* nil until show_over:done: */

/*
 * init_with_plans: — a panel for some plans.
 *
 * Inputs:
 *   plans — one per app, at least one; ticking a file sets its entry's selected
 * Output:
 *   the panel, not yet shown.
 */
- (instancetype)init_with_plans:(NSArray<delete_plan *> *)plans;

/*
 * show_over:done: — show the panel; it keeps itself until it is answered.
 *
 * Inputs:
 *   parent — window to centre over
 *   done   — called once: YES when the user chose Move to Trash, and the plans
 *            are then cut down to their ticked entries (a plan may end up with
 *            none); NO when they did not
 */
- (void)show_over:(NSWindow *)parent done:(void (^)(BOOL confirmed))done;

@end
