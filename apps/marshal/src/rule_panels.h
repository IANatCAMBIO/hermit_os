/*
 * rule_panels.h — the rules window's dialogs: a rule's fields, and what is
 * known of its program.
 */
#import <Cocoa/Cocoa.h>

#import "Rule.h"

/*
 * rule_editor_show — ask for a rule.
 *
 * Inputs:
 *   window — the window to show it over
 *   rule   — the rule to start from, to change it; nil for a new one
 *   done   — called with the rule the fields make (rule_form.h) once they
 *            make one; not when the user cancels
 */
void rule_editor_show(NSWindow *window, Rule *rule, void (^done)(NSDictionary *info));

/*
 * program_details_show — a program's paths, identifier and signature.
 *
 * Inputs:
 *   window  — the window to show it over
 *   rule    — one of its rules
 *   program — the engine's entry for it (engine_client.h's read_rules:)
 */
void program_details_show(NSWindow *window, Rule *rule, NSDictionary *program);

/*
 * form_grid — labels at the left, in secondary colour, each with its view at
 * the right.
 *
 * Inputs:
 *   labels  — the labels
 *   views   — one for each
 *   label_w — the labels' width
 *
 * Output:
 *   the grid.
 */
NSGridView *form_grid(NSArray<NSString *> *labels, NSArray<NSView *> *views, CGFloat label_w);
