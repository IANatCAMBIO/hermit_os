/*
 * approval_test.m — approving, being told of changes, and tampering with the
 * approved state.
 */
#import "fakes.h"

/*
 * write_setting — write to the database behind Audit's back.
 *
 * Inputs:
 *   value — the approved state's new value; NULL removes it
 */
static void
write_setting(const char *value)
{
    shared_db *db = shared_db_open_existing(getenv("HERMIT_SHARED_DB"), NULL);

    check(shared_settings_set(db, SHARED_SETTING_AUDIT_BASELINE, value, NULL) == 0, "tampering: written");
    shared_db_close(db);
}

/*
 * main — run the test.
 */
int
main(void)
{
    @autoreleasepool {
        fake_client *client = [[fake_client alloc] init_with_socket:@"/nowhere"];
        fake_approver *signer = [[fake_approver alloc] init];
        monitor *watcher = [[monitor alloc] init_with_client:client approver:signer];
        NSMutableArray<NSString *> *alerts = [NSMutableArray array];
        __block NSError *answer = nil;
        __block BOOL answered = NO;
        void (^done)(NSError *) = ^(NSError *error) {
            answer = error;
            answered = YES;
        };
        NSString *stored = nil, *why = nil;

        make_database();
        watcher.changed = ^{ };
        watcher.alert = ^(NSString *title, NSString *text) {
            [alerts addObject:title];
        };
        client.records = calm_records;
        [watcher start];
        check(wait_for_state(watcher, monitor_unapproved), "first: nothing is approved");
        check([watcher can_approve] && alerts.count == 0, "first: and nothing to be told of");

        signer.refuses = YES;
        [watcher approve:done];
        check(answered && answer.code == NSUserCancelledError, "approving: the user says no");
        signer.refuses = NO;
        answered = NO;
        [watcher approve:done];
        check(check_pump(&answered, 5) && answer == nil, "approving: done");
        check(wait_for_state(watcher, monitor_clean) && [watcher can_approve],
              "approving: all is well, and it can be done again");

        client.records = upset_records;
        client.heard(@"dirty", @"");
        check(wait_for_state(watcher, monitor_changed), "change: noticed");
        check(watcher.changed_count == upset_changes && alerts.count == 1, "change: told of, in one notice");
        [watcher check];
        check_spin(0.3);
        check(alerts.count == 1, "change: once");
        client.records = calm_records;
        [watcher check];
        check(wait_for_state(watcher, monitor_clean), "change: undone");

        client.heard(@"event", @"1\tinject\t/bin/zsh\tput x into y");
        check(alerts.count == 2 && watcher.events.count == 0, "events: told of, not kept without a window");
        client.history = @"1\tinject\t/bin/zsh\tput x into y\n2\tchange\ta\tb\n";
        watcher.keeps_events = YES;
        check(watcher.events.count == 2, "events: the log, for a window");

        baseline_setting(SHARED_SETTING_AUDIT_BASELINE, &stored, &why);
        write_setting([stored stringByReplacingOccurrencesOfString:@"1111" withString:@"3333"].UTF8String);
        [watcher check];
        check(wait_for_state(watcher, monitor_forged) && alerts.count == 3, "tampering: an altered state");
        write_setting(stored.UTF8String);
        [watcher check];
        check(wait_for_state(watcher, monitor_clean), "tampering: put back");
        write_setting(NULL);
        [watcher check];
        check(wait_for_state(watcher, monitor_forged) && alerts.count == 4, "tampering: a removed state");

        client.connection_changed(NO);
        check(watcher.state == monitor_no_helper && alerts.count == 5, "helper: gone, and told of");
    }
    return check_result();
}
