/*
 * baseline.h — the System Baseline: the state of the Mac that the user
 * accepted, and how the Mac differs from it now.  Accepting it is approving in
 * the code, as in what is stored.
 *
 * The approved state is one value in the shared database
 * (SHARED_SETTING_AUDIT_BASELINE): a line with the signature in base64, then
 * the text that was signed, which is a line "approved <unix time>" and the
 * snapshot's records as the helper sent them (snapshot.h).  Any program of
 * the user's can write there; only the signature makes it worth believing.
 */
#import <Foundation/Foundation.h>

/* One thing looked at. */
@interface finding : NSObject
@property (nonatomic, copy) NSString *row_id;
@property (nonatomic, copy) NSString *kind;         /* file, app, program, setting */
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *approved;     /* nil: it was not there       */
@property (nonatomic, copy) NSString *current;      /* nil: it is gone             */
@property (nonatomic, assign) BOOL changed;         /* and that matters            */

/* What the advisor made of it (advisor.h): an advice_level, and why. */
@property (nonatomic, assign) NSInteger advice_level;
@property (nonatomic, copy) NSString *advice;

/* "New", "Gone", "Changed", or "" for one that is as approved. */
@property (nonatomic, readonly) NSString *change;
@end

@interface baseline : NSObject
@property (nonatomic, copy) NSString *records;      /* as approved */
@property (nonatomic, strong) NSDate *approved_at;
@end

/*
 * baseline_findings — what is there now against what was approved.
 *
 * A new app is no change, nor is one that was deleted: apps come and go.
 * Another signer is.  A program is a change when it no longer runs.
 *
 * Inputs:
 *   approved — the records approved; nil for none, and nothing has changed
 *   current  — the records now
 *
 * Output: a finding for each thing in either, in their order.
 */
NSArray<finding *> *baseline_findings(NSString *approved, NSString *current);

/*
 * baseline_text — the text to sign, to approve records.
 *
 * Inputs:
 *   records — the records
 *   when    — the time
 *
 * Output: the text.
 */
NSData *baseline_text(NSString *records, NSDate *when);

/*
 * baseline_save — store what was signed.
 *
 * Inputs:
 *   text      — baseline_text's
 *   signature — its signature
 *   error     — receives why not
 *
 * Output: NO if it could not be stored.
 */
BOOL baseline_save(NSData *text, NSData *signature, NSError **error);

/* What reading the baseline came to. */
typedef NS_ENUM(NSInteger, baseline_result) {
    baseline_none,              /* nothing was ever approved             */
    baseline_good,
    baseline_forged,            /* it is not what was signed, or is gone */
    baseline_unreadable,        /* the database cannot be read now       */
};

/*
 * baseline_load — read what was approved, and check its signature.
 *
 * Inputs:
 *   key  — the public key the helper trusts, in hex; empty for none
 *   into — receives it when it is good
 *   why  — receives the reason when the database cannot be read
 *
 * Output: which it is.  With a key trusted and no baseline it is
 *         baseline_forged: something was approved, and someone removed it.
 */
baseline_result baseline_load(NSString *key, baseline **into, NSString **why);

/*
 * baseline_setting — read a value from the shared database, with a
 * connection of its own.  May wait: not on the main thread.
 *
 * Inputs:
 *   name  — the setting
 *   found — receives it, or nil when it is unset
 *   why   — receives the reason on failure
 *
 * Output: NO if the database cannot be read.
 */
BOOL baseline_setting(const char *name, NSString **found, NSString **why);

/*
 * baseline_set_setting — write one, likewise.
 *
 * Inputs:
 *   name  — the setting
 *   value — its value
 *   error — receives why not
 *
 * Output: NO if it was not written.
 */
BOOL baseline_set_setting(const char *name, NSString *value, NSError **error);

/*
 * audit_error — an error with a text.
 *
 * Inputs:
 *   text — what went wrong
 *
 * Output: the error.
 */
NSError *audit_error(NSString *text);
