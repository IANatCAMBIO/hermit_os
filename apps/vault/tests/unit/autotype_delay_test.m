/*
 * autotype_delay_test — the Auto-Type delay commands: {DELAY 200} parses
 * to one local 200 ms delay, {DELAY=200} to one global one, and running a
 * 200 ms delay takes at least 200 ms and finishes.  MacPass's
 * MPTestAutotypeDelay.
 */

#import "check.h"
#import "MPAutotypeCommand.h"
#import "MPAutotypeContext.h"
#import "MPAutotypeDelay.h"

/*
 * check_delay_sequence — a sequence parses to a single delay command.
 *
 * Inputs:
 *   entry    — the entry the sequence is typed for
 *   sequence — the Auto-Type sequence
 *   global   — whether the delay should be a global one
 *
 * Output: none
 */
static void
check_delay_sequence(KPKEntry *entry, NSString *sequence, BOOL global)
{
    MPAutotypeContext *context  = [[MPAutotypeContext alloc] initWithEntry:entry andSequence:sequence];
    NSArray           *commands = [MPAutotypeCommand commandsForContext:context];

    if (!check(commands.count == 1 && [commands.firstObject isKindOfClass:MPAutotypeDelay.class],
               [NSString stringWithFormat:@"%@ is a single delay command", sequence])) {
        return;
    }
    MPAutotypeDelay *delay = commands.firstObject;
    check(delay.delay == 200, [NSString stringWithFormat:@"%@ delays 200 ms", sequence]);
    check(delay.isGlobal == global,
          [NSString stringWithFormat:@"%@ is %@ delay", sequence, global ? @"a global" : @"a local"]);
}

/*
 * check_delay_execution — a 200 ms delay, run on a background queue as
 * Auto-Type runs its commands, finishes and takes at least 200 ms.
 *
 * Inputs: none
 * Output: none
 */
static void
check_delay_execution(void)
{
    MPAutotypeDelay *delay   = [[MPAutotypeDelay alloc] initWithDelay:200];
    CFAbsoluteTime   started = CFAbsoluteTimeGetCurrent();
    __block CFAbsoluteTime finished = 0;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [delay execute];
        dispatch_async(dispatch_get_main_queue(), ^{
            finished = CFAbsoluteTimeGetCurrent();
        });
    });
    check(check_wait(^BOOL {
        return finished > 0;
    }, 2.0), @"a 200 ms delay finishes");
    check(finished - started >= 0.2, [NSString stringWithFormat:@"a 200 ms delay takes at least 200 ms (%.0f ms)",
                                          (finished - started) * 1000]);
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
        entry.title    = @"Title";
        entry.url      = @"www.myurl.com";
        entry.username = @"Username";
        entry.password = @"Password";

        check_delay_sequence(entry, @"{DELAY 200}", NO);
        check_delay_sequence(entry, @"{DELAY=200}", YES);
        check_delay_execution();

        return check_result();
    }
}
