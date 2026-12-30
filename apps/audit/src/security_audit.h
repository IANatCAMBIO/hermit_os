/*
 * security_audit.h — a security audit of this Mac, when the user wants one:
 * what the checks find (checks.h), what differs from the System Baseline
 * (changes.h), what Claude adds, which of it the user
 * made an exception of, and fixing the rest.  Main thread only.
 *
 * Exceptions are in the shared database (SHARED_SETTING_AUDIT_EXCEPTIONS), a
 * line for each: the issue's mark, a tab, and the time.  They are not signed,
 * so what is excepted is always shown, last.
 *
 * An audit lists all that the one before did, or more, less only what was
 * resolved in between (audit_memory.h).
 */
#import "checks.h"
#import "monitor.h"

@interface security_audit : NSObject

@property (nonatomic, readonly) NSArray<issue *> *issues;
@property (nonatomic, readonly) NSDate *ran_at;         /* nil before the first audit */
@property (nonatomic, readonly) BOOL busy;
@property (nonatomic, readonly) NSUInteger open_count;  /* issues that are not excepted */
@property (nonatomic, readonly) BOOL outdated;          /* something changed since the checks */

/* The titles of what was listed before the last audit, and is resolved. */
@property (nonatomic, readonly) NSArray<NSString *> *resolved;

/* Called when any of the above has changed. */
@property (nonatomic, copy) void (^changed)(void);

/* What the audit reaches the Mac through; the tests put their own in. */
@property (nonatomic, copy) checks_probe probe;
@property (nonatomic, copy) BOOL (^as_admin)(NSString *command, NSString *prompt, NSString **output, NSString **why);

/*
 * init_with_monitor:advisor: — an audit, not yet run.
 *
 * Inputs:
 *   watcher — has the helper look at the files and settings
 *   asked   — asks Claude, and has what it said of them elsewhere
 *
 * Output: the audit.
 */
- (instancetype)init_with_monitor:(monitor *)watcher advisor:(advisor *)asked;

/*
 * refresh — bring the issues in line with what the monitor sees now, without
 * running the checks: changes come and go.  Does not call changed.
 */
- (void)refresh;

/*
 * run: — do an audit.  macOS asks for an administrator's password, to read
 * the files only root can; without it the audit goes on without them.
 *
 * Inputs:
 *   done — called with nil, or what could not be done
 */
- (void)run:(void (^)(NSString *problem))done;

/*
 * cure: — do what an issue's button does, and audit again.  Not for a
 * remedy_steps or remedy_open, which do nothing to the Mac.
 *
 * Inputs:
 *   entry — the issue
 *   done  — called with nil, or what went wrong; also when the issue is still
 *           there
 */
- (void)cure:(issue *)entry done:(void (^)(NSString *problem))done;

/*
 * except:on:done: — make exceptions of issues, or take that back.  One holds
 * as long as the audit finds the very same.
 *
 * Inputs:
 *   issues — the issues
 *   on     — which
 *   done   — called with nil, or why it could not be saved
 */
- (void)except:(NSArray<issue *> *)issues on:(BOOL)on done:(void (^)(NSString *problem))done;

/*
 * ask:progress:done: — have Claude explain the open issues, and look through
 * everything else for more.  What it raised before is not asked again: that
 * stands.
 *
 * Inputs:
 *   stop     — polled on other threads; YES gives up
 *   progress — called with how much is done, 0 to 1
 *   done     — called with nil, or why not all was looked at
 */
- (void)ask:(BOOL (^)(void))stop progress:(void (^)(double part))progress done:(void (^)(NSString *problem))done;

@end
