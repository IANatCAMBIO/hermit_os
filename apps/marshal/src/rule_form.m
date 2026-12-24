/*
 * rule_form.m — see rule_form.h.
 */
#import "rule_form.h"

#import "consts.h"
#import "utilities.h"

static const NSInteger port_max = 65535;

/*
 * program_path — the program as the engine compares it: an app's executable,
 * a folder with a slash and a star after it.
 *
 * Inputs:
 *   program — what was typed, not blank
 *   problem — receives a line for the user when it is refused
 *
 * Output:
 *   the path, or nil.
 */
static NSString *
program_path(NSString *program, NSString **problem)
{
    NSString *path = program.stringByExpandingTildeInPath;
    BOOL is_folder = NO;

    if ([path hasSuffix:VALUE_ANY]) {
        return path;
    }
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&is_folder]) {
        *problem = @"There is no program at that path.";
        return nil;
    }
    if (!is_folder) {
        return path;
    }
    return [NSBundle bundleWithPath:path].executablePath == nil ? [path stringByAppendingPathComponent:VALUE_ANY]
                                                                 : getBundleExecutable(path);
}

/*
 * address_type — how an address is matched.
 *
 * Inputs:
 *   address  — the address, not blank
 *   is_regex — whether the user says it is a regular expression
 *   problem  — receives a line for the user when it is refused
 *
 * Output:
 *   the type, or -1.
 */
static NSInteger
address_type(NSString *address, BOOL is_regex, NSString **problem)
{
    if (is_regex) {
        if ([NSRegularExpression regularExpressionWithPattern:address options:0 error:NULL] == nil) {
            *problem = @"The address is not a valid regular expression.";
            return -1;
        }
        return EndpointTypeRegex;
    }
    if ([address isEqualToString:VALUE_ANY]) {
        return EndpointTypeExact;
    }
    if ([address containsString:VALUE_ANY]) {
        return EndpointTypeGlob;
    }
    if (isAddressRange(address)) {
        return EndpointTypeCIDR;
    }
    if ([address containsString:@"/"]) {
        *problem = @"Type a host or an address without https:// or a path, or a range such as 10.0.0.0/8.";
        return -1;
    }
    return EndpointTypeExact;
}

/*
 * rule_form_info — see rule_form.h.
 */
NSDictionary *
rule_form_info(NSString *program, NSString *address, BOOL is_regex, NSString *port, BOOL allow, NSString **problem)
{
    NSCharacterSet *blank = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSInteger number;
    NSInteger type;
    NSString *path;

    program = [program stringByTrimmingCharactersInSet:blank];
    address = [address stringByTrimmingCharactersInSet:blank];
    port = [port stringByTrimmingCharactersInSet:blank];
    if (program.length == 0) {
        *problem = @"Choose a program, or type * for every program.";
        return nil;
    }
    path = program_path(program, problem);
    if (path == nil) {
        return nil;
    }
    address = address.length == 0 ? VALUE_ANY : address;
    type = address_type(address, is_regex, problem);
    if (type < 0) {
        return nil;
    }
    port = port.length == 0 ? VALUE_ANY : port;
    if (![port isEqualToString:VALUE_ANY]) {
        number = port.integerValue;
        if (number < 1 || number > port_max || ![port isEqualToString:@(number).stringValue]) {
            *problem = @"The port is a number from 1 to 65535.";
            return nil;
        }
    }
    return @{
        KEY_PATH : path,
        KEY_ENDPOINT_ADDR : address,
        KEY_ENDPOINT_ADDR_IS_REGEX : @(type),
        KEY_ENDPOINT_PORT : port,
        KEY_TYPE : @(RULE_TYPE_USER),
        KEY_ACTION : @(allow ? RULE_STATE_ALLOW : RULE_STATE_BLOCK),
    };
}
