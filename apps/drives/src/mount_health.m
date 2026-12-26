/*
 * mount_health.m — whether each mount answers.
 */
#import "mount_health.h"

#import "provider_log.h"

static const NSTimeInterval check_every = 5 * 60;
static const NSTimeInterval check_again = 15;       /* a mount that is failing      */
static const NSTimeInterval answer_limit = 20;
static const NSTimeInterval stuck_after = 90;       /* failing for this long        */
static const NSInteger log_minutes = 5;             /* as far back as the last look */

@implementation health_record {
    BOOL _checked;
    NSDate *_failing;       /* since when; nil while it answers */
    BOOL _told;
}

/*
 * checked:at: — see mount_health.h.
 */
- (void)
checked:(BOOL)answered at:(NSDate *)now
{
    _checked = YES;
    if (answered) {
        _failing = nil;
        _told = NO;
    } else {
        _failing = _failing ?: now;
    }
}

/*
 * state_at: — see mount_health.h.
 */
- (mount_state)
state_at:(NSDate *)now
{
    if (!_checked) {
        return mount_state_checking;
    }
    if (_failing == nil) {
        return mount_state_ok;
    }
    return [now timeIntervalSinceDate:_failing] >= stuck_after ? mount_state_stuck : mount_state_checking;
}

/*
 * should_tell_at: — see mount_health.h.
 */
- (BOOL)
should_tell_at:(NSDate *)now
{
    if (_told || [self state_at:now] != mount_state_stuck) {
        return NO;
    }
    _told = YES;
    return YES;
}

@end

@implementation mount_health {
    NSArray<mount_record *> *_mounted;
    NSMutableDictionary<NSString *, health_record *> *_records;
    NSMutableSet<NSString *> *_asked;       /* whose folder is being listed: a stuck one never returns */
    NSSet<NSString *> *_logged;             /* with errors in the log */
    NSTimer *_timer;
}

/*
 * init — a watch over nothing yet.
 *
 * Output: the watch.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _mounted = @[];
    _records = [NSMutableDictionary dictionary];
    _asked = [NSMutableSet set];
    _logged = [NSSet set];

    __weak mount_health *weak_self = self;

    _timer = [NSTimer scheduledTimerWithTimeInterval:check_every repeats:YES block:^(NSTimer *timer) {
        [weak_self check_all];
    }];
    _timer.tolerance = check_every / 10;
    return self;
}

/*
 * dealloc — stop the clock.
 */
- (void)
dealloc
{
    [_timer invalidate];
}

/*
 * watch: — see mount_health.h.
 */
- (void)
watch:(NSArray<mount_record *> *)mounted
{
    NSArray<NSString *> *idents;

    /* One that is not allowed cannot answer. */
    _mounted = [mounted filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"allowed == YES"]];
    idents = [_mounted valueForKey:@"ident"];
    for (NSString *ident in _records.allKeys) {
        if (![idents containsObject:ident]) {
            [_records removeObjectForKey:ident];
        }
    }
    for (mount_record *mount in _mounted) {
        if (_records[mount.ident] == nil) {
            [self check:mount];
        }
    }
}

/*
 * forget: — see mount_health.h.
 */
- (void)
forget:(NSString *)ident
{
    [_records removeObjectForKey:ident];
}

/*
 * state_of: — see mount_health.h.
 */
- (mount_state)
state_of:(mount_record *)mount
{
    health_record *record = _records[mount.ident];
    mount_state state = record != nil ? [record state_at:[NSDate date]] : mount_state_checking;

    if (!mount.allowed) {
        return mount_state_not_allowed;
    }
    return state == mount_state_ok && [_logged containsObject:mount.ident] ? mount_state_errors : state;
}

/*
 * check_all — check every mount, and the log.
 */
- (void)
check_all
{
    NSArray<NSString *> *idents = [_mounted valueForKey:@"ident"];

    if (idents.count == 0) {
        return;
    }
    for (mount_record *mount in _mounted) {
        [self check:mount];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableSet<NSString *> *logged = [NSMutableSet set];

        for (NSString *line in provider_log_read(log_minutes)) {
            if (provider_log_kind(line) == log_line_mount_error) {
                for (NSString *ident in idents) {
                    if ([line containsString:ident]) {
                        [logged addObject:ident];
                    }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_logged = logged;
            [self tell_changed];
        });
    });
}

/*
 * check: — list a mount's folder and note whether that worked in time.  One
 * still being listed since an earlier check has not answered.
 *
 * Inputs:
 *   mount — the mount
 */
- (void)
check:(mount_record *)mount
{
    NSString *ident = mount.ident;
    __block BOOL answered = NO;

    if (_records[ident] == nil) {
        _records[ident] = [[health_record alloc] init];
    }
    if ([_asked containsObject:ident] || mount.folder == nil) {
        [self note:mount answered:NO];
        return;
    }
    [_asked addObject:ident];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL listed = [NSFileManager.defaultManager contentsOfDirectoryAtPath:mount.folder error:NULL] != nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            answered = YES;
            [self->_asked removeObject:ident];
            [self note:mount answered:listed];
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(answer_limit * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!answered) {
            [self note:mount answered:NO];
        }
    });
}

/*
 * note:answered: — note a check of a mount; a failing one is checked again
 * soon.
 *
 * Inputs:
 *   mount    — the mount
 *   answered — whether it did
 */
- (void)
note:(mount_record *)mount answered:(BOOL)answered
{
    health_record *record = _records[mount.ident];
    NSDate *now = [NSDate date];

    if (record == nil) {
        return;                 /* unmounted meanwhile */
    }
    [record checked:answered at:now];
    if ([record should_tell_at:now] && self.stuck != nil) {
        self.stuck(mount);
    }
    if (!answered && [record state_at:now] == mount_state_checking) {
        __weak mount_health *weak_self = self;

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(check_again * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weak_self check_failing:mount];
        });
    }
    [self tell_changed];
}

/*
 * check_failing: — check a mount again, if it is still one and still failing.
 *
 * Inputs:
 *   mount — the mount
 */
- (void)
check_failing:(mount_record *)mount
{
    if (_records[mount.ident] != nil && [self state_of:mount] == mount_state_checking) {
        [self check:mount];
    }
}

/*
 * tell_changed — call changed.
 */
- (void)
tell_changed
{
    if (self.changed != nil) {
        self.changed();
    }
}

@end
