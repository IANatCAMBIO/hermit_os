/*
 * rule_list.m — see rule_list.h.
 */
#import "rule_list.h"

#import "rule_text.h"

NSString *const rule_column_program = @"program";
NSString *const rule_column_address = @"address";
NSString *const rule_column_port    = @"port";
NSString *const rule_column_action  = @"action";
NSString *const rule_column_origin  = @"origin";
NSString *const rule_column_created = @"created";

static const NSTimeInterval recent_s = 24.0 * 60.0 * 60.0;

/*
 * rule_list_flatten — see rule_list.h.
 */
NSArray<Rule *> *
rule_list_flatten(NSDictionary *rules)
{
    NSMutableArray<Rule *> *all = [NSMutableArray array];

    for (NSDictionary *program in rules.allValues) {
        [all addObjectsFromArray:program[KEY_RULES]];
    }
    return all;
}

/*
 * rule_list_of_kind — see rule_list.h.
 */
NSArray<Rule *> *
rule_list_of_kind(NSArray<Rule *> *rules, NSInteger kind)
{
    NSDate *since = [NSDate dateWithTimeIntervalSinceNow:-recent_s];

    if (kind == RULE_TYPE_ALL) {
        return rules;
    }
    return [rules filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(Rule *rule, NSDictionary *bindings) {
        return kind == RULE_TYPE_RECENT ? rule.creation != nil && [rule.creation compare:since] == NSOrderedDescending
                                        : rule.type.integerValue == kind;
    }]];
}

/*
 * rule_list_cell — see rule_list.h.
 */
NSString *
rule_list_cell(Rule *rule, NSString *column)
{
    if ([column isEqualToString:rule_column_program]) {
        return rule_program(rule);
    }
    if ([column isEqualToString:rule_column_address]) {
        return rule_address(rule);
    }
    if ([column isEqualToString:rule_column_port]) {
        return rule_port(rule);
    }
    if ([column isEqualToString:rule_column_action]) {
        return rule_action(rule);
    }
    if ([column isEqualToString:rule_column_origin]) {
        return rule_origin(rule);
    }
    return rule_created(rule);
}

/*
 * rule_list_matching — see rule_list.h.
 */
NSArray<Rule *> *
rule_list_matching(NSArray<Rule *> *rules, NSString *search)
{
    NSArray<NSString *> *words = [search componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];

    return [rules filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(Rule *rule, NSDictionary *bindings) {
        NSString *text = [@[ rule_program(rule), rule_address(rule), rule_port(rule), rule_action(rule),
                             rule_origin(rule), rule.path ?: @"" ] componentsJoinedByString:@"\n"];

        for (NSString *word in words) {
            if (word.length > 0 && ![text localizedStandardContainsString:word]) {
                return NO;
            }
        }
        return YES;
    }]];
}

/*
 * rule_list_sorted — see rule_list.h.
 */
NSArray<Rule *> *
rule_list_sorted(NSArray<Rule *> *rules, NSString *column, BOOL ascending)
{
    return [rules sortedArrayUsingComparator:^NSComparisonResult(Rule *a, Rule *b) {
        NSComparisonResult order;

        if ([column isEqualToString:rule_column_created]) {
            order = [a.creation ?: NSDate.distantPast compare:b.creation ?: NSDate.distantPast];
        } else {
            order = [rule_list_cell(a, column) localizedStandardCompare:rule_list_cell(b, column)];
        }
        if (order != NSOrderedSame) {
            return ascending ? order : -order;
        }
        order = [rule_program(a) localizedStandardCompare:rule_program(b)];
        return order != NSOrderedSame ? order : [rule_address(a) localizedStandardCompare:rule_address(b)];
    }];
}
