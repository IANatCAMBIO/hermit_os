/*
 * mount_health.h — whether each mount answers.  Every few minutes its folder
 * is listed, with a time limit, and the system log is searched for errors of
 * the mounts.  Main thread only.
 *
 * A mount that has just been made, or whose Mac has just woken, can take a
 * minute to answer, so one is only called stuck after failing for a while.
 */
#import "mounts.h"

typedef NS_ENUM(NSInteger, mount_state) {
    mount_state_not_allowed,    /* off in System Settings */
    mount_state_stuck,          /* has not answered for a while */
    mount_state_errors,         /* answers, with errors in the log */
    mount_state_checking,       /* not known yet, or failing only just now */
    mount_state_ok,
};

/* One mount's record: what the checks said, and what to make of it. */
@interface health_record : NSObject

/*
 * checked:at: — note a check.
 *
 * Inputs:
 *   answered — whether the mount did
 *   now      — when
 */
- (void)checked:(BOOL)answered at:(NSDate *)now;

/*
 * state_at: — what to call it.
 *
 * Inputs:
 *   now — the time
 *
 * Output: mount_state_checking, _ok or _stuck.
 */
- (mount_state)state_at:(NSDate *)now;

/*
 * should_tell_at: — whether the user should be told now that it is stuck:
 * once each time it gets stuck.
 *
 * Inputs:
 *   now — the time
 *
 * Output: YES the first time it is asked while the mount is stuck.
 */
- (BOOL)should_tell_at:(NSDate *)now;

@end

@interface mount_health : NSObject

/* Called when a mount's state may have changed. */
@property (nonatomic, copy) void (^changed)(void);

/* Called when a mount has got stuck. */
@property (nonatomic, copy) void (^stuck)(mount_record *mount);

/*
 * watch: — the mounts to check from now on; a new one is checked at once.
 *
 * Inputs:
 *   mounted — the mounts; empty while signed out, when none can answer
 */
- (void)watch:(NSArray<mount_record *> *)mounted;

/*
 * forget: — start a mount's record again: it has been mounted anew.
 *
 * Inputs:
 *   ident — its identifier
 */
- (void)forget:(NSString *)ident;

/*
 * state_of: — how a mount is.
 *
 * Inputs:
 *   mount — the mount
 *
 * Output: its state.
 */
- (mount_state)state_of:(mount_record *)mount;

@end
