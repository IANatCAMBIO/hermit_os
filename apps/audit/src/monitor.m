/*
 * monitor.m — what Audit knows.
 */
#import "monitor.h"

#include "identity.h"
#include "look.h"
#include "watch_events.h"

@implementation monitor {
    helper_client *_client;
    approver *_approver;
    dispatch_queue_t _queue;            /* reads the database and compares */
    NSBackgroundActivityScheduler *_hourly;
    NSString *_key;                     /* the one the helper trusts; nil before it has said */
    NSString *_records;                 /* the last snapshot */
    NSMutableArray<audit_event *> *_events;
    NSSet<NSString *> *_told;           /* the differences the user was told of */
    BOOL _connected;
    NSUInteger _asked, _answered;           /* looks, of this connection */
    NSMutableArray<NSArray *> *_waiting;    /* for a look: its number, and whom to tell */
}

/*
 * init_with_client:approver: — see monitor.h.
 */
- (instancetype)
init_with_client:(helper_client *)client approver:(approver *)signer
{
    __weak monitor *weak_self = self = [super init];

    if (self == nil) {
        return nil;
    }
    _waiting = [NSMutableArray array];
    _client = client;
    _approver = signer;
    _queue = dispatch_queue_create("io.camb.hermit.audit.compare", dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    _findings = @[];
    _events = [NSMutableArray array];
    _told = [NSSet set];
    client.connection_changed = ^(BOOL connected) {
        [weak_self connection_changed:connected];
    };
    client.heard = ^(NSString *topic, NSString *text) {
        [weak_self heard:topic text:text];
    };
    return self;
}

/*
 * start — see monitor.h.
 */
- (void)
start
{
    __weak monitor *weak_self = self;

    _hourly = [[NSBackgroundActivityScheduler alloc] initWithIdentifier:@AUDIT_BUNDLE_ID ".check"];
    _hourly.repeats = YES;
    _hourly.interval = look_check_s;
    _hourly.tolerance = look_check_slack_s;
    _hourly.qualityOfService = NSQualityOfServiceBackground;
    [_hourly scheduleWithBlock:^(NSBackgroundActivityCompletionHandler finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weak_self check];
            finished(NSBackgroundActivityResultFinished);
        });
    }];
    [_client connect];
}

/*
 * check — see monitor.h.
 */
- (void)
check
{
    if (_connected) {
        _asked++;
        [_client send:@"snapshot"];
    } else {
        [_client connect];
    }
}

/*
 * look: — see monitor.h.
 */
- (void)
look:(void (^)(BOOL seen))then
{
    if (!_connected) {
        then(NO);
        return;
    }
    /* Before asking: the answer may be there at once. */
    [_waiting addObject:@[ @(_asked + 1), [then copy] ]];
    [self check];
}

/*
 * tell_waiting: — tell those that wait for a look that it is done.
 *
 * Inputs:
 *   number — the last look shown; NSUIntegerMax when there will be no more
 */
- (void)
tell_waiting:(NSUInteger)number
{
    NSArray<NSArray *> *waiting = [_waiting copy];

    for (NSArray *one in waiting) {
        if ([one[0] unsignedIntegerValue] <= number) {
            void (^then)(BOOL seen) = one[1];

            [_waiting removeObject:one];
            then(number != NSUIntegerMax);
        }
    }
}

/*
 * events — see monitor.h.
 */
- (NSArray<audit_event *> *)
events
{
    return [_events copy];
}

/*
 * setKeeps_events: — keep them, starting with the helper's log, or let go
 * of them.
 *
 * Inputs:
 *   keeps — which
 */
- (void)
setKeeps_events:(BOOL)keeps
{
    if (keeps == _keeps_events) {
        return;
    }
    _keeps_events = keeps;
    [_events removeAllObjects];
    if (keeps) {
        [_client send:@"history"];
    }
}

/* ── What the helper says ───────────────────────────────────────────────── */

/*
 * connection_changed: — the helper was found, or is not there.
 *
 * Inputs:
 *   connected — which
 */
- (void)
connection_changed:(BOOL)connected
{
    BOOL lost = _connected && !connected;

    _connected = connected;
    if (connected) {
        _state = monitor_checking;
        [self check];
        if (_keeps_events) {
            [_client send:@"history"];
        }
    } else {
        _state = monitor_no_helper;
        _watching = nil;
        _key = nil;
        _records = nil;
        _asked = 0;
        _answered = 0;
        [self tell_waiting:NSUIntegerMax];
    }
    if (lost) {
        self.alert(@"Audit’s helper has stopped", @"Nothing is watched until it runs again.");
    }
    self.changed();
}

/*
 * heard:text: — the helper said something (helper.c).
 *
 * Inputs:
 *   topic — its first word
 *   text  — the rest
 */
- (void)
heard:(NSString *)topic text:(NSString *)text
{
    if ([topic isEqualToString:@"state"]) {
        _watching = text;
        self.changed();
    } else if ([topic isEqualToString:@"key"]) {
        if (![_key isEqualToString:text]) {
            _key = text;
            [self compare];
        }
    } else if ([topic isEqualToString:@"dirty"]) {
        [self check];
    } else if ([topic isEqualToString:@"event"]) {
        [self heard_event:[audit_event event_with_record:text]];
    } else if ([topic isEqualToString:@"snapshot"]) {
        _records = text;
        _answered++;
        _checked_at = [NSDate date];
        [self compare];
    } else if ([topic isEqualToString:@"history"] && _keeps_events) {
        [_events removeAllObjects];
        for (NSString *record in [text componentsSeparatedByString:@"\n"]) {
            audit_event *event = [audit_event event_with_record:record];

            if (event != nil) {
                [_events addObject:event];
            }
        }
        self.changed();
    }
}

/*
 * heard_event: — something happened.
 *
 * Inputs:
 *   event — what; nil is ignored
 */
- (void)
heard_event:(audit_event *)event
{
    if (event == nil) {
        return;
    }
    if (event.alerts) {
        self.alert(event.title, event.program.length > 0
            ? [NSString stringWithFormat:@"%@ %@", event.program, event.detail] : event.detail);
    }
    if (_keeps_events) {
        [_events addObject:event];
        if (_events.count > look_events_max) {
            [_events removeObjectAtIndex:0];
        }
        self.changed();
    }
}

/* ── Comparing ──────────────────────────────────────────────────────────── */

/*
 * compare — compare the last snapshot with what was approved.
 */
- (void)
compare
{
    NSString *records = _records, *key = _key;
    NSUInteger number = _answered;

    if (records == nil || key == nil) {
        return;
    }
    dispatch_async(_queue, ^{
        baseline *approved = nil;
        NSString *why = nil;
        baseline_result result = baseline_load(key, &approved, &why);
        NSArray<finding *> *findings = baseline_findings(approved.records, records);

        dispatch_async(dispatch_get_main_queue(), ^{
            /* A later snapshot is on its way through here itself. */
            if (records == self->_records && key == self->_key && self->_connected) {
                [self show:findings approved:approved result:result why:why];
                [self tell_waiting:number];
            }
        });
    });
}

/*
 * show:approved:result:why: — take over a comparison, and tell the user of
 * differences there were not before.
 *
 * Inputs:
 *   findings — what is there
 *   approved — what was approved, or nil
 *   result   — what reading that came to
 *   why      — why it could not be read, or nil
 */
- (void)
show:(NSArray<finding *> *)findings approved:(baseline *)approved result:(baseline_result)result why:(NSString *)why
{
    NSMutableSet<NSString *> *differences = [NSMutableSet set];
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    monitor_state before = _state;

    for (finding *entry in findings) {
        if (entry.changed) {
            NSString *difference = [NSString stringWithFormat:@"%@\t%@", entry.row_id, entry.current];

            [differences addObject:difference];
            if (![_told containsObject:difference]) {
                [names addObject:[NSString stringWithFormat:@"%@: %@", entry.change, audit_plain_text(entry.name)]];
            }
        }
    }
    _findings = findings;
    _changed_count = differences.count;
    _approved_at = approved.approved_at;
    _problem = why;
    switch (result) {
    case baseline_none:
        _state = monitor_unapproved;
        break;
    case baseline_forged:
        _state = monitor_forged;
        break;
    case baseline_unreadable:
        _state = monitor_no_database;
        break;
    case baseline_good:
        _state = differences.count > 0 ? monitor_changed : monitor_clean;
        _told = differences;
        break;
    }
    if (_state == monitor_forged && before != monitor_forged) {
        self.alert(@"The System Baseline was tampered with", [self summary]);
    }
    if (names.count > 0) {
        self.alert(names.count == 1 ? @"Something changed on this Mac"
                                    : [NSString stringWithFormat:@"%lu things changed on this Mac",
                                                                 (unsigned long)names.count],
                   [[names subarrayWithRange:NSMakeRange(0, MIN(names.count, 3u))] componentsJoinedByString:@"\n"]);
    }
    self.changed();
}

/* ── Approving ──────────────────────────────────────────────────────────── */

/*
 * can_approve — see monitor.h.
 */
- (BOOL)
can_approve
{
    return _state == monitor_unapproved || _state == monitor_forged || _state == monitor_changed ||
           _state == monitor_clean;
}

/*
 * approve_title — see monitor.h.
 */
- (NSString *)
approve_title
{
    return _approved_at == nil ? @"Establish Baseline…" : @"Re-establish Baseline…";
}

/*
 * approve: — see monitor.h.
 */
- (void)
approve:(void (^)(NSError *error))done
{
    NSData *text;
    NSString *reason;

    if (![self can_approve]) {
        done(audit_error(@"Audit has not looked at this Mac yet."));
        return;
    }
    /* What the findings show, not what a snapshot may bring meanwhile. */
    text = baseline_text(_records, [NSDate date]);
    reason = _state == monitor_changed
        ? [NSString stringWithFormat:@"accept %@ into the System Baseline",
                                     _changed_count == 1 ? @"1 change"
                                                         : [NSString stringWithFormat:@"%lu changes",
                                                                                      (unsigned long)_changed_count]]
        : @"make this Mac as it is now the System Baseline";

    [_approver sign:text trusted:_key reason:reason done:^(NSData *signature, NSString *key, NSError *error) {
        if (signature == nil) {
            done(error);
            return;
        }
        dispatch_async(self->_queue, ^{
            NSError *failure = nil;
            BOOL saved = baseline_save(text, signature, &failure);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (saved) {
                    /* Taken as trusted at once: a comparison before the
                     * helper answers would find a signature by no known key.
                     * If the helper trusts another, it says so. */
                    self->_key = key;
                    [self->_client send:[@"pin\t" stringByAppendingString:key]];
                    [self check];
                }
                done(saved ? nil : failure);
            });
        });
    }];
}

/* ── In words ───────────────────────────────────────────────────────────── */

/*
 * summary — see monitor.h.
 */
- (NSString *)
summary
{
    switch (_state) {
    case monitor_no_helper:
        return @"The helper is not running: nothing is watched";
    case monitor_checking:
        return @"Looking at this Mac…";
    case monitor_unapproved:
        return @"There is no System Baseline yet";
    case monitor_forged:
        return @"The System Baseline was altered or removed, and not by you in Audit";
    case monitor_no_database:
        return [@"The System Baseline cannot be read: " stringByAppendingString:_problem ?: @""];
    case monitor_changed:
        return _changed_count == 1 ? @"1 change since the System Baseline"
                                   : [NSString stringWithFormat:@"%lu changes since the System Baseline",
                                                                (unsigned long)_changed_count];
    case monitor_clean:
        return @"Everything is as in the System Baseline";
    }
}

/*
 * watching_text — see monitor.h.
 */
- (NSString *)
watching_text
{
    if (_watching == nil || [_watching isEqualToString:@WATCH_ON]) {
        return @"";
    }
    if ([_watching isEqualToString:@WATCH_NOT_PERMITTED]) {
        return @"Not told of events: the helper needs Full Disk Access";
    }
    if ([_watching isEqualToString:@WATCH_NOT_ENTITLED]) {
        return @"Not told of events: macOS does not accept the helper’s signature";
    }
    return @"Not told of events: Endpoint Security did not start";
}

@end
