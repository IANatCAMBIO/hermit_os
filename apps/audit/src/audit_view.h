/*
 * audit_view.h — the security audit in the window: what was found, and under
 * it all there is to say about the one selected, with the buttons that fix it
 * or make an exception of it.
 */
#import "audit_pane.h"
#import "security_audit.h"

@interface audit_view : NSObject

@property (nonatomic, readonly) NSView *view;
@property (nonatomic, readonly) audit_pane *pane;
@property (nonatomic, readonly) security_audit *audit;

/*
 * init_with_audit: — the view.
 *
 * Inputs:
 *   audit — what it shows; the owner has it call show when it changes
 *
 * Output: the view.
 */
- (instancetype)init_with_audit:(security_audit *)audit;

/*
 * show — show the audit as it is now.
 */
- (void)show;

/*
 * show_selected — another issue was selected.
 */
- (void)show_selected;

/*
 * run — do an audit.
 */
- (void)run;

/*
 * ask — have Claude look at it, once the user agrees.
 */
- (void)ask;

/*
 * can_ask — whether there is an audit to ask about, and nothing is under way.
 *
 * Output: YES if so.
 */
- (BOOL)can_ask;

/*
 * fix — do what the selected issue's button does, once the user agrees.
 */
- (void)fix;

/*
 * can_fix — whether one issue is selected that has a button.
 *
 * Output: YES if so.
 */
- (BOOL)can_fix;

/*
 * except — make exceptions of the selected issues, or open them again if all
 * of them are.
 */
- (void)except;

/*
 * can_except — whether issues are selected.
 *
 * Inputs:
 *   excepted — receives whether all of them are exceptions already
 *
 * Output: YES if so.
 */
- (BOOL)can_except:(BOOL *)excepted;

/*
 * selected_text — all about the selected issues, to copy.
 *
 * Output: the text.
 */
- (NSString *)selected_text;

/*
 * summary — the audit in a line.
 *
 * Output: the text.
 */
- (NSString *)summary;

@end
