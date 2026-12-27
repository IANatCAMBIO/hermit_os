/*
 * firewall.m — see firewall.h.
 */
#import "firewall.h"

#import "consts.h"

NSNotificationName const firewall_changed       = @"firewall_changed";
NSNotificationName const firewall_rules_changed = @"firewall_rules_changed";

static const NSInteger start_tries = 20;             /* seconds the extension may take to answer */
static const NSTimeInterval restart_every = 60;      /* one that ends sooner after a restart is broken */

@implementation firewall {
    filter_control *_filter;
    NSUInteger _turn;   /* counts starts and stops: an answer to an older one is dropped */
    NSDate *_restarted; /* when the extension was last started again; nil when never     */
}

/*
 * init_with_engine:filter: — see firewall.h.
 */
- (instancetype)
init_with_engine:(engine_client *)engine filter:(filter_control *)filter
{
    __weak firewall *weak_self;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    weak_self = self;
    _engine = engine;
    _filter = filter;
    _preferences = @{};
    _profiles = @[];
    engine.rules_handler = ^{ [weak_self tell_rules_changed]; };
    engine.gone_handler = ^{ [weak_self engine_gone]; };
    return self;
}

/*
 * tell_changed — tell the menu and the windows.
 */
- (void)
tell_changed
{
    [NSNotificationCenter.defaultCenter postNotificationName:firewall_changed object:self];
}

/*
 * tell_rules_changed — tell whoever shows the rules.
 */
- (void)
tell_rules_changed
{
    [NSNotificationCenter.defaultCenter postNotificationName:firewall_rules_changed object:self];
}

/*
 * enter:problem: — go to a state.
 *
 * Inputs:
 *   state   — the state
 *   problem — why, for firewall_failed; else nil
 */
- (void)
enter:(firewall_state)state problem:(NSString *)problem
{
    _state = state;
    _problem = [problem copy];
    [self tell_changed];
}

/*
 * engine_gone — the extension stopped and did not come back: start it again.
 * This follows every install, as macOS lets the old extension answer before
 * it puts the new one in its place, and does not start that one by itself.
 */
- (void)
engine_gone
{
    if (_state != firewall_on) {
        return;
    }
    if (_restarted == nil || -_restarted.timeIntervalSinceNow > restart_every) {
        _restarted = [NSDate date];
        _state = firewall_failed;       /* not told: turn_on: goes on from it at once */
        [self turn_on:nil];
    } else {
        [self enter:firewall_failed problem:@"The network extension has stopped. Turn the firewall on again."];
    }
}

/*
 * turn_on: — see firewall.h.
 */
- (void)
turn_on:(NSDictionary *)settings
{
    NSUInteger turn;
    /* Runs a step's outcome unless the firewall was switched meanwhile. */
    BOOL (^go_on)(NSString *, NSString *);

    if (_state != firewall_off && _state != firewall_failed) {
        return;
    }
    turn = ++_turn;
    go_on = ^BOOL(NSString *what, NSString *problem) {
        if (turn != self->_turn) {
            return NO;
        }
        if (problem != nil) {
            [self enter:firewall_failed problem:[NSString stringWithFormat:@"%@\n\n%@", what, problem]];
            return NO;
        }
        return YES;
    };
    [self enter:firewall_starting problem:nil];
    [_filter activate:^{
        if (turn == self->_turn) {
            [self enter:firewall_waiting problem:nil];
        }
    } done:^(NSString *problem) {
        if (!go_on(@"The network extension is not running.", problem)) {
            return;
        }
        [self enter:firewall_starting problem:nil];
        [self->_filter switch_filter:YES done:^(NSString *filter_problem) {
            if (!go_on(@"The network filter could not be turned on.", filter_problem)) {
                return;
            }
            [self->_engine check_in:start_tries done:^(BOOL answered) {
                if (go_on(@"The network extension was started.",
                          answered ? nil : @"It does not answer. Turn the firewall on again, or restart the Mac.")) {
                    [self started:settings turn:turn];
                }
            }];
        }];
    }];
}

/*
 * started:turn: — the extension answers: hand it the settings, have it drop
 * rules that ended while the app was closed, and read the rest.
 *
 * Inputs:
 *   settings — settings to change, or nil
 *   turn     — the start this belongs to
 */
- (void)
started:(NSDictionary *)settings turn:(NSUInteger)turn
{
    NSMutableDictionary *changes = [NSMutableDictionary dictionaryWithDictionary:settings ?: @{}];

    changes[PREF_IS_DISABLED] = @NO;
    [_engine change_preferences:changes done:^(NSDictionary *preferences) {
        if (turn != self->_turn) {
            return;
        }
        if (preferences == nil) {
            [self enter:firewall_failed problem:@"The network extension did not take the settings."];
            return;
        }
        self->_preferences = [preferences copy];
        [self->_engine clean_up_rules:NO done:^(NSInteger count) {
            if (turn != self->_turn) {
                return;
            }
            [self enter:firewall_on problem:nil];
            [self read_again];
        }];
    }];
}

/*
 * turn_off: — see firewall.h.
 */
- (void)
turn_off:(void (^)(void))done
{
    NSUInteger turn = ++_turn;
    BOOL reachable = _state == firewall_on;
    void (^filter_off)(NSDictionary *) = ^(NSDictionary *preferences) {
        [self->_filter switch_filter:NO done:^(NSString *problem) {
            if (turn == self->_turn) {
                [self enter:problem == nil ? firewall_off : firewall_failed
                    problem:problem == nil ? nil : [@"The network filter could not be turned off.\n\n"
                                                    stringByAppendingString:problem]];
            }
            done();
        }];
    };

    /* The engine lets everything through from the first step on, even if
     * macOS then keeps the filter. */
    if (reachable) {
        [_engine change_preferences:@{ PREF_IS_DISABLED : @YES } done:filter_off];
    } else {
        filter_off(nil);
    }
}

/*
 * flag: — see firewall.h.
 */
- (BOOL)
flag:(NSString *)key
{
    return [_preferences[key] boolValue];
}

/*
 * change: — see firewall.h.
 */
- (void)
change:(NSDictionary *)changes
{
    [_engine change_preferences:changes done:^(NSDictionary *preferences) {
        if (preferences != nil) {
            self->_preferences = [preferences copy];
        }
        [self tell_changed];   /* on failure too: the control goes back to what holds */
    }];
}

/*
 * read_again — read the settings and the profiles, and have the rules shown
 * read again.
 */
- (void)
read_again
{
    [_engine read_preferences:^(NSDictionary *preferences) {
        if (preferences != nil) {
            self->_preferences = [preferences copy];
        }
        [self->_engine read_profiles:^(NSArray<NSString *> *names, NSString *current) {
            self->_profiles = names ?: @[];
            self->_profile = [current copy];
            [self tell_changed];
            [self tell_rules_changed];
        }];
    }];
}

/*
 * after_profile: — what follows a change of profiles.
 *
 * Inputs:
 *   done — the caller's
 *
 * Output:
 *   a block for the engine's answer.
 */
- (void (^)(BOOL))
after_profile:(void (^)(BOOL))done
{
    return ^(BOOL ok) {
        [self read_again];
        done(ok);
    };
}

/*
 * add_profile:done: — see firewall.h.  It starts with the settings in use,
 * install date included, which "allow what was already installed" needs.
 */
- (void)
add_profile:(NSString *)name done:(void (^)(BOOL))done
{
    NSMutableDictionary *settings = [_preferences mutableCopy];

    [settings removeObjectForKey:PREF_CURRENT_PROFILE];
    [_engine add_profile:name preferences:settings done:[self after_profile:done]];
}

/*
 * use_profile:done: — see firewall.h.  A profile keeps the "disabled" it had
 * when it was last used, so it is set again.
 */
- (void)
use_profile:(NSString *)name done:(void (^)(BOOL))done
{
    [_engine use_profile:name done:^(BOOL ok) {
        [self->_engine change_preferences:@{ PREF_IS_DISABLED : @NO } done:^(NSDictionary *preferences) {
            [self after_profile:done](ok);
        }];
    }];
}

/*
 * delete_profile:done: — see firewall.h.
 */
- (void)
delete_profile:(NSString *)name done:(void (^)(BOOL))done
{
    [_engine delete_profile:name done:[self after_profile:done]];
}

/*
 * uninstall: — see firewall.h.
 */
- (void)
uninstall:(void (^)(NSString *))done
{
    NSMutableArray<NSString *> *left = [NSMutableArray array];

    ++_turn;
    [_engine delete_data:^(BOOL deleted) {
        if (!deleted) {
            [left addObject:@"The rules and settings are still in " @SPARROW_DATA_DIR "."];
        }
        [self->_filter forget_filter:^(NSString *filter_problem) {
            if (filter_problem != nil) {
                [left addObject:[@"The network filter is still set up: " stringByAppendingString:filter_problem]];
            }
            [self->_filter deactivate:^(NSString *problem) {
                if (problem != nil) {
                    [left addObject:[@"The network extension is still installed: " stringByAppendingString:problem]];
                }
                [self enter:firewall_off problem:nil];
                done(left.count == 0 ? nil : [left componentsJoinedByString:@"\n\n"]);
            }];
        }];
    }];
}

@end

/*
 * firewall_was_set_up — see firewall.h.
 */
BOOL
firewall_was_set_up(void)
{
    NSURL *file = [NSURL fileURLWithPath:[INSTALL_DIRECTORY stringByAppendingPathComponent:PREFS_FILE]];

    return [NSDictionary dictionaryWithContentsOfURL:file error:NULL][PREF_INSTALL_TIMESTAMP] != nil;
}

/*
 * firewall_profile_problem — see firewall.h.
 */
NSString *
firewall_profile_problem(NSString *name, NSArray<NSString *> *existing)
{
    if ([name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length == 0) {
        return @"Type a name for the profile.";
    }
    if ([name containsString:@"/"] || [name hasPrefix:@"."]) {
        return @"The name can't contain a slash or start with a full stop.";
    }
    for (NSString *other in [existing arrayByAddingObject:@"Default"]) {
        if ([name caseInsensitiveCompare:other] == NSOrderedSame) {
            return [NSString stringWithFormat:@"There is already a profile named “%@”.", other];
        }
    }
    return nil;
}
