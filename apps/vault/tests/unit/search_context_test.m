/*
 * search_context_test — which fields are searched is remembered; what was
 * searched for, which can be a password, is not stored.
 */

#import "check.h"
#import "MPEntrySearchContext.h"
#import "MPSettingsHelper.h"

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

        MPEntrySearchContext *context = [MPEntrySearchContext userContext];
        context.searchString = @"hunter2-secret";
        context.searchFlags  = MPEntrySearchPasswords;

        NSData *stored = [NSUserDefaults.standardUserDefaults dataForKey:kMPSettingsKeyEntrySearchFilterContext];
        check(stored != nil, @"search: the fields searched are stored");
        check([stored rangeOfData:[@"hunter2-secret" dataUsingEncoding:NSUTF8StringEncoding]
                          options:0
                            range:NSMakeRange(0, stored.length)].location == NSNotFound,
              @"search: the text searched for is not");

        MPEntrySearchContext *next = [MPEntrySearchContext userContext];
        check(next.searchFlags == MPEntrySearchPasswords && next.searchString == nil,
              @"search: the next search has the fields and no text");
        return check_result();
    }
}
