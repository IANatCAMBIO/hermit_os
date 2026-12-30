/*
 * audit_memory.h — what one audit has to know of those before it, so that a
 * finding goes only when it was resolved: when an audit looked, and it was no
 * longer there.  A tool that failed, a password not given or another answer
 * by Claude takes nothing off the list.  Main thread only.
 *
 * It is kept in the shared database (SHARED_SETTING_AUDIT_MEMORY) as JSON.
 * Any program of the user's can write there, so what is read back never has a
 * button, and what only root could read is not stored.
 */
#import "issue.h"

/* Something Claude would look at, among what the checks say nothing about. */
@interface claude_flag : NSObject
@property (nonatomic, copy) NSString *value;            /* the finding's, when Claude judged it */
@property (nonatomic, assign) advice_level level;
@property (nonatomic, copy) NSString *note;
@property (nonatomic, copy) NSString *why, *fix;        /* nil until it was explained */
@end

@interface audit_memory : NSObject

/* All that is to be stored. */
@property (nonatomic, readonly) NSString *text;

/* Whether Claude raised something, or took it back, since this was last set
 * to NO. */
@property (nonatomic, assign) BOOL flags_changed;

/*
 * recall: — take over what was stored.
 *
 * Inputs:
 *   stored — text's; nil, or anything else, is nothing
 */
- (void)recall:(NSString *)stored;

/*
 * keep:unseen:findings: — what the checks found, with what they found before
 * and could not look at now.
 *
 * Inputs:
 *   found    — what they found now
 *   unseen   — what they could not look at (checks.h)
 *   findings — what the helper sees now
 *
 * Output: the issues, the worst first, always in the same order.
 */
- (NSArray<issue *> *)keep:(NSArray<issue *> *)found unseen:(NSArray<NSString *> *)unseen
                  findings:(NSArray<finding *> *)findings;

/*
 * flag_for: — what Claude holds against a finding.  Once raised it stays for
 * as long as the finding is as it was, and after that until Claude has judged
 * it as it is now.
 *
 * Inputs:
 *   entry — the finding, with the advice there is now
 *
 * Output: the flag, or nil.
 */
- (claude_flag *)flag_for:(finding *)entry;

/*
 * forget_gone: — let go of the flags of what is no longer there.
 *
 * Inputs:
 *   findings — what the helper sees now
 */
- (void)forget_gone:(NSArray<finding *> *)findings;

/*
 * note: — remember that issues were listed.
 *
 * Inputs:
 *   issues — them
 */
- (void)note:(NSArray<issue *> *)issues;

/*
 * settle: — an audit is done: what was listed since the one before, and is
 * resolved.
 *
 * Inputs:
 *   issues — all there are now
 *
 * Output: the titles, sorted.
 */
- (NSArray<NSString *> *)settle:(NSArray<issue *> *)issues;

@end
