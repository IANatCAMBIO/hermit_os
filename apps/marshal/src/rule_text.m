/*
 * rule_text.m — see rule_text.h.
 */
#import "rule_text.h"

#import <Security/Security.h>
#include <netinet/in.h>

#import "shared_ui.h"
#import "signing.h"

/*
 * rule_program — see rule_text.h.
 */
NSString *
rule_program(Rule *rule)
{
    if (rule.isGlobal.boolValue) {
        return @"Every program";
    }
    if (rule.isDirectory.boolValue) {
        return [@"Programs in " stringByAppendingString:rule.path.stringByDeletingLastPathComponent];
    }
    return rule.name ?: rule.path.lastPathComponent ?: @"Unknown";
}

/*
 * rule_address — see rule_text.h.
 */
NSString *
rule_address(Rule *rule)
{
    if (rule.endpointAddr.length == 0 || [rule.endpointAddr isEqualToString:VALUE_ANY]) {
        return @"Any address";
    }
    return rule.endpointAddr;
}

/*
 * rule_port — see rule_text.h.
 */
NSString *
rule_port(Rule *rule)
{
    if (rule.endpointPort.length == 0 || [rule.endpointPort isEqualToString:VALUE_ANY]) {
        return @"Any";
    }
    return rule.endpointPort;
}

/*
 * rule_action — see rule_text.h.
 */
NSString *
rule_action(Rule *rule)
{
    return rule.action.integerValue == RULE_STATE_ALLOW ? @"Allow" : @"Block";
}

/*
 * rule_origin — see rule_text.h.
 */
NSString *
rule_origin(Rule *rule)
{
    switch (rule.type.integerValue) {
    case RULE_TYPE_DEFAULT:
        return @"macOS needs it";
    case RULE_TYPE_APPLE:
        return @"Apple program";
    case RULE_TYPE_BASELINE:
        return @"Already installed";
    case RULE_TYPE_USER:
        return @"You";
    case RULE_TYPE_PASSIVE:
        return @"Passive mode";
    default:
        return @"Unknown";
    }
}

/*
 * rule_created — see rule_text.h.
 */
NSString *
rule_created(Rule *rule)
{
    return rule.creation == nil ? @"" : shared_ui_format_date((int64_t)rule.creation.timeIntervalSince1970,
                                                              shared_ui_date_list);
}

/*
 * rule_tooltip — see rule_text.h.
 */
NSString *
rule_tooltip(Rule *rule)
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    if (!rule.isGlobal.boolValue && rule.path != nil) {
        [lines addObject:rule.path];
    }
    switch (rule.isEndpointAddrRegex) {
    case EndpointTypeRegex:
        [lines addObject:@"The address is a regular expression."];
        break;
    case EndpointTypeCIDR:
        [lines addObject:@"The address is a range."];
        break;
    case EndpointTypeGlob:
        [lines addObject:@"The address is a pattern: * stands for anything."];
        break;
    case EndpointTypeExact:
        break;
    }
    if (rule.scope != nil && rule.scope.integerValue == ACTION_SCOPE_PROCESS_TREE) {
        [lines addObject:@"It covers the programs this one starts, too."];
    }
    if (rule.isTemporary) {
        [lines addObject:[NSString stringWithFormat:@"It ends when process %@ quits.", rule.pid]];
    }
    if (rule.expiration != nil) {
        [lines addObject:[@"It ends " stringByAppendingString:
                             shared_ui_format_date((int64_t)rule.expiration.timeIntervalSince1970,
                                                   shared_ui_date_list)]];
    }
    if (rule.isDisabled.boolValue) {
        [lines addObject:@"It is switched off."];
    }
    return [lines componentsJoinedByString:@"\n"];
}

/*
 * signing_text — see rule_text.h.
 */
NSString *
signing_text(NSDictionary *info)
{
    NSString *authority = [info[KEY_CS_AUTHS] firstObject];

    if (info[KEY_CS_STATUS] == nil) {
        return @"Unknown";
    }
    if ([info[KEY_CS_STATUS] intValue] == errSecCSUnsigned) {
        return @"Not signed";
    }
    if ([info[KEY_CS_STATUS] intValue] != noErr) {
        return [NSString stringWithFormat:@"The signature is not valid (error %@)", info[KEY_CS_STATUS]];
    }
    switch ([info[KEY_CS_SIGNER] intValue]) {
    case Apple:
        return @"Apple";
    case AppStore:
        return @"Mac App Store";
    case AdHoc:
        return @"Signed without a certificate";
    default:
        return authority ?: @"An unknown certificate";
    }
}

/*
 * alert_endpoint — see rule_text.h.
 */
NSString *
alert_endpoint(NSDictionary *alert)
{
    NSString *host = alert[KEY_URL] == nil ? nil : [NSURL URLWithString:alert[KEY_URL]].host;

    return host ?: alert[KEY_HOST_NAME] ?: alert[KEY_HOST] ?: @"unknown";
}

/*
 * alert_connection — see rule_text.h.
 */
NSString *
alert_connection(NSDictionary *alert)
{
    int protocol = [alert[KEY_PROTOCOL] intValue];
    NSString *name = protocol == IPPROTO_TCP ? @"TCP"
                   : protocol == IPPROTO_UDP ? @"UDP"
                   : [NSString stringWithFormat:@"protocol %d", protocol];

    return [NSString stringWithFormat:@"%@ (%@)", alert[KEY_ENDPOINT_PORT] ?: @"unknown", name];
}

/*
 * alert_process — see rule_text.h.
 */
NSString *
alert_process(NSDictionary *alert)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSArray<NSDictionary *> *ancestors = alert[KEY_PROCESS_ANCESTORS];   /* the oldest first, itself last */

    for (NSInteger i = (NSInteger)ancestors.count - 2; i >= 0; i--) {
        [names addObject:ancestors[(NSUInteger)i][KEY_PROCESS_NAME] ?: @"unknown"];
    }
    if (names.count == 0) {
        return [alert[KEY_PROCESS_ID] stringValue] ?: @"unknown";
    }
    return [NSString stringWithFormat:@"%@, started by %@", alert[KEY_PROCESS_ID],
                                      [names componentsJoinedByString:@", "]];
}

/*
 * alert_arguments — see rule_text.h.
 */
NSString *
alert_arguments(NSDictionary *alert)
{
    NSArray<NSString *> *arguments = alert[KEY_PROCESS_ARGS];

    if (arguments == nil) {
        return @"Unknown";
    }
    if (arguments.count < 2) {
        return @"None";
    }
    return [[arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)] componentsJoinedByString:@" "];
}

/*
 * alert_answer — see rule_text.h.
 */
NSDictionary *
alert_answer(NSDictionary *alert, BOOL allow, NSInteger scope, RuleDurationTag duration, NSInteger minutes)
{
    NSMutableDictionary *answer = [alert mutableCopy];

    answer[KEY_TYPE] = @(RULE_TYPE_USER);
    answer[KEY_USER_ID] = @(getuid());
    answer[KEY_ACTION] = @(allow ? RULE_STATE_ALLOW : RULE_STATE_BLOCK);
    answer[KEY_SCOPE] = @(scope);
    answer[KEY_DURATION] = @(duration);
    answer[KEY_ENDPOINT_ADDR] = alert_endpoint(alert);
    if (duration == RuleDurationCustom) {
        answer[KEY_DURATION_EXPIRATION] = [NSDate dateWithTimeIntervalSinceNow:minutes * 60.0];
    }
    return answer;
}
