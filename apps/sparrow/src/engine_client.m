/*
 * engine_client.m — see engine_client.h.
 */
#import "engine_client.h"

#import "Rule.h"
#import "XPCDaemonProto.h"
#import "XPCUserProto.h"
#import "utilities.h"

static const NSInteger tries_after_loss = 5;   /* an extension that was replaced is back within this */

/* The log LuLu's shared code writes to; every one of its files expects it. */
os_log_t logHandle;

/*
 * open_log — make the log before anything can write to it.
 */
__attribute__((constructor)) static void
open_log(void)
{
    logHandle = os_log_create(BUNDLE_ID, "application");
}

/*
 * on_main — an answer's way back to the main queue.
 *
 * Inputs:
 *   work — what to do there
 */
static void
on_main(dispatch_block_t work)
{
    dispatch_async(dispatch_get_main_queue(), work);
}

@interface engine_client () <XPCUserProtocol>
@end

@implementation engine_client {
    NSXPCConnection *_connection;
}

/*
 * connect — a new connection to the extension.  One that failed to find it
 * stays dead for good, so it is replaced, never reused.
 */
- (void)
connect
{
    __weak engine_client *weak_self = self;
    NSXPCConnection *connection;

    _connection.interruptionHandler = nil;
    [_connection invalidate];
    connection = [[NSXPCConnection alloc] initWithMachServiceName:getMachServiceName() options:0];
    connection.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(XPCDaemonProtocol)];
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(XPCUserProtocol)];
    connection.exportedObject = self;
    /* The extension ended.  The one that takes its place asks nobody about
     * connections until this program has called it. */
    connection.interruptionHandler = ^{
        on_main(^{
            engine_client *client = weak_self;

            if (client == nil) {
                return;
            }
            if (client.lost_handler != nil) {
                client.lost_handler();
            }
            [client check_in:tries_after_loss done:^(BOOL answered) {
                if (!answered && weak_self.gone_handler != nil) {
                    weak_self.gone_handler();
                }
            }];
        });
    };
    [connection resume];
    _connection = connection;
}

/*
 * remote: — the extension, for one call.
 *
 * Inputs:
 *   failed — called on the main queue instead of the call's reply when the
 *            extension could not be reached; nil to only log it
 *
 * Output:
 *   the proxy.
 */
- (id<XPCDaemonProtocol>)
remote:(dispatch_block_t)failed
{
    if (_connection == nil) {
        [self connect];
    }
    return [_connection remoteObjectProxyWithErrorHandler:^(NSError *error) {
        os_log_error(logHandle, "no answer from the extension: %{public}@", error);
        if (failed != nil) {
            on_main(failed);
        }
    }];
}

/*
 * check_in:done: — see engine_client.h.
 */
- (void)
check_in:(NSInteger)tries done:(void (^)(BOOL))done
{
    dispatch_block_t again = ^{
        [self connect];
        if (tries <= 1) {
            done(NO);
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self check_in:tries - 1 done:done];
        });
    };

    [[self remote:again] checkIn:^(BOOL answered) {
        on_main(^{ done(answered); });
    }];
}

/*
 * read_preferences: — see engine_client.h.
 */
- (void)
read_preferences:(void (^)(NSDictionary *))done
{
    [[self remote:^{ done(nil); }] getPreferences:^(NSDictionary *preferences) {
        on_main(^{ done(preferences); });
    }];
}

/*
 * change_preferences:done: — see engine_client.h.
 */
- (void)
change_preferences:(NSDictionary *)changes done:(void (^)(NSDictionary *))done
{
    [[self remote:^{ done(nil); }] updatePreferences:changes reply:^(NSDictionary *preferences) {
        on_main(^{ done(preferences); });
    }];
}

/*
 * read_rules: — see engine_client.h.
 */
- (void)
read_rules:(void (^)(NSDictionary *))done
{
    [[self remote:^{ done(nil); }] getRules:^(NSData *archive) {
        NSSet *classes = [NSSet setWithArray:@[ NSMutableDictionary.class, NSMutableArray.class, NSMutableString.class,
                                                NSNumber.class, NSMutableSet.class, NSDate.class, Rule.class ]];
        NSError *error = nil;
        NSDictionary *rules = archive == nil ? nil : [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                                                         fromData:archive
                                                                                            error:&error];

        if (rules == nil) {
            os_log_error(logHandle, "could not read the rules: %{public}@", error);
        }
        on_main(^{ done(rules); });
    }];
}

/*
 * add_rule: — see engine_client.h.
 */
- (void)
add_rule:(NSDictionary *)info
{
    [[self remote:nil] addRule:info];
}

/*
 * delete_rule:uuid: — see engine_client.h.
 */
- (void)
delete_rule:(NSString *)key uuid:(NSString *)uuid
{
    [[self remote:nil] deleteRule:key rule:uuid];
}

/*
 * set_rule:uuid:enabled: — see engine_client.h.
 */
- (void)
set_rule:(NSString *)key uuid:(NSString *)uuid enabled:(BOOL)enabled
{
    [[self remote:nil] toggleRule:key rule:uuid
                            state:enabled ? @RULE_TOGGLE_STATE_ENABLE : @RULE_TOGGLE_STATE_DISABLE];
}

/*
 * import_rules:user_only:done: — see engine_client.h.
 */
- (void)
import_rules:(NSDictionary *)rules user_only:(BOOL)user_only done:(void (^)(BOOL))done
{
    NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:rules requiringSecureCoding:YES error:NULL];

    if (archive == nil) {
        done(NO);
        return;
    }
    [[self remote:^{ done(NO); }] importRules:archive userOnly:user_only result:^(BOOL imported) {
        on_main(^{ done(imported); });
    }];
}

/*
 * clean_up_rules:done: — see engine_client.h.
 */
- (void)
clean_up_rules:(BOOL)full done:(void (^)(NSInteger))done
{
    [[self remote:^{ done(-1); }] cleanupRules:full reply:^(NSInteger count) {
        on_main(^{ done(count); });
    }];
}

/*
 * read_profiles: — see engine_client.h.
 */
- (void)
read_profiles:(void (^)(NSArray<NSString *> *, NSString *))done
{
    dispatch_block_t failed = ^{ done(nil, nil); };

    [[self remote:failed] getProfiles:^(NSArray *names) {
        on_main(^{
            [[self remote:failed] getCurrentProfile:^(NSString *current) {
                on_main(^{ done(names, current); });
            }];
        });
    }];
}

/*
 * add_profile:preferences:done: — see engine_client.h.
 */
- (void)
add_profile:(NSString *)name preferences:(NSDictionary *)preferences done:(void (^)(BOOL))done
{
    [[self remote:^{ done(NO); }] addProfile:name preferences:preferences reply:^(BOOL added) {
        on_main(^{ done(added); });
    }];
}

/*
 * use_profile:done: — see engine_client.h.
 */
- (void)
use_profile:(NSString *)name done:(void (^)(BOOL))done
{
    [[self remote:^{ done(NO); }] setProfile:name reply:^(BOOL switched) {
        on_main(^{ done(switched); });
    }];
}

/*
 * delete_profile:done: — see engine_client.h.
 */
- (void)
delete_profile:(NSString *)name done:(void (^)(BOOL))done
{
    [[self remote:^{ done(NO); }] deleteProfile:name reply:^(BOOL deleted) {
        on_main(^{ done(deleted); });
    }];
}

/*
 * delete_data: — see engine_client.h.
 */
- (void)
delete_data:(void (^)(BOOL))done
{
    [[self remote:^{ done(NO); }] uninstall:^(BOOL deleted) {
        on_main(^{ done(deleted); });
    }];
}

/*
 * alertShow:reply: — XPCUserProtocol: the extension asks about a connection.
 *
 * Inputs:
 *   alert — what is known of it
 *   reply — takes the answer
 */
- (void)
alertShow:(NSDictionary *)alert reply:(void (^)(NSDictionary *))reply
{
    on_main(^{
        if (self.alert_handler != nil) {
            self.alert_handler(alert, reply);
        } else {
            reply(nil);
        }
    });
}

/*
 * rulesChanged — XPCUserProtocol: the extension changed its rules.
 */
- (void)
rulesChanged
{
    on_main(^{
        if (self.rules_handler != nil) {
            self.rules_handler();
        }
    });
}

@end
