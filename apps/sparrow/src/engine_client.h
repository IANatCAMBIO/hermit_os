/*
 * engine_client.h — talking to the network extension: LuLu's engine
 * (vendor/lulu), which runs as root in a process of its own, holds the rules
 * and the settings, and decides every connection.
 *
 * Every call returns at once.  Its answer comes on the main queue: nil (or
 * NO, or -1) when the extension could not be reached.  Keys of settings and
 * rules are LuLu's (consts.h).  Main thread only.
 */
#import <Foundation/Foundation.h>

@interface engine_client : NSObject

/* A connection nobody has decided about.  `reply` is called once, with the
 * alert plus the answer (rule_text.h makes it). */
@property (nonatomic, copy) void (^alert_handler)(NSDictionary *alert, void (^reply)(NSDictionary *answer));

/* The extension changed its rules by itself. */
@property (nonatomic, copy) void (^rules_handler)(void);

/* The extension went away: alerts on screen can no longer be answered. */
@property (nonatomic, copy) void (^lost_handler)(void);

/* ... and none took its place. */
@property (nonatomic, copy) void (^gone_handler)(void);

/*
 * check_in:done: — connect, and wait for the extension to answer.  It takes
 * a moment to start, so this is tried once a second.
 *
 * Inputs:
 *   tries — how many times, at least 1
 *   done  — YES once it has answered, NO when it never did
 */
- (void)check_in:(NSInteger)tries done:(void (^)(BOOL answered))done;

/*
 * read_preferences: — the settings of the profile in use.
 *
 * Inputs:
 *   done — receives them
 */
- (void)read_preferences:(void (^)(NSDictionary *preferences))done;

/*
 * change_preferences:done: — change some settings.
 *
 * Inputs:
 *   changes — the settings to change
 *   done    — receives all of them as they are then
 */
- (void)change_preferences:(NSDictionary *)changes done:(void (^)(NSDictionary *preferences))done;

/*
 * read_rules: — every rule.
 *
 * Inputs:
 *   done — receives them as the engine keeps them: a dictionary per program,
 *          with its Rule objects under KEY_RULES
 */
- (void)read_rules:(void (^)(NSDictionary *rules))done;

/*
 * add_rule: — add a rule.  A read_rules: after it includes it.
 *
 * Inputs:
 *   info — the rule (rule_form.h makes one)
 */
- (void)add_rule:(NSDictionary *)info;

/*
 * delete_rule:uuid: — delete a rule.
 *
 * Inputs:
 *   key  — its program's key
 *   uuid — its own
 */
- (void)delete_rule:(NSString *)key uuid:(NSString *)uuid;

/*
 * set_rule:uuid:enabled: — switch a rule off, or on again.
 *
 * Inputs:
 *   key     — its program's key
 *   uuid    — its own
 *   enabled — whether it applies
 */
- (void)set_rule:(NSString *)key uuid:(NSString *)uuid enabled:(BOOL)enabled;

/*
 * import_rules:user_only:done: — replace the rules.
 *
 * Inputs:
 *   rules     — the new ones, as read_rules: gives them
 *   user_only — YES to replace only those the user made
 *   done      — whether it worked
 */
- (void)import_rules:(NSDictionary *)rules user_only:(BOOL)user_only done:(void (^)(BOOL imported))done;

/*
 * clean_up_rules:done: — delete rules that can no longer apply.
 *
 * Inputs:
 *   full — YES to include those of programs that are gone from the disk;
 *          NO for only expired rules and those of a process that ended
 *   done — how many were deleted, -1 on failure
 */
- (void)clean_up_rules:(BOOL)full done:(void (^)(NSInteger count))done;

/*
 * read_profiles: — the profiles.
 *
 * Inputs:
 *   done — receives their names, and the one in use: nil for the default one
 */
- (void)read_profiles:(void (^)(NSArray<NSString *> *names, NSString *current))done;

/*
 * add_profile:preferences:done: — make a profile with the standard rules,
 * and switch to it.
 *
 * Inputs:
 *   name        — its name (firewall_profile_problem has passed it)
 *   preferences — its settings
 *   done        — whether it worked
 */
- (void)add_profile:(NSString *)name preferences:(NSDictionary *)preferences done:(void (^)(BOOL added))done;

/*
 * use_profile:done: — switch to a profile.
 *
 * Inputs:
 *   name — its name, nil for the default one
 *   done — whether it worked
 */
- (void)use_profile:(NSString *)name done:(void (^)(BOOL switched))done;

/*
 * delete_profile:done: — delete a profile with its rules.  If it was in use
 * the default one is used from then on.
 *
 * Inputs:
 *   name — its name
 *   done — whether it worked
 */
- (void)delete_profile:(NSString *)name done:(void (^)(BOOL deleted))done;

/*
 * delete_data: — delete every rule, setting and profile, for uninstalling.
 *
 * Inputs:
 *   done — whether it worked
 */
- (void)delete_data:(void (^)(BOOL deleted))done;

@end
