/*
 * fake_engine.h — a stand-in for the network extension and for macOS's
 * filter: the settings, rules and profiles in memory.  With it the tests
 * need no extension and change nothing on the Mac.
 */
#import "engine_client.h"
#import "filter_control.h"
#import "Rule.h"

@interface fake_engine : engine_client
@property (nonatomic, strong) NSMutableDictionary *preferences;
@property (nonatomic, strong) NSMutableDictionary *rules;
@property (nonatomic, strong) NSMutableArray<NSString *> *names;   /* the profiles */
@property (nonatomic, copy)   NSString *current;
@property (nonatomic, assign) BOOL silent;                         /* never answers a check-in */
@property (nonatomic, assign) BOOL deleted;                        /* delete_data: was called */
@end

@implementation fake_engine

/*
 * init — an engine with no rules.
 *
 * Output:
 *   the engine.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _preferences = [NSMutableDictionary dictionary];
        _rules = [NSMutableDictionary dictionary];
        _names = [NSMutableArray array];
    }
    return self;
}

/* What follows stands in for engine_client.h's calls, with their contracts. */

- (void)
check_in:(NSInteger)tries done:(void (^)(BOOL))done
{
    done(!_silent);
}

- (void)
read_preferences:(void (^)(NSDictionary *))done
{
    done([_preferences copy]);
}

- (void)
change_preferences:(NSDictionary *)changes done:(void (^)(NSDictionary *))done
{
    [_preferences addEntriesFromDictionary:changes];
    done([_preferences copy]);
}

- (void)
read_rules:(void (^)(NSDictionary *))done
{
    done([_rules copy]);
}

- (void)
add_rule:(NSDictionary *)info
{
    Rule *rule = [[Rule alloc] init:info];

    if (_rules[rule.key] == nil) {
        _rules[rule.key] = [@{ KEY_RULES : [NSMutableArray array], KEY_PATHS : [NSMutableSet set] } mutableCopy];
        _rules[rule.key][KEY_CS_INFO] = rule.csInfo;
    }
    [_rules[rule.key][KEY_RULES] addObject:rule];
    [_rules[rule.key][KEY_PATHS] addObject:rule.path];
}

- (void)
delete_rule:(NSString *)key uuid:(NSString *)uuid
{
    [_rules[key][KEY_RULES] filterUsingPredicate:[NSPredicate predicateWithFormat:@"uuid != %@", uuid]];
    if ([_rules[key][KEY_RULES] count] == 0) {
        [_rules removeObjectForKey:key];
    }
}

- (void)
set_rule:(NSString *)key uuid:(NSString *)uuid enabled:(BOOL)enabled
{
    for (Rule *rule in _rules[key][KEY_RULES]) {
        if ([rule.uuid isEqualToString:uuid]) {
            rule.isDisabled = @(!enabled);
        }
    }
}

- (void)
clean_up_rules:(BOOL)full done:(void (^)(NSInteger))done
{
    done(0);
}

- (void)
read_profiles:(void (^)(NSArray<NSString *> *, NSString *))done
{
    done([_names copy], _current);
}

- (void)
add_profile:(NSString *)name preferences:(NSDictionary *)preferences done:(void (^)(BOOL))done
{
    [_names addObject:name];
    _current = name;
    _preferences = [preferences mutableCopy];
    done(YES);
}

- (void)
use_profile:(NSString *)name done:(void (^)(BOOL))done
{
    _current = name;
    done(name == nil || [_names containsObject:name]);
}

- (void)
delete_profile:(NSString *)name done:(void (^)(BOOL))done
{
    [_names removeObject:name];
    _current = [_current isEqualToString:name] ? nil : _current;
    done(YES);
}

- (void)
delete_data:(void (^)(BOOL))done
{
    _deleted = YES;
    done(YES);
}

@end

@interface fake_filter : filter_control
@property (nonatomic, copy)   NSString *refusal;    /* activate:done: fails with it */
@property (nonatomic, assign) BOOL waits;           /* ... or waits for the user    */
@property (nonatomic, assign) BOOL on;
@end

@implementation fake_filter

- (void)
activate:(void (^)(void))waiting done:(void (^)(NSString *))done
{
    if (_waits) {
        waiting();
    } else {
        done(_refusal);
    }
}

- (void)
deactivate:(void (^)(NSString *))done
{
    done(nil);
}

- (void)
switch_filter:(BOOL)on done:(void (^)(NSString *))done
{
    _on = on;
    done(nil);
}

- (void)
forget_filter:(void (^)(NSString *))done
{
    _on = NO;
    done(nil);
}

@end

/*
 * fake_rule — add a rule to an engine.
 *
 * Inputs:
 *   engine  — the engine
 *   path    — the program
 *   address — where to
 *   port    — the port
 *   type    — RULE_TYPE_…
 *   action  — RULE_STATE_…
 */
static inline void
fake_rule(fake_engine *engine, NSString *path, NSString *address, NSString *port, NSInteger type, NSInteger action)
{
    [engine add_rule:@{
        KEY_PATH : path,
        KEY_PROCESS_NAME : path.lastPathComponent,
        KEY_ENDPOINT_ADDR : address,
        KEY_ENDPOINT_PORT : port,
        KEY_TYPE : @(type),
        KEY_ACTION : @(action),
    }];
}
