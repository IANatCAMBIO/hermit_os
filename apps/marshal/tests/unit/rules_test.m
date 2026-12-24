/*
 * rules_test.m — the rule's form, the list's kinds, search and order, the
 * file format, and the texts of rules and alerts.
 */
#import "rule_files.h"
#import "rule_form.h"
#import "rule_list.h"
#import "rule_text.h"

#include "fake_engine.h"
#include "test_check.h"

/*
 * form_type — the match type a form gives an address.
 *
 * Inputs:
 *   address  — the address
 *   is_regex — the form's check box
 *
 * Output:
 *   the EndpointType, or -1 when the form refuses it.
 */
static NSInteger
form_type(NSString *address, BOOL is_regex)
{
    NSString *problem = nil;
    NSDictionary *info = rule_form_info(@"/bin/ls", address, is_regex, @"", YES, &problem);

    return info == nil ? -1 : [info[KEY_ENDPOINT_ADDR_IS_REGEX] integerValue];
}

/*
 * form_port — whether a form takes a port.
 *
 * Inputs:
 *   port — the port
 *
 * Output:
 *   true if so.
 */
static bool
form_port(NSString *port)
{
    NSString *problem = nil;

    return rule_form_info(@"/bin/ls", @"", NO, port, YES, &problem) != nil;
}

/*
 * test_form — what is typed becomes a rule, or a problem.
 */
static void
test_form(void)
{
    NSString *problem = nil;
    NSDictionary *info = rule_form_info(@" /bin/ls ", @"", NO, @"", NO, &problem);

    check_str(info[KEY_PATH], @"/bin/ls", @"form: the path is trimmed");
    check_str(info[KEY_ENDPOINT_ADDR], VALUE_ANY, @"form: a blank address is any");
    check_str(info[KEY_ENDPOINT_PORT], VALUE_ANY, @"form: a blank port is any");
    check([info[KEY_ACTION] integerValue] == RULE_STATE_BLOCK, "form: Block");
    check(rule_form_info(@"", @"", NO, @"", YES, &problem) == nil, "form: no program is refused");
    check(rule_form_info(@"/no/such/program", @"", NO, @"", YES, &problem) == nil, "form: a missing one is refused");
    check_str(rule_form_info(@"/usr/bin", @"", NO, @"", YES, &problem)[KEY_PATH], @"/usr/bin/*",
              @"form: a folder is everything in it");
    check_str(rule_form_info(@"*", @"", NO, @"", YES, &problem)[KEY_PATH], @"*", @"form: every program");
    check_str(rule_form_info(@"/System/Applications/Calculator.app", @"", NO, @"", YES, &problem)[KEY_PATH],
              @"/System/Applications/Calculator.app/Contents/MacOS/Calculator", @"form: an app is its executable");

    check(form_type(@"example.com", NO) == EndpointTypeExact, "form: a host is exact");
    check(form_type(@"*.example.com", NO) == EndpointTypeGlob, "form: a star is a pattern");
    check(form_type(@"10.0.0.0/8", NO) == EndpointTypeCIDR, "form: a range");
    check(form_type(@"^a.+$", YES) == EndpointTypeRegex, "form: a regular expression");
    check(form_type(@"(", YES) == -1, "form: a broken one is refused");
    check(form_type(@"https://example.com/x", NO) == -1, "form: a URL is refused");
    check(form_port(@"443") && form_port(@"65535"), "form: ports");
    check(!form_port(@"0") && !form_port(@"65536") && !form_port(@"80x"), "form: what is no port is refused");
}

/*
 * test_list — kinds, search and order.
 */
static void
test_list(void)
{
    fake_engine *engine = [[fake_engine alloc] init];
    NSArray<Rule *> *all;
    NSArray<Rule *> *sorted;

    fake_rule(engine, @"/opt/zeta", @"example.com", @"443", RULE_TYPE_USER, RULE_STATE_ALLOW);
    fake_rule(engine, @"/opt/alpha", @"*", @"*", RULE_TYPE_APPLE, RULE_STATE_ALLOW);
    fake_rule(engine, @"/opt/alpha", @"192.0.2.1", @"80", RULE_TYPE_USER, RULE_STATE_BLOCK);
    all = rule_list_flatten(engine.rules);
    check(all.count == 3, "list: every rule");
    check(rule_list_of_kind(all, RULE_TYPE_USER).count == 2, "list: one kind");
    check(rule_list_of_kind(all, RULE_TYPE_RECENT).count == 3, "list: all are new");
    all[0].creation = [NSDate dateWithTimeIntervalSinceNow:-2 * 24 * 3600];
    check(rule_list_of_kind(all, RULE_TYPE_RECENT).count == 2, "list: one is not");
    check(rule_list_matching(all, @"").count == 3, "search: blank finds everything");
    check(rule_list_matching(all, @"alpha block").count == 1, "search: every word has to be found");
    check(rule_list_matching(all, @"EXAMPLE").count == 1, "search: in any case");
    sorted = rule_list_sorted(all, rule_column_program, YES);
    check_str(sorted[0].endpointAddr, @"192.0.2.1", @"order: the same program's by address");
    check_str(sorted[2].name, @"zeta", @"order: by program");
    check_str(rule_list_sorted(all, rule_column_program, NO)[0].name, @"zeta", @"order: the other way");
    check_str(rule_list_cell(sorted[1], rule_column_address), @"Any address", @"cell: any address");
    check_str(rule_list_cell(sorted[0], rule_column_action), @"Block", @"cell: the action");
}

/*
 * test_files — rules survive a file, those of a process are left out, and
 * what is not a file of rules is refused.
 */
static void
test_files(void)
{
    fake_engine *engine = [[fake_engine alloc] init];
    NSString *odd = @"/opt/a \"quoted\" name";
    NSString *problem = nil;
    NSUInteger count = 0;
    BOOL user_only = NO;
    NSDictionary *read;
    NSData *data;
    Rule *rule;

    fake_rule(engine, odd, @"^a\\.b$", @"443", RULE_TYPE_USER, RULE_STATE_BLOCK);
    fake_rule(engine, @"/opt/apple", @"*", @"*", RULE_TYPE_APPLE, RULE_STATE_ALLOW);
    [engine add_rule:@{ KEY_PATH : @"/opt/short", KEY_PROCESS_NAME : @"short", KEY_TYPE : @RULE_TYPE_USER,
                        KEY_ACTION : @RULE_STATE_ALLOW, KEY_DURATION : @(RuleDurationProcess),
                        KEY_PROCESS_ID : @4711 }];
    data = rule_file_data(engine.rules, NO, &count, &problem);
    check(data != nil && count == 2, "file: those of a process are left out");
    read = rule_file_rules(data, &user_only, &problem);
    check(read.count == 2 && !user_only, "file: all rules come back");
    rule = [read[odd][KEY_RULES] firstObject];
    check_str(rule.path, odd, @"file: a path with quotes");
    check_str(rule.endpointAddr, @"^a\\.b$", @"file: an address with a backslash");
    check([read[odd][KEY_PATHS] containsObject:odd], "file: the program's paths");
    data = rule_file_data(engine.rules, YES, &count, &problem);
    read = rule_file_rules(data, &user_only, &problem);
    check(count == 1 && read.count == 1 && user_only, "file: only the user's");
    check(rule_file_rules([@"[]" dataUsingEncoding:NSUTF8StringEncoding], &user_only, &problem) == nil,
          "file: a list is refused");
    check(rule_file_rules([@"{}" dataUsingEncoding:NSUTF8StringEncoding], &user_only, &problem) == nil,
          "file: no rules is refused");
    check(rule_file_rules([@"{\"a\":[{\"key\":\"a\"}]}" dataUsingEncoding:NSUTF8StringEncoding], &user_only,
                          &problem) == nil, "file: half a rule is refused");
}

/*
 * test_alert — an alert in words, and the answer to it.
 */
static void
test_alert(void)
{
    NSDictionary *alert = @{
        KEY_PATH : @"/opt/tool", KEY_PROCESS_NAME : @"tool", KEY_PROCESS_ID : @7, KEY_HOST : @"192.0.2.1",
        KEY_HOST_NAME : @"example.com", KEY_ENDPOINT_PORT : @"443", KEY_PROTOCOL : @6,
        KEY_PROCESS_ARGS : @[ @"tool", @"-x", @"y" ],
        KEY_PROCESS_ANCESTORS : @[ @{ KEY_PROCESS_NAME : @"launchd" }, @{ KEY_PROCESS_NAME : @"zsh" },
                                   @{ KEY_PROCESS_NAME : @"tool" } ],
    };
    NSDictionary *answer = alert_answer(alert, NO, ACTION_SCOPE_ENDPOINT, RuleDurationCustom, 10);
    NSTimeInterval left = [answer[KEY_DURATION_EXPIRATION] timeIntervalSinceNow];

    check_str(alert_endpoint(alert), @"example.com", @"alert: the name before the address");
    check_str(alert_connection(alert), @"443 (TCP)", @"alert: port and protocol");
    check_str(alert_arguments(alert), @"-x y", @"alert: the arguments");
    check_str(alert_process(alert), @"7, started by zsh, launchd", @"alert: who started it");
    check([answer[KEY_ACTION] integerValue] == RULE_STATE_BLOCK, "answer: Block");
    check([answer[KEY_SCOPE] integerValue] == ACTION_SCOPE_ENDPOINT, "answer: the scope");
    check_str(answer[KEY_ENDPOINT_ADDR], @"example.com", @"answer: the endpoint");
    check(left > 590 && left <= 600, "answer: ten minutes");
    check(alert_answer(alert, YES, ACTION_SCOPE_PROCESS, RuleDurationAlways, 10)[KEY_DURATION_EXPIRATION] == nil,
          "answer: always does not end");
    check_str(signing_text(nil), @"Unknown", @"signature: none known");
    check_str(signing_text(@{ KEY_CS_STATUS : @(-67062) }), @"Not signed", @"signature: not signed");
    check_str(signing_text(@{ KEY_CS_STATUS : @0, KEY_CS_SIGNER : @(Apple) }), @"Apple", @"signature: Apple's");
}

/*
 * main — run them all.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    @autoreleasepool {
        test_form();
        test_list();
        test_files();
        test_alert();
    }
    return check_result();
}
