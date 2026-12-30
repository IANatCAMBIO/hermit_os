/*
 * security_test.m — a security audit of a made-up Mac: what it finds, making
 * exceptions, fixing, and what Claude is told and adds.
 */
#import "security_audit.h"

#include <sys/stat.h>

#include "fakes.h"

/* Explains each issue, and thinks one of the other items is dangerous. */
static NSString *const stand_in =
    @"#!/bin/sh\n"
     "t=$(mktemp \"$HOME/question.XXXXXX\"); cat > \"$t\"\n"
     "echo '['\n"
     "sed -n 's/.*\"i\":\\([0-9]*\\),.*\"title\".*/{\"i\":\\1,\"level\":\"check\",\"note\":\"n\",\"why\":\"w\",\"fix\":\"f\"},/p' \"$t\"\n"
     "sed -n 's/.*\"i\":\\([0-9]*\\),\"item\".*Added.*/{\"i\":\\1,\"level\":\"problem\",\"note\":\"odd\"},/p' \"$t\"\n"
     "echo '{\"i\":0,\"level\":\"none\"}]'\n";

/*
 * encoded — a file's text as checks_protected_command prints it.
 *
 * Inputs:
 *   text — the text
 *
 * Output: it in base64.
 */
static NSString *
encoded(NSString *text)
{
    return [[text dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
}

/*
 * issue_with — the issue whose title has some words.
 *
 * Inputs:
 *   audit — the audit
 *   words — the words
 *
 * Output: the issue, or nil.
 */
static issue *
issue_with(security_audit *audit, NSString *words)
{
    for (issue *entry in audit.issues) {
        if ([entry.title containsString:words]) {
            return entry;
        }
    }
    return nil;
}

/*
 * wait_for_audit — let an audit end.
 *
 * Inputs:
 *   audit — the audit
 *
 * Output: whether it did, in time.
 */
static bool
wait_for_audit(security_audit *audit)
{
    return check_wait(^bool { return !audit.busy; }, 30);
}

/*
 * test_exceptions — they last from one audit to the next, for the very same.
 *
 * Inputs:
 *   audit  — an audit that was run
 *   client — the helper
 */
static void
test_exceptions(security_audit *audit, fake_client *client)
{
    NSUInteger open = audit.open_count;

    [audit except:@[ issue_with(audit, @"does not protect its own files") ] on:YES done:^(NSString *problem) {
        check(problem == nil, "exception: saved");
    }];
    check(check_wait(^bool { return audit.open_count == open - 1; }, 5), "exception: no longer open");
    [audit run:^(NSString *problem) { }];
    check(wait_for_audit(audit) && issue_with(audit, @"does not protect its own files").excepted_at != nil,
          "exception: read back, and still shown");

    [audit except:@[ issue_with(audit, @"sudo") ] on:YES done:^(NSString *problem) { }];
    check(check_wait(^bool { return audit.open_count == open - 2; }, 5), "exception: a file's");
    client.records = [client.records stringByReplacingOccurrencesOfString:@"33333333" withString:@"44444444"];
    [audit run:^(NSString *problem) { }];
    check(wait_for_audit(audit) && issue_with(audit, @"sudo").excepted_at == nil,
          "exception: not for a file that changed since");

    [audit except:audit.issues on:NO done:^(NSString *problem) { }];
    check(check_wait(^bool { return audit.open_count == audit.issues.count; }, 5), "exception: taken back");
}

/*
 * test_claude — asking about the audit.
 *
 * Inputs:
 *   audit — an audit that was run
 */
static void
test_claude(security_audit *audit)
{
    NSString *bin = [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin"];
    NSString *claude = [bin stringByAppendingPathComponent:@"claude"];
    NSUInteger before = audit.issues.count;
    NSMutableString *sent = [NSMutableString string];
    __block BOOL over = NO;
    issue *added;

    [NSFileManager.defaultManager createDirectoryAtPath:bin withIntermediateDirectories:YES attributes:nil error:nil];
    [stand_in writeToFile:claude atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod(claude.fileSystemRepresentation, 0755);
    [audit ask:^BOOL{ return NO; } progress:^(double part) { } done:^(NSString *problem) {
        over = YES;
    }];
    check(check_pump(&over, 30), "Claude: answered");
    check_str(issue_with(audit, @"does not protect its own files").advice, @"n", @"Claude: explains an issue");
    added = issue_with(audit, @"Added");
    check(audit.issues.count == before + 1 && added.by_claude, "Claude: adds one");
    check_str(added.why, @"w", @"Claude: with why it could be a problem");
    check(added.cure == nil, "Claude: but nothing for a button to do");
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:NSHomeDirectory() error:nil]) {
        if ([name hasPrefix:@"question."]) {
            [sent appendString:[NSString stringWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:name]
                                                         encoding:NSUTF8StringEncoding error:nil]];
        }
    }
    check([sent containsString:@"NOPASSWD: ALL"], "sent: the rules");
    check(![sent containsString:@"hunter2"], "sent: not a password in them");
}

/*
 * rows — the row_ids of an audit's issues.
 *
 * Inputs:
 *   audit — the audit
 *
 * Output: them.
 */
static NSSet<NSString *> *
rows(security_audit *audit)
{
    return [NSSet setWithArray:[audit.issues valueForKey:@"row_id"]];
}

/*
 * audit_again — do an audit, and wait for it.
 *
 * Inputs:
 *   audit — the audit
 *
 * Output: whether it lists all that was listed before, and names nothing as
 *         resolved.
 */
static bool
audit_again(security_audit *audit)
{
    NSSet<NSString *> *before = rows(audit);

    [audit run:^(NSString *problem) { }];
    return wait_for_audit(audit) && [before isSubsetOfSet:rows(audit)] && audit.resolved.count == 0;
}

/*
 * test_nothing_lost — a finding goes only when it was resolved.
 *
 * Inputs:
 *   audit   — an audit that was run, and that Claude added to
 *   watcher — its monitor
 *   client  — the helper
 *   refuse  — has the administrator refuse, or not
 */
static void
test_nothing_lost(security_audit *audit, monitor *watcher, fake_client *client, void (^refuse)(BOOL))
{
    NSString *claude = [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin/claude"];
    NSString *records = client.records;
    checks_probe answers = ^NSString *(NSString *tool, NSArray<NSString *> *arguments) {
        return [tool hasSuffix:@"sysadminctl"] ? @"sysadminctl[1:2] screenLock is off"
             : [tool hasSuffix:@"launchctl"] ? @"disabled services = {\n\"com.openssh.sshd\" => enabled\n}"
             : [tool hasSuffix:@"lsof"] ? @"p1\ncserver\nf1\nn*:8080\n"
             : [tool hasSuffix:@"dscl"] ? @"GroupMembership: root other"
             : [tool hasSuffix:@"profiles"] ? @"MDM enrollment: Yes" : @"it does not exist";
    };
    security_audit *later;
    __block BOOL over = NO;
    NSUInteger all;

    audit.probe = answers;
    check(audit_again(audit) && issue_with(audit, @"screen does not ask") != nil && issue_with(audit, @"sign in over") != nil &&
          issue_with(audit, @"server can be reached") != nil && issue_with(audit, @"Other accounts") != nil &&
          issue_with(audit, @"This Mac is managed") != nil, "kept: more was found");
    all = audit.issues.count;
    check(audit_again(audit) && audit.issues.count == all, "kept: the same Mac, the same findings");

    audit.probe = ^NSString *(NSString *tool, NSArray<NSString *> *arguments) { return nil; };
    client.records = [records stringByReplacingOccurrencesOfString:@"Firewall is disabled. (State = 0)"
                                                        withString:@"cannot be read"];
    check(audit_again(audit) && audit.issues.count == all, "kept: when no tool answers");
    check(issue_with(audit, @"screen does not ask").carried && issue_with(audit, @"firewall").carried,
          "kept: said to be from before");
    refuse(YES);
    check(audit_again(audit) && [issue_with(audit, @"sudo").found containsString:@"evil"], "kept: a rule read before");
    refuse(NO);

    /* Claude has changed its mind. */
    [[stand_in stringByReplacingOccurrencesOfString:@"problem" withString:@"fine"]
        writeToFile:claude atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod(claude.fileSystemRepresentation, 0755);
    [audit ask:^BOOL{ return NO; } progress:^(double part) { } done:^(NSString *problem) {
        over = YES;
    }];
    check(check_pump(&over, 30) && issue_with(audit, @"Added") != nil && audit.issues.count == all,
          "kept: what Claude raised");

    /* Audit is opened anew, and still no tool answers. */
    later = [[security_audit alloc] init_with_monitor:watcher advisor:[[advisor alloc] init]];
    later.probe = audit.probe;
    later.as_admin = audit.as_admin;
    [later run:^(NSString *problem) { }];
    check(wait_for_audit(later) && [rows(later) isEqualToSet:rows(audit)], "kept: from one launch to the next");
    check(issue_with(later, @"screen does not ask").carried && issue_with(later, @"screen does not ask").cure == nil,
          "kept: but without a button");
    check_str(issue_with(later, @"Added").why, @"w", @"kept: and what Claude said");

    /* Now it is resolved. */
    client.records = [records stringByReplacingOccurrencesOfString:@"app\t/Applications/Added.app"
                                                        withString:@"app\t/Applications/Other.app"];
    later.probe = ^NSString *(NSString *tool, NSArray<NSString *> *arguments) {
        return [tool hasSuffix:@"sysadminctl"] ? @"sysadminctl[1:2] screenLock is immediate" : answers(tool, arguments);
    };
    [later run:^(NSString *problem) { }];
    check(wait_for_audit(later) && later.issues.count == all - 2 && later.resolved.count == 2 &&
          issue_with(later, @"screen does not ask") == nil && issue_with(later, @"Added") == nil,
          "resolved: gone, and said so");
    client.records = records;
}

/*
 * main — run the test.
 */
int
main(void)
{
    @autoreleasepool {
        fake_client *client = [[fake_client alloc] init_with_socket:@"/nowhere"];
        monitor *watcher = [[monitor alloc] init_with_client:client approver:[[fake_approver alloc] init]];
        security_audit *audit = [[security_audit alloc] init_with_monitor:watcher
                                                                      advisor:[[advisor alloc] init]];
        __block BOOL allows = NO, fixed = NO;
        __block NSString *ran = nil, *told = nil;

        make_database();
        client.records = [upset_records stringByAppendingString:@"setting\tFirewall\tFirewall is disabled. (State = 0)\n"];
        audit.probe = ^NSString *(NSString *tool, NSArray<NSString *> *arguments) { return @""; };
        audit.as_admin = ^BOOL(NSString *command, NSString *prompt, NSString **output, NSString **why) {
            ran = command;
            *output = [NSString stringWithFormat:@"/private/etc/sudoers\t%@\n"
                                                  "/System/Library/Templates/Data/private/etc/sudoers\t%@\n",
                                                 encoded(@"evil ALL=(ALL) NOPASSWD: ALL # password=hunter2\n"),
                                                 encoded(@"root ALL=(ALL) ALL\n")];
            *why = nil;
            return allows;
        };
        [audit run:^(NSString *problem) {
            told = problem;
        }];
        check(!audit.busy && told != nil, "no helper: said, and over");

        watcher.changed = ^{ };
        watcher.alert = ^(NSString *title, NSString *text) { };
        [watcher start];
        check(wait_for_state(watcher, monitor_unapproved), "it has looked");
        [audit run:^(NSString *problem) {
            told = problem;
        }];
        check(wait_for_audit(audit) && told == nil && audit.issues.count > 0, "without the password: it goes on");
        check(issue_with(audit, @"sudo").cure == nil, "without the password: no button for what was not read");
        for (issue *entry in audit.issues) {
            check(entry.why.length > 0 && entry.fix.length > 0, [@"explained: " stringByAppendingString:entry.title]);
        }

        allows = YES;
        [audit run:^(NSString *problem) { }];
        check(wait_for_audit(audit) && [issue_with(audit, @"sudo").found containsString:@"evil"], "with it: the rule is read");
        test_exceptions(audit, client);
        test_claude(audit);
        test_nothing_lost(audit, watcher, client, ^(BOOL refused) {
            allows = !refused;
        });

        client.records = [client.records stringByReplacingOccurrencesOfString:@"is disabled. (State = 0)"
                                                                   withString:@"is enabled. (State = 1)"];
        [audit cure:issue_with(audit, @"firewall") done:^(NSString *problem) {
            told = problem;
            fixed = YES;
        }];
        check(check_pump(&fixed, 30) && told == nil && issue_with(audit, @"firewall") == nil, "fixing: gone");
        check([ran hasPrefix:@"{ /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on; }"],
              "fixing: with its own command");
        fixed = NO;
        [audit cure:issue_with(audit, @"sudo") done:^(NSString *problem) {
            told = problem;
            fixed = YES;
        }];
        check(check_pump(&fixed, 30) && told != nil, "fixing: said when it is still there");
    }
    return check_result();
}
