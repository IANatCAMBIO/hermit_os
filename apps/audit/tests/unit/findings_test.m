/*
 * findings_test.m — records compared, events read, paths told apart.
 */
#import "fakes.h"

#include "record_text.h"
#include "watch_list.h"

/*
 * change_of — a finding's change, by its name.
 *
 * Inputs:
 *   findings — the findings
 *   name     — the name
 *
 * Output: the change, or nil without such a finding.
 */
static NSString *
change_of(NSArray<finding *> *findings, NSString *name)
{
    for (finding *entry in findings) {
        if ([entry.name isEqualToString:name]) {
            return entry.change;
        }
    }
    return nil;
}

/*
 * test_findings — which differences are changes.
 */
static void
test_findings(void)
{
    NSArray<finding *> *findings = baseline_findings(calm_records, upset_records);
    NSUInteger changed = 0;

    for (finding *entry in findings) {
        changed += entry.changed;
    }
    check(changed == upset_changes, "findings: how many");
    check_str(change_of(findings, @"SIP: system files"), @"Changed", @"findings: a setting");
    check_str(change_of(findings, @"Gatekeeper"), @"", @"findings: one that is the same");
    check_str(change_of(findings, @"/private/etc/sudoers"), @"Changed", @"findings: a file");
    check_str(change_of(findings, @"/Library/LaunchDaemons/com.new%09.plist"), @"New", @"findings: a new file");
    check_str(change_of(findings, @"/Library/LaunchDaemons/com.example.plist"), @"Gone", @"findings: a file gone");
    check_str(change_of(findings, @"/Applications/Example.app"), @"Changed", @"findings: another signer");
    check_str(change_of(findings, @"/Applications/Added.app"), @"", @"findings: a new app is no change");
    check_str(change_of(findings, @"com.example.shield"), @"Gone", @"findings: a program that stopped");
    for (finding *entry in baseline_findings(nil, upset_records)) {
        check(!entry.changed, "findings: nothing approved, nothing changed");
    }
}

/*
 * test_events — an event from its record.
 */
static void
test_events(void)
{
    audit_event *event = [audit_event event_with_record:@"1798531200\tinject\t/bin/zsh (Apple)\tput /tmp/a%09b into x"];

    check_str(event.title, @"Library injected", @"events: in words");
    check_str(event.detail, @"put /tmp/a\tb into x", @"events: unescaped");
    check(event.alerts, "events: worth a notification");
    check(![audit_event event_with_record:@"1\tchange\ta\tb"].alerts, "events: a changed file is not");
    check([audit_event event_with_record:@"1\tinject"] == nil, "events: half of one");
}

/*
 * test_paths — how paths are watched, and which libraries are Ammonia's.
 */
static void
test_paths(void)
{
    static const char good[] = "/private/var/ammonia/core/libopener.dylib";
    static const char mixed[] = "/private/var/ammonia/core/libopener.dylib:/tmp/evil.dylib";
    static const char upward[] = "/private/var/ammonia/core/../../../../tmp/evil.dylib";

    check(watch_kind_of("/private/etc/sudoers") == watch_file, "paths: a file");
    check(watch_kind_of("/private/etc/sudoers.txt") == watch_none, "paths: one named like it");
    check(watch_kind_of("/Library/LaunchDaemons/a.plist") == watch_tree, "paths: in a folder");
    check(watch_kind_of("/Library/LaunchDaemonsX/a.plist") == watch_none, "paths: in one named like it");
    check(watch_kind_of("/Library/Apple/System/x") == watch_guarded, "paths: macOS's own");
    check(watch_kind_of("/private/var/ammonia/core/infect.log") == watch_none, "paths: a log");
    check(watch_is_loader(good, sizeof good - 1), "loader: Ammonia");
    check(!watch_is_loader(mixed, sizeof mixed - 1), "loader: with company");
    check(!watch_is_loader(upward, sizeof upward - 1), "loader: a way out of its folder");
}

/*
 * test_text — a name cannot forge a record.
 */
static void
test_text(void)
{
    record_text text = { 0 };

    RECORD_ADD(&text, "file", "/a\tb\nc%", "x");
    check_str(text.bytes, "file\t/a%09b%0Ac%25\tx\n", "text: escaped");
    check_str(audit_plain_text(@"/a%09b%0Ac%25"), @"/a\tb\nc%", @"text: and back");
    free(text.bytes);
}

/*
 * main — run them all.
 */
int
main(void)
{
    @autoreleasepool {
        test_findings();
        test_events();
        test_paths();
        test_text();
    }
    return check_result();
}
