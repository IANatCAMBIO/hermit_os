/*
 * rule_files.m — see rule_files.h.
 */
#import "rule_files.h"

/*
 * rule_file_data — see rule_files.h.
 */
NSData *
rule_file_data(NSDictionary *rules, BOOL user_only, NSUInteger *count, NSString **problem)
{
    NSMutableDictionary *file = [NSMutableDictionary dictionary];
    NSError *error = nil;
    NSData *data;

    *count = 0;
    for (NSString *key in rules) {
        NSMutableArray *program = [NSMutableArray array];

        for (Rule *rule in rules[key][KEY_RULES]) {
            NSString *text;
            NSDictionary *json;

            if (rule.isTemporary || (user_only && !rule.isUserCreated)) {
                continue;
            }
            text = [NSString stringWithFormat:@"{%@}", [rule toJSON]];
            json = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding]
                                                   options:0 error:&error];
            if (json == nil) {
                *problem = [NSString stringWithFormat:@"The rule for %@ could not be written: %@", rule.path,
                                                      error.localizedDescription];
                return nil;
            }
            [program addObject:json];
        }
        if (program.count > 0) {
            file[key] = program;
            *count += program.count;
        }
    }
    data = [NSJSONSerialization dataWithJSONObject:file
                                           options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                             error:&error];
    if (data == nil) {
        *problem = error.localizedDescription;
    }
    return data;
}

/*
 * rule_file_rules — see rule_files.h.
 */
NSDictionary *
rule_file_rules(NSData *data, BOOL *user_only, NSString **problem)
{
    NSMutableDictionary *rules = [NSMutableDictionary dictionary];
    NSError *error = nil;
    NSDictionary *file = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];

    *user_only = YES;
    if (![file isKindOfClass:NSDictionary.class]) {
        *problem = error.localizedDescription ?: @"The file does not hold rules.";
        return nil;
    }
    for (NSString *key in file) {
        NSMutableDictionary *program = [NSMutableDictionary dictionary];
        NSMutableArray<Rule *> *list = [NSMutableArray array];
        NSMutableSet<NSString *> *paths = [NSMutableSet set];

        if (![file[key] isKindOfClass:NSArray.class]) {
            *problem = [NSString stringWithFormat:@"“%@” in the file is not a list of rules.", key];
            return nil;
        }
        for (NSDictionary *json in file[key]) {
            Rule *rule = [json isKindOfClass:NSDictionary.class] ? [[Rule alloc] initFromJSON:json] : nil;

            if (rule == nil) {
                *problem = [NSString stringWithFormat:@"A rule for “%@” in the file is not valid.", key];
                return nil;
            }
            [list addObject:rule];
            if (rule.path.length > 0) {
                [paths addObject:rule.path];
            }
            if (rule.csInfo != nil) {
                program[KEY_CS_INFO] = rule.csInfo;
            }
            *user_only = *user_only && rule.isUserCreated;
        }
        if (list.count > 0) {
            program[KEY_RULES] = list;
            program[KEY_PATHS] = paths;
            rules[key] = program;
        }
    }
    if (rules.count == 0) {
        *problem = @"There are no rules in the file.";
        return nil;
    }
    return rules;
}
