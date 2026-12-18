/*
 * plugin_version_test — MPPluginVersionComparator, which decides whether a
 * plugin's supported host versions (with * wildcards) cover Vault's:
 * characters are classified, version strings split into segments, and
 * versions compare as the plugin repository expects.  MacPass's
 * MPTestPluginVersionComparator.
 */

#import "check.h"
#import "MPPluginVersionComparator.h"

/*
 * check_character_types — each character is classified as a number, a
 * wildcard, a separator or part of a string.
 *
 * Inputs: none
 * Output: none
 */
static void
check_character_types(void)
{
    NSDictionary<NSString *, NSNumber *> *types = @{
        @"1" : @(kMPVersionCharacterTypeNumeric),   @"9" : @(kMPVersionCharacterTypeNumeric),
        @"*" : @(kMPVersionCharacterTypeWildcard),  @"a" : @(kMPVersionCharacterTypeString),
        @"x" : @(kMPVersionCharacterTypeString),    @"Ñ" : @(kMPVersionCharacterTypeString),
        @"." : @(kMPVersionCharacterTypeSeparator), @"-" : @(kMPVersionCharacterTypeSeparator),
        @":" : @(kMPVersionCharacterTypeSeparator), @"!" : @(kMPVersionCharacterTypeSeparator),
    };
    for (NSString *character in types) {
        check([MPPluginVersionComparator typeOfCharacter:character] == types[character].unsignedIntegerValue,
              [NSString stringWithFormat:@"\"%@\" is classified as type %@", character, types[character]]);
    }
}

/*
 * check_splitting — version strings split into their segments.
 *
 * Inputs: none
 * Output: none
 */
static void
check_splitting(void)
{
    NSDictionary<NSString *, NSArray *> *splits = @{
        @"10.1.99"   : @[ @"10", @".", @"1", @".", @"99" ],
        @"0.152"     : @[ @"0", @".", @"152" ],
        @"1.1.1beta" : @[ @"1", @".", @"1", @".", @"1", @"beta" ],
        @"beta2.0"   : @[ @"beta", @"2", @".", @"0" ],
        @"*.*.1"     : @[ @"*", @".", @"*", @".", @"1" ],
        @"1-*"       : @[ @"1", @"-", @"*" ],
        @"1-1-1"     : @[ @"1", @"-", @"1", @"-", @"1" ],
    };
    for (NSString *version in splits) {
        NSArray *got = [MPPluginVersionComparator splitVersionString:version];
        check([got isEqualToArray:splits[version]],
              [NSString stringWithFormat:@"%@ splits into %@", version, [splits[version] componentsJoinedByString:@" "]]);
    }
}

/*
 * check_comparisons — pairs of versions compare as expected.
 *
 * Inputs: none
 * Output: none
 */
static void
check_comparisons(void)
{
    struct {
        NSString          *a;
        NSString          *b;
        NSComparisonResult want;
    } cases[] = {
        { @"", @"", NSOrderedSame },
        { @"*", @"*", NSOrderedSame },
        { @"1.0.1", @"*", NSOrderedSame },
        { @"*", @"1.0.1", NSOrderedSame },
        { @"1.*", @"1.*", NSOrderedSame },
        { @"1.1.*", @"1.1.*", NSOrderedSame },
        { @"1.1.1", @"1.1.1", NSOrderedSame },
        { @"0.10.*", @"0.10.1", NSOrderedSame },
        { @"10.*.1", @"10.99.*", NSOrderedSame },
        { @"0.9.89", @"0.9.89", NSOrderedSame },
        { @"1.*", @"1.*.1", NSOrderedSame },
        { @"1.*.2", @"1.*", NSOrderedSame },
        { @"1.0", @"1", NSOrderedSame },
        { @"1.0", @"1.", NSOrderedSame },
        { @"1.0", @"1.0.0", NSOrderedSame },
        { @"1.0", @"1.0.0.0.0.0.0.0", NSOrderedSame },
        { @"1.0.*", @"1.0", NSOrderedSame },
        { @"0.0.1", @"0.0.2", NSOrderedAscending },
        { @"0.0.1b", @"0.0.1", NSOrderedAscending },
        { @"1.10.10", @"1.12.10", NSOrderedAscending },
        { @"20.0.1", @"20.1.0", NSOrderedAscending },
        { @"1.1.1", @"2.*", NSOrderedAscending },
        { @"1.*", @"2.0.*", NSOrderedAscending },
        { @"2.1.1", @"2.0.0", NSOrderedDescending },
        { @"2.0.0", @"2.0.0b", NSOrderedDescending },
        { @"2.0.0", @"2.0.0.0.0.beta", NSOrderedDescending },
        { @"0.1.1", @"0.1.0", NSOrderedDescending },
        { @"1.2.*", @"1.1.*", NSOrderedDescending },
        { @"2.*", @"1.*", NSOrderedDescending },
    };
    NSArray *names = @[ @"before", @"the same as", @"after" ];

    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        NSComparisonResult got = [MPPluginVersionComparator compareVersion:cases[i].a toVersion:cases[i].b];
        check(got == cases[i].want, [NSString stringWithFormat:@"\"%@\" is %@ \"%@\"", cases[i].a,
                                        names[cases[i].want + 1], cases[i].b]);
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
        check_character_types();
        check_splitting();
        check_comparisons();
        return check_result();
    }
}
