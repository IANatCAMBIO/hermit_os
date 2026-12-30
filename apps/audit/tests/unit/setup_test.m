/*
 * setup_test.m — what the setup checklist says about how things are.
 */
#import "setup.h"

#include "test_check.h"
#include "watch_events.h"

/* The steps' places in the list. */
enum { at_certificate, at_helper, at_running, at_access, at_approving, at_approved, at_notices, at_login };

/*
 * all_good — a Mac with everything in place.
 *
 * Output: the facts.
 */
static setup_facts *
all_good(void)
{
    setup_facts *facts = [[setup_facts alloc] init];

    facts.certificate = certificate_good;
    facts.certificate_name = @"Audit Dev";
    facts.certificate_ends = [NSDate dateWithTimeIntervalSinceNow:86400];
    facts.helper = helper_good;
    facts.state = monitor_clean;
    facts.watching = @WATCH_ON;
    facts.approved_at = [NSDate date];
    facts.notices = shared_notice_allowed;
    facts.notices_wanted = YES;
    facts.at_login = YES;
    return facts;
}

/*
 * check_step — check one step of a checklist, and that it alone is not done.
 *
 * Inputs:
 *   facts  — how things are
 *   place  — the step's place
 *   state  — what it should be
 *   action — what its button should do
 *   what   — the check's name
 */
static void
check_step(setup_facts *facts, NSUInteger place, setup_state state, setup_action action, NSString *what)
{
    NSArray<setup_step *> *steps = setup_steps(facts);

    check(steps.count == setup_step_count, "as many steps as ever");
    for (NSUInteger i = 0; i < steps.count; i++) {
        check(i == place ? steps[i].state == state && steps[i].action == action && steps[i].detail.length > 0
                         : steps[i].state == setup_done, what);
        check((steps[i].action == setup_action_copy) == (steps[i].command.length > 0), what);
    }
}

/*
 * main — run them all.
 */
int
main(void)
{
    @autoreleasepool {
        setup_facts *facts = all_good();

        check_step(facts, setup_step_count, setup_done, setup_action_none, @"all in place");
        check_str(setup_summary(setup_steps(facts)), @"Everything Audit needs is in place.", @"summary: all in place");

        facts.certificate = certificate_none;
        check_step(facts, at_certificate, setup_needed, setup_action_copy, @"certificate: none");
        facts.certificate = certificate_untrusted;
        check_step(facts, at_certificate, setup_needed, setup_action_keychain, @"certificate: untrusted");
        facts.certificate = certificate_expired;
        check_step(facts, at_certificate, setup_needed, setup_action_keychain, @"certificate: expired");

        for (setup_helper helper = helper_missing; helper < helper_good; helper++) {
            facts = all_good();
            facts.helper = helper;
            check_step(facts, at_helper, setup_needed, setup_action_copy, @"helper: not as it should be");
        }

        facts = all_good();
        facts.watching = @WATCH_NOT_PERMITTED;
        check_step(facts, at_access, setup_needed, setup_action_access, @"access: not given");
        facts.watching = @WATCH_NOT_ENTITLED;
        check_step(facts, at_access, setup_needed, setup_action_none, @"access: the signature is refused");
        facts.watching = @WATCH_FAILED;
        check_step(facts, at_access, setup_needed, setup_action_copy, @"access: did not start");

        facts = all_good();
        facts.database_problem = @"No database.";
        check_step(facts, at_approving, setup_needed, setup_action_none, @"approving: no database");
        facts.database_problem = nil;
        facts.confirm_problem = @"No password is set.";
        check_step(facts, at_approving, setup_needed, setup_action_none, @"approving: nothing to confirm with");

        facts = all_good();
        facts.state = monitor_unapproved;
        check_step(facts, at_approved, setup_needed, setup_action_review, @"approved: not yet");
        check_str(setup_summary(setup_steps(facts)), @"1 step is left before Audit is set up.", @"summary: one left");
        facts.state = monitor_forged;
        check_step(facts, at_approved, setup_needed, setup_action_review, @"approved: tampered with");
        facts.state = monitor_changed;
        check_step(facts, setup_step_count, setup_done, setup_action_none, @"approved: a change is no setup matter");

        facts = all_good();
        facts.notices = shared_notice_undecided;
        check_step(facts, at_notices, setup_needed, setup_action_ask_notices, @"notifications: not asked");
        facts.notices = shared_notice_refused;
        check_step(facts, at_notices, setup_needed, setup_action_notices, @"notifications: refused");
        facts.notices_wanted = NO;
        check_step(facts, at_notices, setup_advised, setup_action_general, @"notifications: not wanted");

        facts = all_good();
        facts.at_login = NO;
        check_step(facts, at_login, setup_advised, setup_action_general, @"login: advised only");
        check_str(setup_summary(setup_steps(facts)),
                  @"Everything Audit needs is in place. There is still a suggestion.", @"summary: a suggestion");

        facts = all_good();
        facts.state = monitor_no_helper;
        facts.watching = nil;
        facts.helper = helper_missing;
        check(setup_steps(facts)[at_running].state == setup_waiting && setup_steps(facts)[at_access].state == setup_waiting &&
              setup_steps(facts)[at_approved].state == setup_waiting, "no helper: what depends on it waits");
        facts.helper = helper_good;
        check(setup_steps(facts)[at_running].state == setup_needed, "no helper: installed, but it does not run");
    }
    return check_result();
}
