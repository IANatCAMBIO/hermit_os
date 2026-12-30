/*
 * fakes.h — stand-ins for the helper and for the Secure Enclave, a shared
 * database of the test's own, and a made-up Mac for the helper to tell of.
 */
#ifndef AUDIT_FAKES_H
#define AUDIT_FAKES_H

#import "monitor.h"

#import <Security/Security.h>

#include "shared_db.h"
#include "test_check.h"

/* The made-up Mac: as approved, and after someone was at it. */
static NSString *const calm_records =
    @"setting\tSIP: system files\ton\n"
     "setting\tGatekeeper\tassessments enabled\n"
     "program\tcom.example.shield\trunning\n"
     "file\t/private/etc/sudoers\t"
     "1111111111111111111111111111111111111111111111111111111111111111, mode 440, owner 0:0\n"
     "file\t/Library/LaunchDaemons/com.example.plist\t"
     "2222222222222222222222222222222222222222222222222222222222222222, mode 644, owner 0:0\n"
     "app\t/Applications/Example.app\tsigned by ABCDE12345 as com.example\n";
static NSString *const upset_records =
    @"setting\tSIP: system files\toff\n"
     "setting\tGatekeeper\tassessments enabled\n"
     "file\t/private/etc/sudoers\t"
     "3333333333333333333333333333333333333333333333333333333333333333, mode 440, owner 0:0\n"
     "file\t/Library/LaunchDaemons/com.new%09.plist\t"
     "4444444444444444444444444444444444444444444444444444444444444444, mode 644, owner 0:0\n"
     "app\t/Applications/Example.app\tsigned by nobody, code 5555 as com.example\n"
     "app\t/Applications/Added.app\tsigned by ABCDE12345 as com.added\n";
enum { upset_changes = 6 };     /* SIP, sudoers, one daemon new and one gone, the app, the program */

/* The helper: answers as the real one does, with whatever records it is given. */
@interface fake_client : helper_client
@property (nonatomic, copy) NSString *records;
@property (nonatomic, copy) NSString *history;
@property (nonatomic, copy) NSString *key;
@end

@implementation fake_client

/* connect — see helper_client.h; there at once. */
- (void)
connect
{
    self.connection_changed(YES);
    self.heard(@"state", @"watching");
    self.heard(@"key", self.key ?: @"");
}

/* send: — see helper_client.h. */
- (void)
send:(NSString *)line
{
    if ([line hasPrefix:@"pin\t"]) {
        self.key = self.key ?: [line substringFromIndex:4];
        self.heard(@"key", self.key);
    } else {
        self.heard(line, ([line isEqualToString:@"snapshot"] ? self.records : self.history) ?: @"");
    }
}

@end

/* The Secure Enclave: signs with an ordinary key, asking nobody. */
@interface fake_approver : approver
@property (nonatomic, assign) BOOL refuses;     /* as if the user said no */
@end

@implementation fake_approver {
    SecKeyRef _key;
}

/* sign:trusted:reason:done: — see approver.h. */
- (void)
sign:(NSData *)text trusted:(NSString *)trusted reason:(NSString *)reason
done:(void (^)(NSData *signature, NSString *key, NSError *error))done
{
    if (self.refuses) {
        done(nil, nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
        return;
    }
    if (_key == NULL) {
        _key = SecKeyCreateRandomKey((__bridge CFDictionaryRef)@{
            (id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom, (id)kSecAttrKeySizeInBits : @256 }, NULL);
    }
    done(CFBridgingRelease(SecKeyCreateSignature(_key, APPROVER_ALGORITHM, (__bridge CFDataRef)text, NULL)),
         approver_key_text(_key), nil);
}

@end

/*
 * make_database — the test's own shared database.  Ends the test if
 * HERMIT_SHARED_DB does not name one: the user's must not be touched.
 */
static inline void
make_database(void)
{
    const char *path = getenv("HERMIT_SHARED_DB");
    shared_db *db = path != NULL && path[0] == '/' ? shared_db_open(path, NULL) : NULL;

    if (!check(db != NULL, "a database of the test's own")) {
        exit(1);
    }
    shared_db_close(db);
}

/*
 * wait_for_state — let a monitor come to a state.
 *
 * Inputs:
 *   watcher — the monitor
 *   state   — the state
 *
 * Output: whether it did, in time.
 */
static inline bool
wait_for_state(monitor *watcher, monitor_state state)
{
    return check_wait(^bool { return watcher.state == state; }, 5);
}

#endif /* AUDIT_FAKES_H */
