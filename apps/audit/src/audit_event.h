/*
 * audit_event.h — something the helper heard of, in words.
 */
#import <Foundation/Foundation.h>

@interface audit_event : NSObject
@property (nonatomic, readonly) NSString *row_id;
@property (nonatomic, readonly) NSDate *when;
@property (nonatomic, readonly) NSString *kind;         /* watch_events.h's           */
@property (nonatomic, readonly) NSString *title;        /* the kind in a few words    */
@property (nonatomic, readonly) NSString *program;      /* empty when it is not known */
@property (nonatomic, readonly) NSString *detail;
@property (nonatomic, readonly) NSString *when_text;

/* Whether it is worth a notification.  A changed file is not: the snapshot
 * that follows says whether it is still different. */
@property (nonatomic, readonly) BOOL alerts;

/*
 * event_with_record: — an event from the helper's record: time, kind,
 * program, detail.
 *
 * Inputs:
 *   record — the record
 *
 * Output: the event, or nil if it is not one.
 */
+ (instancetype)event_with_record:(NSString *)record;
@end

/*
 * audit_plain_text — a record's field as it was before the helper escaped it.
 *
 * Inputs:
 *   field — the field
 *
 * Output: the text.
 */
NSString *audit_plain_text(NSString *field);
