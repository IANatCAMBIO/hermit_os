/*
 * rules_window.h — the rules: the kinds at the left, a table of the rules,
 * and the commands on them.
 */
#import <Cocoa/Cocoa.h>

#import "firewall.h"

@interface rules_window : NSWindowController

/*
 * init_with_firewall: — the window, hidden.
 *
 * Inputs:
 *   firewall — whose rules
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_firewall:(firewall *)firewall;

/*
 * show — bring the window forward, with the rules as they are now.
 */
- (void)show;

/*
 * show_kind: — the same, on one kind of rule.
 *
 * Inputs:
 *   kind — RULE_TYPE_…
 */
- (void)show_kind:(NSInteger)kind;

/*
 * add_rule, import_rules, export_rules, clean_up_rules — the commands that
 * need no selection.  Each shows the window first.
 */
- (void)add_rule;
- (void)import_rules;
- (void)export_rules;
- (void)clean_up_rules;

@end
