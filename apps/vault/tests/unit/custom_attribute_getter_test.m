/*
 * custom_attribute_getter_test — KPKEntry answers the dynamic getter Vault
 * adds for each custom attribute (MPCustomAttributePropertyPrefix + key,
 * used for bindings and sorting by a custom field): the getter for a
 * known key returns that attribute's value, one for an unknown key nil.
 * MacPass's MPTestCustomAttributeGetter.
 */

#import "check.h"
#import "KPKEntry+MPCustomAttributeProperties.h"

/*
 * attribute_value — call the dynamic getter for a custom attribute, as
 * key-value coding or a binding would.
 *
 * Inputs:
 *   entry — the entry
 *   key   — the attribute's key
 *
 * Output: what the getter returned.
 */
static NSString *
attribute_value(KPKEntry *entry, NSString *key)
{
    SEL        selector = NSSelectorFromString([MPCustomAttributePropertyPrefix stringByAppendingString:key]);
    NSString *(*getter)(id, SEL, NSString *) = (void *)[entry methodForSelector:selector];
    return getter(entry, selector, key);
}

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();

        KPKEntry *entry = [[KPKEntry alloc] init];
        [entry addCustomAttribute:[[KPKAttribute alloc] initWithKey:@"custom1" value:@"value1"]];
        [entry addCustomAttribute:[[KPKAttribute alloc] initWithKey:@"custom2" value:@"value2"]];

        check_str(attribute_value(entry, @"custom1"), @"value1", @"the getter for custom1 returns its value");
        check_str(attribute_value(entry, @"custom2"), @"value2", @"the getter for custom2 returns its value");
        check_str(attribute_value(entry, @"novalidkey"), nil, @"the getter for an unknown key returns nil");

        return check_result();
    }
}
