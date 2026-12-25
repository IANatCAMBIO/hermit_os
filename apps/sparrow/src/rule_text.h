/*
 * rule_text.h — rules, connections and signatures in words: what the tables,
 * the alert and the dialogs show.  Pure functions, for any thread.
 */
#import "Rule.h"

/*
 * rule_program — the program a rule is about.
 *
 * Inputs:
 *   rule — the rule
 *
 * Output:
 *   its name; "Every program" and "Programs in <folder>" for a rule about
 *   those.
 */
NSString *rule_program(Rule *rule);

/*
 * rule_address, rule_port, rule_action, rule_origin, rule_created — a rule's
 * other columns: where it lets the program connect, the port, Allow or
 * Block, who made it, and when.
 *
 * Inputs:
 *   rule — the rule
 *
 * Output:
 *   the text, never nil.
 */
NSString *rule_address(Rule *rule);
NSString *rule_port(Rule *rule);
NSString *rule_action(Rule *rule);
NSString *rule_origin(Rule *rule);
NSString *rule_created(Rule *rule);

/*
 * rule_tooltip — what the columns leave out: the path, how the address is
 * matched, and when the rule ends.
 *
 * Inputs:
 *   rule — the rule
 *
 * Output:
 *   a line for each.
 */
NSString *rule_tooltip(Rule *rule);

/*
 * signing_text — who signed a program.
 *
 * Inputs:
 *   info — LuLu's signing information (signing.h); nil when there is none
 *
 * Output:
 *   for example "Developer ID Application: Example (AB12CD34EF)".
 */
NSString *signing_text(NSDictionary *info);

/*
 * alert_endpoint — where a connection goes, as a rule for it names it.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   the host's name, or its address when it has none.
 */
NSString *alert_endpoint(NSDictionary *alert);

/*
 * alert_connection — the port and protocol of a connection.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   for example "443 (TCP)".
 */
NSString *alert_connection(NSDictionary *alert);

/*
 * alert_process — the process that connects and those that started it.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   for example "4711, started by zsh, Terminal".
 */
NSString *alert_process(NSDictionary *alert);

/*
 * alert_arguments — what the program was started with.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   the arguments after its own name; "None" when there are none.
 */
NSString *alert_arguments(NSDictionary *alert);

/*
 * alert_answer — the reply to an alert, which the engine makes a rule of.
 *
 * Inputs:
 *   alert    — the engine's alert
 *   allow    — whether to let it connect
 *   scope    — ACTION_SCOPE_…: what else the rule covers
 *   duration — how long it holds
 *   minutes  — for RuleDurationCustom, how many
 *
 * Output:
 *   the reply.
 */
NSDictionary *alert_answer(NSDictionary *alert, BOOL allow, NSInteger scope, RuleDurationTag duration,
                           NSInteger minutes);
