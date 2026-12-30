/*
 * memory_test.m — what one audit knows of those before it: what was stored
 * can be anything, and what only root can read is not in it.
 */
#import "audit_memory.h"

#include "fakes.h"

/*
 * made — an issue.
 *
 * Inputs:
 *   row_id — its row_id
 *   found  — what was found
 *
 * Output: the issue.
 */
static issue *
made(NSString *row_id, NSString *found)
{
    issue *entry = [[issue alloc] init];

    entry.row_id = row_id;
    entry.title = row_id;
    entry.found = found;
    entry.why = @"w";
    entry.fix = @"f";
    return entry;
}

/*
 * main — run the test.
 */
int
main(void)
{
    @autoreleasepool {
        NSArray<finding *> *findings = baseline_findings(nil, calm_records);
        finding *app = findings.lastObject;
        audit_memory *memory = [[audit_memory alloc] init], *next = [[audit_memory alloc] init];
        issue *secret = made(@"file\t/private/etc/sudoers", @"password"), *line = made(@"file\t/etc/x\tline", @"l");
        NSString *stored;

        secret.guarded = YES;
        [memory keep:@[ secret, line, made(@"service\ta", @"on") ] unseen:@[] findings:findings];
        app.advice_level = advice_check;
        app.advice = @"look";
        check([memory flag_for:app] != nil && memory.flags_changed, "a flag: raised");
        stored = memory.text;
        check(![stored containsString:@"password"], "stored: not what only root can read");

        [next recall:stored];
        check([next keep:@[] unseen:@[ @"service", @"file\t/etc/x" ] findings:findings].count == 2, "recalled: by their beginning");
        check([next keep:@[] unseen:@[ @"serv" ] findings:findings].count == 0, "looked at: gone");
        app.advice_level = advice_fine;
        check([next flag_for:app].level == advice_check, "a flag: stands for the same thing");
        app.current = @"signed by another";
        app.advice_level = advice_none;
        check([next flag_for:app] != nil, "a flag: stands until Claude has looked again");
        app.advice_level = advice_fine;
        check([next flag_for:app] == nil, "a flag: gone once it has");

        for (NSString *text in @[ @"", @"nonsense", @"[]", @"{\"found\":3,\"flags\":[],\"listed\":\"\"}",
                                  @"{\"found\":[1,{\"row\":2}],\"flags\":{\"a\":4,\"b\":{\"level\":\"x\"}},\"listed\":{\"c\":5}}" ]) {
            audit_memory *odd = [[audit_memory alloc] init];

            [odd recall:text];
            check([odd keep:@[] unseen:@[ @"" ] findings:findings].count == 0 && [odd settle:@[]].count == 0,
                  [@"stored nonsense: " stringByAppendingString:text]);
        }
    }
    return check_result();
}
