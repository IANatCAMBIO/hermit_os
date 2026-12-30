/*
 * helper_test.m — the real helper, as an ordinary user on a folder of the
 * test's own: what it sends, the key it keeps, and coming back to it.
 *
 *   helper_test <audit_helper>
 */
#import "fakes.h"

#include "identity.h"

/*
 * start_helper — run the helper.
 *
 * Inputs:
 *   program — the helper
 *   folder  — its folder
 *   socket  — its socket
 *
 * Output: the task, once the socket is there.
 */
static NSTask *
start_helper(NSString *program, NSString *folder, NSString *socket)
{
    NSTask *task = [[NSTask alloc] init];

    [NSFileManager.defaultManager removeItemAtPath:socket error:nil];
    task.executableURL = [NSURL fileURLWithPath:program];
    task.arguments = @[ folder, socket ];
    [task launchAndReturnError:nil];
    check_wait(^bool { return [NSFileManager.defaultManager fileExistsAtPath:socket]; }, 5);
    return task;
}

/*
 * main — run the test.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        /* A socket's path has room for 103 bytes; dev/test/… can be longer. */
        char folder[] = "/tmp/audit_test.XXXXXX";
        NSString *root = @(mkdtemp(folder)), *socket = [root stringByAppendingPathComponent:@"s"];
        NSString *key_file = [root stringByAppendingPathComponent:@AUDIT_KEY_FILE];
        NSString *key = [@"" stringByPaddingToLength:130 withString:@"ab" startingAtIndex:0];
        NSString *other = [@"" stringByPaddingToLength:130 withString:@"cd" startingAtIndex:0];
        NSMutableDictionary<NSString *, NSString *> *said = [NSMutableDictionary dictionary];
        helper_client *client = [[helper_client alloc] init_with_socket:socket];
        __block BOOL connected = NO;
        NSTask *helper;

        if (!check(argc == 2, "usage: helper_test <audit_helper>")) {
            return check_result();
        }
        client.connection_changed = ^(BOOL is_connected) {
            connected = is_connected;
        };
        client.heard = ^(NSString *topic, NSString *text) {
            said[topic] = text;
        };
        helper = start_helper(@(argv[1]), root, socket);
        [client connect];
        check(check_wait(^bool { return said[@"key"] != nil; }, 5), "helper: it greets");
        check_str(said[@"key"], @"", @"helper: no key yet");
        check(said[@"state"].length > 0 && ![said[@"state"] isEqualToString:@"watching"],
              "helper: not root, so no events");

        [client send:@"snapshot"];
        check(check_wait(^bool { return said[@"snapshot"] != nil; }, 60), "helper: a snapshot");
        check([said[@"snapshot"] containsString:@"setting\tSystem volume\t"], "snapshot: settings");
        check([said[@"snapshot"] containsString:@"file\t/private/etc/zshrc\t"], "snapshot: files");
        check([said[@"snapshot"] containsString:@"app\t/Applications/"], "snapshot: apps");
        [client send:@"history"];
        check(check_wait(^bool { return said[@"history"] != nil; }, 5), "helper: the log, though empty");

        [client send:@"pin\tnot a key"];
        [client send:[@"pin\t" stringByAppendingString:key]];
        check(check_wait(^bool { return [said[@"key"] isEqualToString:key]; }, 5), "key: the first is trusted");
        [client send:[@"pin\t" stringByAppendingString:other]];
        [said removeObjectForKey:@"key"];
        check(check_wait(^bool { return said[@"key"] != nil; }, 5), "key: another is answered");
        check_str(said[@"key"], key, @"key: and refused");
        check_str([NSString stringWithContentsOfFile:key_file encoding:NSUTF8StringEncoding error:nil], key,
                  @"key: kept in its file");

        [helper terminate];
        check(check_wait(^bool { return !connected; }, 5), "lost: noticed");
        [helper waitUntilExit];
        helper = start_helper(@(argv[1]), root, socket);
        check(check_wait(^bool { return connected; }, 20), "lost: found again by itself");
        [helper terminate];
        [helper waitUntilExit];
        [NSFileManager.defaultManager removeItemAtPath:root error:nil];
    }
    return check_result();
}
