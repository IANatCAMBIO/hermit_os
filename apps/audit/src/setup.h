/*
 * setup.h — whether everything Audit needs is in place: the certificate, the
 * helper, macOS's permissions, the baseline.  setup_look finds out how
 * things are, setup_steps says what that means and what to do about it.
 */
#import "monitor.h"
#import "shared_notice.h"

/* The certificate the app is signed with. */
typedef NS_ENUM(NSInteger, setup_certificate) {
    certificate_none,           /* signed ad hoc, or not at all              */
    certificate_expired,
    certificate_untrusted,      /* not trusted for code signing on this Mac  */
    certificate_good,
};

/* The helper's files. */
typedef NS_ENUM(NSInteger, setup_helper) {
    helper_missing,             /* it, or its launchd job                    */
    helper_exposed,             /* others than root can change one of them   */
    helper_other_signer,        /* not signed as the app is, or altered      */
    helper_other_build,         /* not the one built along with this app     */
    helper_good,
};

/* How things are. */
@interface setup_facts : NSObject
@property (nonatomic, assign) setup_certificate certificate;
@property (nonatomic, copy) NSString *certificate_name;     /* nil for none */
@property (nonatomic, strong) NSDate *certificate_ends;
@property (nonatomic, assign) setup_helper helper;
@property (nonatomic, assign) monitor_state state;
@property (nonatomic, copy) NSString *watching;             /* monitor's */
@property (nonatomic, strong) NSDate *approved_at;          /* monitor's */
@property (nonatomic, copy) NSString *database_problem;     /* nil: it can be read */
@property (nonatomic, copy) NSString *confirm_problem;      /* nil: the user can confirm a baseline */
@property (nonatomic, assign) shared_notice_permission notices;
@property (nonatomic, assign) BOOL notices_wanted;          /* the user's choice in General */
@property (nonatomic, assign) BOOL at_login;
@end

typedef NS_ENUM(NSInteger, setup_state) {
    setup_done,
    setup_needed,
    setup_advised,              /* Audit works without it                    */
    setup_waiting,              /* cannot be told before an earlier step     */
};

/* What a step's button does. */
typedef NS_ENUM(NSInteger, setup_action) {
    setup_action_none,
    setup_action_copy,          /* copy the step's command                   */
    setup_action_keychain,      /* open Keychain Access                      */
    setup_action_access,        /* System Settings, at Full Disk Access      */
    setup_action_review,        /* the window, at Baseline                   */
    setup_action_ask_notices,   /* have macOS ask                            */
    setup_action_notices,       /* System Settings, at Notifications         */
    setup_action_general,       /* the General section                       */
};

/* One line of the checklist. */
@interface setup_step : NSObject
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) setup_state state;
@property (nonatomic, readonly) NSString *detail;
@property (nonatomic, readonly) setup_action action;
@property (nonatomic, readonly) NSString *command;          /* for setup_action_copy */
@end

/* How many steps there are, always. */
enum { setup_step_count = 8 };

/*
 * setup_look — find out how things are.  Changes nothing.
 *
 * Inputs:
 *   app     — the app's bundle, whose signature the helper's has to match
 *   watcher — what is known of the helper
 *   done    — called on the main thread with the facts
 */
void setup_look(NSURL *app, monitor *watcher, void (^done)(setup_facts *facts));

/*
 * setup_steps — the checklist.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: setup_step_count steps, in the order to do them.
 */
NSArray<setup_step *> *setup_steps(setup_facts *facts);

/*
 * setup_summary — the checklist in a sentence.
 *
 * Inputs:
 *   steps — the steps
 *
 * Output: the text.
 */
NSString *setup_summary(NSArray<setup_step *> *steps);
