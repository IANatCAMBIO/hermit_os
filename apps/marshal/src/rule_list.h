/*
 * rule_list.h — the engine's rules as the rules window shows them: one flat
 * list, chosen by kind and by a search, in a column's order.  Pure functions,
 * for any thread.
 */
#import "Rule.h"

/* The table's columns: identifiers, and what rule_list_sorted takes. */
extern NSString *const rule_column_program;
extern NSString *const rule_column_address;
extern NSString *const rule_column_port;
extern NSString *const rule_column_action;
extern NSString *const rule_column_origin;
extern NSString *const rule_column_created;

/*
 * rule_list_flatten — every rule.
 *
 * Inputs:
 *   rules — the engine's (engine_client.h's read_rules:)
 *
 * Output:
 *   the rules, in no order.
 */
NSArray<Rule *> *rule_list_flatten(NSDictionary *rules);

/*
 * rule_list_of_kind — the rules of one kind.
 *
 * Inputs:
 *   rules — the rules
 *   kind  — RULE_TYPE_…; RULE_TYPE_ALL for all, RULE_TYPE_RECENT for those
 *           of the last 24 hours
 *
 * Output:
 *   those of it.
 */
NSArray<Rule *> *rule_list_of_kind(NSArray<Rule *> *rules, NSInteger kind);

/*
 * rule_list_matching — the rules a search finds, by what their row shows and
 * by path.
 *
 * Inputs:
 *   rules  — the rules
 *   search — words, all of which have to be found; blank finds everything
 *
 * Output:
 *   those found.
 */
NSArray<Rule *> *rule_list_matching(NSArray<Rule *> *rules, NSString *search);

/*
 * rule_list_cell — what a cell shows.
 *
 * Inputs:
 *   rule   — the row's rule
 *   column — the column's identifier
 *
 * Output:
 *   the text.
 */
NSString *rule_list_cell(Rule *rule, NSString *column);

/*
 * rule_list_sorted — the rules in a column's order; those that are the same
 * there by program, then by address.
 *
 * Inputs:
 *   rules     — the rules
 *   column    — the column's identifier
 *   ascending — the direction
 *
 * Output:
 *   the rules in order.
 */
NSArray<Rule *> *rule_list_sorted(NSArray<Rule *> *rules, NSString *column, BOOL ascending);
