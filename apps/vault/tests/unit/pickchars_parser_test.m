/*
 * pickchars_parser_test — MPPickcharsParser, which reads the options of a
 * {PICKCHARS:...} placeholder and turns picked characters into what
 * Auto-Type types: valid options are read, invalid ones fall back to the
 * defaults, and down-arrow conversion presses {DOWN} once per digit value
 * (a letter counts by its place in the alphabet), plus the checkbox offset
 * per character.  MacPass's MPTestPickcharsParser.
 */

#import "check.h"
#import "MPPickcharsParser.h"
#import "MPPickcharsParser_Private.h"

/*
 * downs — a run of {DOWN} key presses.
 *
 * Inputs:
 *   count — how many
 *
 * Output: the Auto-Type text for them.
 */
static NSString *
downs(NSUInteger count)
{
    return [@"" stringByPaddingToLength:count * 6 withString:@"{DOWN}" startingAtIndex:0];
}

/*
 * check_valid_options — options as KeePass writes them are all read.
 *
 * Inputs: none
 * Output: none
 */
static void
check_valid_options(void)
{
    MPPickcharsParser *parser =
        [[MPPickcharsParser alloc] initWithOptions:@"Count=10,Hide=false,Conv=D,Conv-Offset=11,Conv-Fmt=0?aA"];

    check(parser.pickCount == 10, @"valid options: Count=10 picks 10");
    check(!parser.hideCharacters, @"valid options: Hide=false shows the characters");
    check(parser.convertToDownArrows, @"valid options: Conv=D converts to down arrows");
    check(parser.checkboxOffset == 11, @"valid options: Conv-Offset=11 is read");
}

/*
 * check_invalid_options — invalid options fall back to the defaults.
 *
 * Inputs: none
 * Output: none
 */
static void
check_invalid_options(void)
{
    MPPickcharsParser *parser =
        [[MPPickcharsParser alloc] initWithOptions:@"Count=-10,Hide=whatever,Con=D,Conv-Offset=20,Conv-Fmt=1A"];

    check(parser.pickCount == 0, @"invalid options: a negative count picks without limit (0)");
    check(parser.hideCharacters, @"invalid options: an invalid Hide keeps the default, hidden");
    check(!parser.convertToDownArrows, @"invalid options: a misspelt Conv keeps the default, no conversion");
    check(parser.checkboxOffset == 20, @"invalid options: Conv-Offset=20 is still read");
}

/*
 * check_down_arrows — picked characters become {DOWN} presses.
 *
 * Inputs: none
 * Output: none
 */
static void
check_down_arrows(void)
{
    MPPickcharsParser *parser = [[MPPickcharsParser alloc] init];
    parser.convertToDownArrows = YES;

    check_str([parser processPickedString:@"105"], downs(6), @"down arrows: 105 is 1 + 0 + 5 presses");
    check_str([parser processPickedString:@"ccb"], downs(5), @"down arrows: ccb is 2 + 2 + 1 presses");
    check_str([parser processPickedString:@"CCB"], downs(5), @"down arrows: CCB counts as ccb");
    parser.checkboxOffset = 2;
    check_str([parser processPickedString:@"105"], downs(12), @"down arrows: offset 2 adds 2 per character to 105");
    check_str([parser processPickedString:@"ccb"], downs(11), @"down arrows: offset 2 adds 2 per character to ccb");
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
        check_valid_options();
        check_invalid_options();
        check_down_arrows();
        return check_result();
    }
}
