/*
 * security_audit.m — a security audit of this Mac.
 */
#import "security_audit.h"

#import "audit_event.h"
#import "audit_memory.h"
#import "changes.h"
#import "shared_subprocess.h"

#include "shared_db.h"

static NSString *const read_prompt =
    @"Audit reads the scheduled jobs, sudo rules and sign-in keys that only an administrator can see.";

@implementation security_audit {
    monitor *_monitor;
    advisor *_advisor;
    dispatch_queue_t _queue;                    /* checks, and the database */
    NSString *_protected;                       /* what only root can read, as last read; nil: not read */
    audit_memory *_memory;
    BOOL _recalled;                             /* what was stored is in it */
    NSArray<issue *> *_found;                   /* by the checks */
    NSArray<issue *> *_changes;                 /* since the baseline, that _found is not about */
    NSArray<NSString *> *_seen;                 /* the values they looked at */
    NSMutableDictionary<NSString *, NSDate *> *_exceptions;     /* by mark */
}

/*
 * init_with_monitor:advisor: — see security_audit.h.
 */
- (instancetype)
init_with_monitor:(monitor *)watcher advisor:(advisor *)asked
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _monitor = watcher;
    _advisor = asked;
    _queue = dispatch_queue_create("audit.security_audit", DISPATCH_QUEUE_SERIAL);
    _exceptions = [NSMutableDictionary dictionary];
    _issues = @[];
    _found = @[];
    _changes = @[];
    _resolved = @[];
    _memory = [[audit_memory alloc] init];
    _changed = ^{ };
    _probe = checks_tool();
    _as_admin = ^BOOL(NSString *command, NSString *prompt, NSString **output, NSString **why) {
        return shared_admin_run(command, prompt, output, why);
    };
    return self;
}

/* ── Exceptions ─────────────────────────────────────────────────────────── */

/*
 * read_exceptions — the exceptions as stored.
 *
 * Inputs:
 *   text — the setting; nil for none
 *
 * Output: when each was made, by mark.
 */
static NSMutableDictionary<NSString *, NSDate *> *
read_exceptions(NSString *text)
{
    NSMutableDictionary<NSString *, NSDate *> *exceptions = [NSMutableDictionary dictionary];

    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];

        if (fields.count == 2) {
            exceptions[fields[0]] = [NSDate dateWithTimeIntervalSince1970:fields[1].doubleValue];
        }
    }
    return exceptions;
}

/*
 * except:on:done: — see security_audit.h.
 */
- (void)
except:(NSArray<issue *> *)issues on:(BOOL)on done:(void (^)(NSString *problem))done
{
    NSMutableDictionary<NSString *, NSDate *> *wanted = [_exceptions mutableCopy];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    for (issue *entry in issues) {
        wanted[entry.mark] = on ? [NSDate date] : nil;
    }
    for (NSString *mark in wanted) {
        [lines addObject:[NSString stringWithFormat:@"%@\t%lld", mark, (long long)wanted[mark].timeIntervalSince1970]];
    }
    dispatch_async(_queue, ^{
        NSError *error = nil;
        BOOL saved = baseline_set_setting(SHARED_SETTING_AUDIT_EXCEPTIONS, [lines componentsJoinedByString:@"\n"], &error);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (saved) {
                self->_exceptions = wanted;
                [self show];
            }
            done(saved ? nil : error.localizedDescription);
        });
    });
}

/* ── The issues ─────────────────────────────────────────────────────────── */

/*
 * values — what there is of the findings now.
 *
 * Inputs:
 *   findings — them
 *
 * Output: the values, in their order.
 */
static NSArray<NSString *> *
values(NSArray<finding *> *findings)
{
    return [[findings filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"current != nil"]]
        valueForKey:@"current"];
}

/*
 * uncovered — what is as in the baseline, and what the checks have nothing to
 * say about and did not read.
 *
 * Output: the findings.
 */
- (NSArray<finding *> *)
uncovered
{
    NSMutableArray<finding *> *findings = [NSMutableArray array];

    for (finding *entry in _monitor.findings) {
        BOOL covered = entry.current == nil || entry.changed || checks_reads(entry);

        for (issue *one in [_found arrayByAddingObjectsFromArray:_changes]) {
            covered = covered || [one is_about:entry];
        }
        if (!covered) {
            [findings addObject:entry];
        }
    }
    return findings;
}

/*
 * outdated — see security_audit.h.
 */
- (BOOL)
outdated
{
    return _ran_at != nil && ![_seen isEqualToArray:values(_monitor.findings)];
}

/*
 * claude_issue — an issue that Claude raised.
 *
 * Inputs:
 *   entry — the finding it is about
 *   flag  — what Claude holds against it
 *
 * Output: the issue.
 */
static issue *
claude_issue(finding *entry, claude_flag *flag)
{
    NSString *name = audit_plain_text(entry.name);
    issue *made = [[issue alloc] init];

    made.row_id = entry.row_id;
    made.by_claude = YES;
    made.severity = flag.level == advice_problem ? issue_high : issue_low;
    made.title = [NSString stringWithFormat:@"Claude would look at “%@”", name.lastPathComponent];
    made.found = [NSString stringWithFormat:@"%@\n%@%@", name, changes_value(entry.current),
                                            [flag.value isEqualToString:entry.current] ? @""
                                                : @"\nIt has changed since Claude looked at it. Ask Claude again."];
    made.advice_level = flag.level;             /* until it is explained */
    made.advice = flag.note;
    made.why = flag.why;
    made.fix = flag.fix;
    made.path = name.isAbsolutePath ? name : nil;
    made.basis = entry.current;
    return made;
}

/*
 * store — save what the next audit has to know.
 *
 * Inputs:
 *   done — called with nil, or why it could not be saved
 */
- (void)
store:(void (^)(NSString *problem))done
{
    NSString *text = _memory.text;

    _memory.flags_changed = NO;
    /* What could not be read is not to be written over. */
    if (!_recalled) {
        done(nil);
        return;
    }
    dispatch_async(_queue, ^{
        NSError *error = nil;
        BOOL saved = baseline_set_setting(SHARED_SETTING_AUDIT_MEMORY, text, &error);

        dispatch_async(dispatch_get_main_queue(), ^{
            done(saved ? nil : [@"What was found could not be saved for the next audit. "
                                   stringByAppendingString:error.localizedDescription]);
        });
    });
}

/*
 * refresh — see security_audit.h.
 */
- (void)
refresh
{
    NSMutableArray<issue *> *issues = [_found mutableCopy];
    NSMapTable<issue *, claude_flag *> *raised = [NSMapTable strongToStrongObjectsMapTable];
    NSArray<finding *> *others;

    if (_ran_at == nil) {
        return;
    }
    /* Without a baseline to compare with, the changes known are still there. */
    if (_monitor.state != monitor_no_database && _monitor.state != monitor_forged) {
        _changes = changes_issues(_monitor.findings, _found);
    }
    [issues addObjectsFromArray:_changes];
    others = [self uncovered];
    [_advisor fill:others];
    [_memory forget_gone:_monitor.findings];
    for (finding *entry in others) {
        claude_flag *flag = [_memory flag_for:entry];

        if (flag != nil) {
            issue *made = claude_issue(entry, flag);

            [issues addObject:made];
            [raised setObject:flag forKey:made];
        }
    }
    [_advisor fill_issues:issues];
    for (issue *entry in raised) {
        [raised objectForKey:entry].why = entry.why;
        [raised objectForKey:entry].fix = entry.fix;
    }
    [_memory note:issues];
    _open_count = 0;
    for (issue *entry in issues) {
        entry.excepted_at = _exceptions[entry.mark];
        _open_count += entry.excepted_at == nil;
    }
    _issues = issues;
    if (_memory.flags_changed && !_busy) {
        /* If it fails, the next audit saves it, and says when it cannot. */
        [self store:^(NSString *problem) { }];
    }
}

/*
 * show — put the issues together, and have them shown.
 */
- (void)
show
{
    [self refresh];
    self.changed();
}

/* ── Auditing ───────────────────────────────────────────────────────────── */

/*
 * look_with:done: — have the helper look, and run the checks.
 *
 * Inputs:
 *   problem — what went wrong already, for done; nil for nothing
 *   done    — run:'s
 */
- (void)
look_with:(NSString *)problem done:(void (^)(NSString *problem))done
{
    [_monitor look:^(BOOL seen) {
        NSArray<finding *> *findings = self->_monitor.findings;
        NSString *protected = self->_protected;
        checks_probe probe = self.probe;

        if (!seen) {
            self->_busy = NO;
            self.changed();
            done(@"Audit’s helper is not running. Audit ▸ Check Setup… says what is missing.");
            return;
        }
        dispatch_async(self->_queue, ^{
            NSArray<NSString *> *unseen = nil;
            NSArray<issue *> *found = checks_run(findings, protected, probe, &unseen);
            NSString *stored = nil, *memory = nil, *why = nil;
            BOOL read = baseline_setting(SHARED_SETTING_AUDIT_EXCEPTIONS, &stored, &why) &&
                        baseline_setting(SHARED_SETTING_AUDIT_MEMORY, &memory, &why);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (read) {
                    self->_exceptions = read_exceptions(stored);
                }
                if (read && !self->_recalled) {
                    [self->_memory recall:memory];
                    self->_recalled = YES;
                }
                self->_found = [self->_memory keep:found unseen:unseen findings:findings];
                self->_seen = values(findings);
                self->_ran_at = [NSDate date];
                [self refresh];
                self->_resolved = [self->_memory settle:self->_issues];
                [self store:^(NSString *trouble) {
                    self->_busy = NO;
                    [self show];
                    done(problem ?: read ? trouble : [@"Your exceptions and the last audit cannot be read. "
                                                         stringByAppendingString:why]);
                }];
            });
        });
    }];
}

/*
 * run: — see security_audit.h.
 */
- (void)
run:(void (^)(NSString *problem))done
{
    NSString *printed = nil, *why = nil, *problem = nil;

    if (_busy) {
        return;
    }
    _busy = YES;
    self.changed();
    if (!self.as_admin(checks_protected_command(_monitor.findings), read_prompt, &printed, &why)) {
        problem = why == nil ? nil : [@"The files only root can read were left out. " stringByAppendingString:why];
        printed = nil;
    }
    _protected = printed;
    [self look_with:problem done:done];
}

/*
 * cure:done: — see security_audit.h.
 */
- (void)
cure:(issue *)entry done:(void (^)(NSString *problem))done
{
    remedy *cure = entry.cure;
    NSString *row_id = entry.row_id;
    void (^finish)(NSString *) = ^(NSString *problem) {
        if (problem != nil) {
            self->_busy = NO;
            self.changed();
            done(problem);
            return;
        }
        [self look_with:nil done:^(NSString *trouble) {
            BOOL there = [[self->_issues valueForKey:@"row_id"] containsObject:row_id];

            done(trouble ?: there ? @"It was done, but the audit still finds the problem. Something may have set it back, such "
                                      "as your employer’s management software." : nil);
        }];
    };

    if (_busy || cure == nil || cure.kind == remedy_steps || cure.kind == remedy_open) {
        return;
    }
    _busy = YES;
    self.changed();
    if (cure.kind == remedy_trash) {
        dispatch_async(_queue, ^{
            NSString *problem = remedy_own_file(cure.subject);

            dispatch_async(dispatch_get_main_queue(), ^{
                finish(problem);
            });
        });
    } else {
        /* What only root can read is read again with the same password. */
        NSString *command = [NSString stringWithFormat:@"{ %@; } >/dev/null && { %@; }", cure.subject,
                                                       checks_protected_command(_monitor.findings)];
        NSString *printed = nil, *why = nil;
        BOOL ran = self.as_admin(command, [NSString stringWithFormat:@"Audit wants to fix this: %@.", entry.title], &printed,
                                 &why);

        if (ran) {
            _protected = printed;
        }
        finish(ran ? nil : why ?: @"Nothing was changed: no password was given.");
    }
}

/* ── Claude ─────────────────────────────────────────────────────────────── */

/*
 * ask:progress:done: — see security_audit.h.  Both questions at once; then
 * what Claude added is explained too.
 */
- (void)
ask:(BOOL (^)(void))stop progress:(void (^)(double part))progress done:(void (^)(NSString *problem))done
{
    NSArray<issue *> *open = [_issues filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"excepted_at == nil"]];
    NSArray<finding *> *others = [[self uncovered] filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(finding *entry, NSDictionary *bindings) {
            return ![[self->_memory flag_for:entry].value isEqualToString:entry.current];
        }]];
    const double all = MAX(open.count + others.count, 1u);
    dispatch_group_t group = dispatch_group_create();
    __block NSUInteger explained = 0, judged = 0;
    __block NSString *problem = nil;
    void (^ended)(NSString *) = ^(NSString *why) {
        problem = problem ?: why;
        dispatch_group_leave(group);
    };

    dispatch_group_enter(group);
    [_advisor explain:open stop:stop progress:^(NSUInteger count) {
        explained = count;
        progress((explained + judged) / all);
    } done:ended];
    dispatch_group_enter(group);
    [_advisor ask:others stop:stop progress:^(NSUInteger count) {
        judged = count;
        progress((explained + judged) / all);
    } done:ended];
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        NSArray<issue *> *added;

        [self show];
        added = [self->_issues filteredArrayUsingPredicate:
            [NSPredicate predicateWithFormat:@"by_claude == YES AND why == nil AND excepted_at == nil"]];
        if (added.count == 0 || stop()) {
            [self store:^(NSString *trouble) {
                done(problem ?: trouble);
            }];
            return;
        }
        [self->_advisor explain:added stop:stop progress:^(NSUInteger count) { } done:^(NSString *why) {
            [self show];
            [self store:^(NSString *trouble) {
                done(problem ?: why ?: trouble);
            }];
        }];
    });
}

@end
