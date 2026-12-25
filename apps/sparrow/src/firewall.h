/*
 * firewall.h — the firewall as the app's menu and windows see it: whether it
 * is on, its settings and its profiles, over the engine (engine_client.h) and
 * macOS's filter (filter_control.h).
 *
 * Main thread only.
 */
#import "engine_client.h"
#import "filter_control.h"

typedef NS_ENUM(NSInteger, firewall_state) {
    firewall_off,        /* connections are not checked                      */
    firewall_starting,
    firewall_waiting,    /* for the user to approve the extension            */
    firewall_on,
    firewall_failed,     /* it did not start: `problem` says why             */
};

/* Posted by the firewall when any property below has changed. */
extern NSNotificationName const firewall_changed;
/* Posted by the firewall when its rules may have. */
extern NSNotificationName const firewall_rules_changed;

@interface firewall : NSObject

@property (nonatomic, strong, readonly) engine_client       *engine;
@property (nonatomic, assign, readonly) firewall_state       state;
@property (nonatomic, copy, readonly)   NSString            *problem;
@property (nonatomic, copy, readonly)   NSDictionary        *preferences;  /* LuLu's PREF_ keys; empty until on */
@property (nonatomic, copy, readonly)   NSArray<NSString *> *profiles;     /* without the default one           */
@property (nonatomic, copy, readonly)   NSString            *profile;      /* the one in use; nil = the default  */

/*
 * init_with_engine:filter: — a firewall that is off.
 *
 * Inputs:
 *   engine — the extension
 *   filter — macOS's side
 *
 * Output:
 *   the firewall.
 */
- (instancetype)init_with_engine:(engine_client *)engine filter:(filter_control *)filter;

/*
 * turn_on: — start it: the extension, the filter, then the settings.  Does
 * nothing while it is on or starting.
 *
 * Inputs:
 *   settings — settings to change as it starts, or nil
 */
- (void)turn_on:(NSDictionary *)settings;

/*
 * turn_off: — stop checking connections.  The extension stays installed.
 *
 * Inputs:
 *   done — called once the filter is off, or could not be switched
 */
- (void)turn_off:(void (^)(void))done;

/*
 * flag: — a yes-or-no setting.
 *
 * Inputs:
 *   key — its PREF_ key
 *
 * Output:
 *   its value; NO while it is not known.
 */
- (BOOL)flag:(NSString *)key;

/*
 * change: — change settings of the profile in use.
 *
 * Inputs:
 *   changes — by PREF_ key
 */
- (void)change:(NSDictionary *)changes;

/*
 * add_profile:done:, use_profile:done:, delete_profile:done: — the engine's,
 * with everything here and the rules read again after.
 *
 * Inputs:
 *   name — the profile; nil to use the default one
 *   done — whether it worked
 */
- (void)add_profile:(NSString *)name done:(void (^)(BOOL ok))done;
- (void)use_profile:(NSString *)name done:(void (^)(BOOL ok))done;
- (void)delete_profile:(NSString *)name done:(void (^)(BOOL ok))done;

/*
 * uninstall: — delete the rules and settings, and take the filter and the
 * extension out of macOS.  It goes on past a step that fails.
 *
 * Inputs:
 *   done — nil, or what is left behind
 */
- (void)uninstall:(void (^)(NSString *problem))done;

@end

/*
 * firewall_was_set_up — whether the firewall has ever been on here: its
 * settings file exists and is dated.
 *
 * Output:
 *   YES if so.
 */
BOOL firewall_was_set_up(void);

/*
 * firewall_profile_problem — what is wrong with a name for a new profile.
 *
 * Inputs:
 *   name     — the name
 *   existing — the profiles there are
 *
 * Output:
 *   nil, or a line for the user.
 */
NSString *firewall_profile_problem(NSString *name, NSArray<NSString *> *existing);
