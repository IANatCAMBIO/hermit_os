/*
 * monitor.h — what Audit knows: whether the Mac is as the user approved it,
 * and what has happened.  Asks the helper to look when it connects, when a
 * watched file changed, once an hour, and when the user wants it.  Main
 * thread only.
 */
#import "approver.h"
#import "audit_event.h"
#import "baseline.h"
#import "helper_client.h"

typedef NS_ENUM(NSInteger, monitor_state) {
    monitor_no_helper,          /* not installed, or not running                 */
    monitor_checking,           /* the first look is not done                    */
    monitor_unapproved,         /* there is no System Baseline yet               */
    monitor_forged,             /* the baseline was tampered with, or lost       */
    monitor_no_database,        /* the baseline cannot be read                   */
    monitor_changed,
    monitor_clean,
};

@interface monitor : NSObject

@property (nonatomic, readonly) monitor_state state;
@property (nonatomic, readonly) NSArray<finding *> *findings;
@property (nonatomic, readonly) NSUInteger changed_count;
@property (nonatomic, readonly) NSArray<audit_event *> *events;     /* while keeps_events */
@property (nonatomic, readonly) NSDate *checked_at;                 /* nil before the first look */
@property (nonatomic, readonly) NSDate *approved_at;                /* nil for never */
@property (nonatomic, readonly) NSString *problem;                  /* why there is no database */

/* What events have come to: watch_events.h's WATCH_ texts; nil when not known. */
@property (nonatomic, readonly) NSString *watching;

/* Whether the events are kept, for a window that shows them; NO at first,
 * so that nothing piles up while Audit sits in the menu bar. */
@property (nonatomic, assign) BOOL keeps_events;

/* Called when any of the above has changed. */
@property (nonatomic, copy) void (^changed)(void);

/* Called for something the user should hear of: an event, or a difference
 * there was not at the last look. */
@property (nonatomic, copy) void (^alert)(NSString *title, NSString *text);

/*
 * init_with_client:approver: — the monitor, not yet started.
 *
 * Inputs:
 *   client — the connection to the helper
 *   signer — signs what is approved
 *
 * Output: the monitor.
 */
- (instancetype)init_with_client:(helper_client *)client approver:(approver *)signer;

/*
 * start — connect, and look once an hour from now on.
 */
- (void)start;

/*
 * check — have the helper look at everything now.
 */
- (void)check;

/*
 * look: — check, and say when the findings are those of that look.
 *
 * Inputs:
 *   then — called with NO if there is no helper to look
 */
- (void)look:(void (^)(BOOL seen))then;

/*
 * can_approve — whether a System Baseline can be established now, the first or
 * another.
 *
 * Output: YES if so.
 */
- (BOOL)can_approve;

/*
 * approve: — make what the findings show the System Baseline, once the user
 * confirms it.
 *
 * Inputs:
 *   done — called with nil, or why it was not done (a code of
 *          NSUserCancelledError when the user said no)
 */
- (void)approve:(void (^)(NSError *error))done;

/*
 * approve_title — what that is called now.
 *
 * Output: a command's title.
 */
- (NSString *)approve_title;

/*
 * summary — the state in a line.
 *
 * Output: the text.
 */
- (NSString *)summary;

/*
 * watching_text — what hearing of events has come to, in a sentence.
 *
 * Output: the text; empty when they are heard, or there is no helper.
 */
- (NSString *)watching_text;

@end
