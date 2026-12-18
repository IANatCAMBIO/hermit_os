/*
 * key_mapper_test — MPKeyMapper goes full circle on the current keyboard
 * layout: for each single-character test string, the key (and modifiers)
 * it maps the character to maps back to the same character.  Going full
 * circle keeps the check independent of which layout the Mac has.
 * MacPass's MPTestKeyMapper.
 */

#import "check.h"
#import "MPKeyMapper.h"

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

        NSString *test = @"aB(]©®@ﬂ~±»";
        [test enumerateSubstringsInRange:NSMakeRange(0, test.length)
                                 options:NSStringEnumerationByComposedCharacterSequences
                              usingBlock:^(NSString *substring, NSRange range, NSRange enclosing, BOOL *stop) {
            /* Only characters of one UTF-16 unit have a key. */
            if (substring.length == 1) {
                MPModifiedKey key = [MPKeyMapper modifiedKeyForCharacter:substring];
                check_str([MPKeyMapper stringForModifiedKey:key], substring,
                          [NSString stringWithFormat:@"\"%@\" maps to a key and back", substring]);
            }
        }];

        return check_result();
    }
}
