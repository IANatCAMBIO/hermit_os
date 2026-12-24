/*
 * rule_files.h — rules to and from a file, in LuLu's own JSON format, so the
 * two apps read each other's.  Pure functions, for any thread.
 */
#import "Rule.h"

/*
 * rule_file_data — a file of rules.  Those that end with a process are left
 * out: they mean nothing later.
 *
 * Inputs:
 *   rules     — the engine's (engine_client.h's read_rules:)
 *   user_only — YES for only those the user made
 *   count     — receives how many the file holds
 *   problem   — receives what went wrong
 *
 * Output:
 *   the file's contents, or nil.
 */
NSData *rule_file_data(NSDictionary *rules, BOOL user_only, NSUInteger *count, NSString **problem);

/*
 * rule_file_rules — the rules in a file.
 *
 * Inputs:
 *   data      — the file's contents
 *   user_only — receives YES when every rule was made by the user, and
 *               importing should leave the others there are alone
 *   problem   — receives what is wrong with it
 *
 * Output:
 *   the rules as the engine takes them, or nil.
 */
NSDictionary *rule_file_rules(NSData *data, BOOL *user_only, NSString **problem);
