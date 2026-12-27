/*
 * firewall_test.m — the firewall's states, settings, profiles and
 * uninstalling, on the stand-in engine.
 */
#import "firewall.h"

#include "fake_engine.h"
#include "test_check.h"

/*
 * main — run the checks.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    @autoreleasepool {
        fake_engine *engine = [[fake_engine alloc] init];
        fake_filter *filter = [[fake_filter alloc] init];
        firewall *wall = [[firewall alloc] init_with_engine:engine filter:filter];
        __block BOOL done = NO;

        check(wall.state == firewall_off, "off at first");
        filter.refusal = @"no";
        [wall turn_on:nil];
        check(wall.state == firewall_failed && [wall.problem containsString:@"no"], "a refusal is a problem");
        filter.refusal = nil;
        filter.waits = YES;
        [wall turn_on:nil];
        check(wall.state == firewall_waiting, "waits for the user");
        [wall turn_off:^{ done = YES; }];
        check(done && wall.state == firewall_off, "off while it waits");
        filter.waits = NO;
        engine.silent = YES;
        [wall turn_on:nil];
        check(wall.state == firewall_failed, "an extension that does not answer is a problem");
        engine.silent = NO;
        [wall turn_on:@{ PREF_ALLOW_DNS : @YES }];
        check(wall.state == firewall_on && filter.on && wall.problem == nil, "on");
        check([wall flag:PREF_ALLOW_DNS] && ![wall flag:PREF_IS_DISABLED], "with the settings given");
        [wall change:@{ PREF_BLOCK_MODE : @YES }];
        check([wall flag:PREF_BLOCK_MODE], "a setting changes");

        engine.gone_handler();
        check(wall.state == firewall_on && wall.problem == nil, "an extension that is gone is started again");
        engine.gone_handler();
        check(wall.state == firewall_failed && wall.problem != nil, "one that is soon gone again is a problem");
        [wall turn_on:nil];
        check(wall.state == firewall_on, "and can be started again");

        check(firewall_profile_problem(@" ", @[]) != nil, "a profile needs a name");
        check(firewall_profile_problem(@"default", @[]) != nil, "but not the default one's");
        check(firewall_profile_problem(@"a/b", @[]) != nil, "nor a path");
        check(firewall_profile_problem(@"HOME", @[ @"Home" ]) != nil, "nor one there is");
        check(firewall_profile_problem(@"Café", @[ @"Home" ]) == nil, "any other will do");
        [wall add_profile:@"Home" done:^(BOOL ok) { check(ok, "a profile is added"); }];
        check_str(wall.profile, @"Home", @"and used");
        check([wall flag:PREF_BLOCK_MODE], "with the settings in use");
        [wall use_profile:nil done:^(BOOL ok) { check(ok && wall.profile == nil, "back to the default one"); }];
        [wall delete_profile:@"Home" done:^(BOOL ok) { check(ok && wall.profiles.count == 0, "a profile is deleted"); }];

        [wall turn_off:^{}];
        check(wall.state == firewall_off && !filter.on, "off");
        check([engine.preferences[PREF_IS_DISABLED] boolValue], "and the engine told");
        [wall uninstall:^(NSString *problem) { check(problem == nil && engine.deleted, "uninstalled"); }];
    }
    return check_result();
}
