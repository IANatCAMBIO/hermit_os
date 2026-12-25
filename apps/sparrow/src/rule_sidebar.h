/*
 * rule_sidebar.h — the rules window's sidebar: the kinds of rule, each with
 * how many there are.
 */
#import <Cocoa/Cocoa.h>

#import "Rule.h"

@interface rule_sidebar : NSView

@property (nonatomic, assign, readonly) NSInteger kind;    /* RULE_TYPE_…, the row selected */
@property (nonatomic, copy) void (^kind_chosen)(void);     /* the user selected another     */

/*
 * init — the sidebar, on all rules.
 *
 * Output:
 *   the view.
 */
- (instancetype)init;

/*
 * count_rules: — show how many rules there are of each kind.
 *
 * Inputs:
 *   rules — every rule
 */
- (void)count_rules:(NSArray<Rule *> *)rules;

/*
 * choose_kind: — select a kind's row, as a click does.
 *
 * Inputs:
 *   kind — RULE_TYPE_…
 */
- (void)choose_kind:(NSInteger)kind;

@end
