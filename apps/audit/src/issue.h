/*
 * issue.h — something a security audit found: what, why it could be a
 * problem, and how to fix it.
 */
#import "advisor.h"
#import "remedy.h"

typedef NS_ENUM(NSInteger, issue_severity) {
    issue_low,
    issue_medium,
    issue_high,
};

@interface issue : NSObject

@property (nonatomic, copy) NSString *row_id;       /* the same from one audit to the next      */
@property (nonatomic, assign) issue_severity severity;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *found;        /* what is there, on this Mac               */
@property (nonatomic, copy) NSString *why;          /* it could be a problem                    */
@property (nonatomic, copy) NSString *fix;          /* how to, in words                         */
@property (nonatomic, strong) remedy *cure;         /* what the button does; nil for no button  */
@property (nonatomic, copy) NSString *path;         /* the file it is about; nil for none       */
@property (nonatomic, assign) BOOL by_claude;       /* Audit's own checks did not see it        */

/* The file it is about could not be read this time. */
@property (nonatomic, assign) BOOL unread;

/* It tells what is in a file only root can read: not to be stored. */
@property (nonatomic, assign) BOOL guarded;

/* An earlier audit found it, and the last one could not look. */
@property (nonatomic, assign) BOOL carried;

/* How what it is about differs from the System Baseline; nil when it does not,
 * and when found says so. */
@property (nonatomic, copy) NSString *since_baseline;

/* When the user made an exception of it; nil when not. */
@property (nonatomic, strong) NSDate *excepted_at;

/* What Claude makes of it, for this Mac. */
@property (nonatomic, assign) advice_level advice_level;
@property (nonatomic, copy) NSString *advice;

/* To sort by: what is open before what is excepted, then by severity. */
@property (nonatomic, readonly) NSInteger rank;

/* The record it rests on (snapshot.h), with a file's hash or an app's signer;
 * nil when only what was found counts. */
@property (nonatomic, copy) NSString *basis;

/* It and what it rests on, as one text: an exception, and advice, hold for
 * that alone, not for whatever is found in the same place later. */
@property (nonatomic, readonly) NSString *mark;

/*
 * is_about: — whether it is about a finding.
 *
 * Inputs:
 *   entry — the finding
 *
 * Output: YES if so.
 */
- (BOOL)is_about:(finding *)entry;

@end

/*
 * issue_severity_text — a severity in words.
 *
 * Inputs:
 *   severity — the severity
 *
 * Output: "Low", "Medium" or "High".
 */
NSString *issue_severity_text(issue_severity severity);
