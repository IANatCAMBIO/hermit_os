/*
 * password_generator_test — the password generator (Password Creator and
 * the inspector's generate button use NSString+MPPasswordCreation)
 * honours its options: the length, the character classes chosen and no
 * others, "ensure occurrence" putting at least one of each chosen class
 * in, custom characters, the minimum length those need, and the entropy
 * shown growing with the length.
 */

#import "check.h"
#import "NSString+MPPasswordCreation.h"

#define GENERATIONS 200

/*
 * only_from — whether every character of a string comes from a set.
 *
 * Inputs:
 *   string — the string
 *   set    — the allowed characters
 *
 * Output: YES when none falls outside the set.
 */
static BOOL
only_from(NSString *string, NSCharacterSet *set)
{
    return [string rangeOfCharacterFromSet:set.invertedSet].location == NSNotFound;
}

/*
 * has_any — whether a string holds at least one character of a set.
 *
 * Inputs:
 *   string — the string
 *   set    — the characters
 *
 * Output: YES when one is there.
 */
static BOOL
has_any(NSString *string, NSCharacterSet *set)
{
    return [string rangeOfCharacterFromSet:set].location != NSNotFound;
}

/*
 * check_classes — passwords from one set of options, generated many times:
 * the right length, only the allowed characters, and (when asked) one of
 * each chosen class.
 *
 * Inputs:
 *   flags   — the character classes
 *   custom  — custom characters, or nil
 *   ensure  — whether each class must occur
 *   length  — the length asked for
 *   allowed — every character the options allow
 *   label   — what to call the options in the messages
 *
 * Output: none
 */
static void
check_classes(MPPasswordCharacterFlags flags, NSString *custom, BOOL ensure, NSUInteger length,
              NSCharacterSet *allowed, NSString *label)
{
    NSDictionary<NSNumber *, NSCharacterSet *> *classes = @{
        @(MPPasswordCharactersUpperCase) : [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ"],
        @(MPPasswordCharactersLowerCase) : [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"],
        @(MPPasswordCharactersNumbers)   : [NSCharacterSet decimalDigitCharacterSet],
    };
    BOOL right_length = YES, only_allowed = YES, each_class = YES;

    for (int i = 0; i < GENERATIONS; i++) {
        NSString *password = [NSString passwordWithCharactersets:flags withCustomCharacters:custom
                                                 ensureOccurence:ensure length:length];
        right_length = right_length && password.length == length;
        only_allowed = only_allowed && only_from(password, allowed);
        for (NSNumber *flag in classes) {
            if (ensure && (flags & flag.unsignedIntegerValue)) {
                each_class = each_class && has_any(password, classes[flag]);
            }
        }
        if (ensure && custom.length > 0) {
            each_class = each_class && has_any(password, [NSCharacterSet characterSetWithCharactersInString:custom]);
        }
    }
    check(right_length, [NSString stringWithFormat:@"%@: every password is %lu characters", label, (unsigned long)length]);
    check(only_allowed, [NSString stringWithFormat:@"%@: only the chosen characters are used", label]);
    if (ensure) {
        check(each_class, [NSString stringWithFormat:@"%@: each chosen class occurs in every password", label]);
    }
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

        NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
        NSCharacterSet *lower  = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"];
        NSMutableCharacterSet *upper_digits =
            [NSMutableCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ"];
        [upper_digits formUnionWithCharacterSet:digits];
        NSMutableCharacterSet *lower_custom = [lower mutableCopy];
        [lower_custom addCharactersInString:@"#%"];

        check_classes(MPPasswordCharactersNumbers, nil, NO, 8, digits, @"numbers only, 8");
        check_classes(MPPasswordCharactersLowerCase, nil, NO, 64, lower, @"lower case only, 64");
        check_classes(MPPasswordCharactersUpperCase | MPPasswordCharactersNumbers, nil, YES, 6, upper_digits,
                      @"upper case and numbers, ensured, 6");
        check_classes(MPPasswordCharactersLowerCase, @"#%", YES, 12, lower_custom,
                      @"lower case and custom #%, ensured, 12");

        check(only_from([NSString passwordFromString:@"xyz" length:30],
                        [NSCharacterSet characterSetWithCharactersInString:@"xyz"])
                  && [NSString passwordFromString:@"xyz" length:30].length == 30,
              @"from a string: 30 characters, all from that string");
        check([NSString minimumPasswordLengthWithCharacterSet:MPPasswordCharactersAll customCharacters:@""
                                              ensureOccurance:YES] >= 4,
              @"minimum length: ensuring all four classes needs at least 4 characters");

        NSString *short_password = [NSString passwordWithCharactersets:MPPasswordCharactersAll withCustomCharacters:nil
                                                       ensureOccurence:NO length:8];
        NSString *long_password  = [NSString passwordWithCharactersets:MPPasswordCharactersAll withCustomCharacters:nil
                                                       ensureOccurence:NO length:32];
        CGFloat short_bits = [short_password entropyWhithCharacterSet:MPPasswordCharactersAll customCharacters:@""
                                                      ensureOccurance:NO];
        CGFloat long_bits  = [long_password entropyWhithCharacterSet:MPPasswordCharactersAll customCharacters:@""
                                                     ensureOccurance:NO];
        check(short_bits > 0 && long_bits > short_bits * 3.5,
              [NSString stringWithFormat:@"entropy: grows with the length (8: %.0f bits, 32: %.0f bits)", short_bits,
                                         long_bits]);

        NSString *first  = [NSString passwordWithCharactersets:MPPasswordCharactersAll withCustomCharacters:nil
                                               ensureOccurence:NO length:20];
        NSString *second = [NSString passwordWithCharactersets:MPPasswordCharactersAll withCustomCharacters:nil
                                               ensureOccurence:NO length:20];
        check(![first isEqualToString:second], @"two passwords generated in a row differ");

        return check_result();
    }
}
