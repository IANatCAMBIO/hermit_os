/*
 * rule_form.h — what the user types for a rule, checked and made into one.
 */
#import <Foundation/Foundation.h>

/*
 * rule_form_info — a rule from a form's fields.  It looks at the disk for
 * the program.
 *
 * Inputs:
 *   program  — the path of a program, an app or a folder ("every program in
 *              it"), or "*" for every program
 *   address  — a host, an address, a range (10.0.0.0/8), a pattern with *,
 *              or a regular expression; blank for any
 *   is_regex — whether it is a regular expression
 *   port     — a port; blank for any
 *   allow    — whether to allow the connections, or block them
 *   problem  — receives a line for the user when the rule is refused
 *
 * Output:
 *   the rule as engine_client's add_rule: takes it, or nil.
 */
NSDictionary *rule_form_info(NSString *program, NSString *address, BOOL is_regex, NSString *port, BOOL allow,
                             NSString **problem);
