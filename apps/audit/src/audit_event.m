/*
 * audit_event.m — something the helper heard of, in words.
 */
#import "audit_event.h"

#include "watch_events.h"

/*
 * audit_plain_text — see audit_event.h.
 */
NSString *
audit_plain_text(NSString *field)
{
    return field.stringByRemovingPercentEncoding ?: field;
}

@implementation audit_event

/*
 * event_with_record: — see audit_event.h.
 */
+ (instancetype)
event_with_record:(NSString *)record
{
    static NSDictionary<NSString *, NSString *> *titles;
    static NSDateFormatter *format;
    static NSUInteger count;
    NSArray<NSString *> *fields = [record componentsSeparatedByString:@"\t"];
    audit_event *event;

    if (titles == nil) {
        titles = @{
            @EVENT_CHANGE : @"File changed",
            @EVENT_GUARDED : @"Protected file changed",
            @EVENT_INJECT : @"Library injected",
            @EVENT_THREAD : @"Thread injected",
            @EVENT_TRACE : @"Debugger attached",
            @EVENT_LAUNCH_ITEM : @"Startup item added",
            @EVENT_PERMISSION : @"Privacy permission",
            @EVENT_OVERRIDE : @"Gatekeeper overridden",
            @EVENT_PROFILE : @"Profile installed",
            @EVENT_KEXT : @"Kernel extension",
            @EVENT_MALWARE : @"Malware found",
            @EVENT_MISSED : @"Events missed",
        };
        format = [[NSDateFormatter alloc] init];
        format.dateStyle = NSDateFormatterShortStyle;
        format.timeStyle = NSDateFormatterMediumStyle;
    }
    if (fields.count != 4) {
        return nil;
    }
    event = [[audit_event alloc] init];
    event->_row_id = [NSString stringWithFormat:@"%lu", (unsigned long)count++];
    event->_when = [NSDate dateWithTimeIntervalSince1970:fields[0].doubleValue];
    event->_when_text = [format stringFromDate:event->_when];
    event->_kind = fields[1];
    event->_title = titles[fields[1]] ?: fields[1];
    event->_program = audit_plain_text(fields[2]);
    event->_detail = audit_plain_text(fields[3]);
    event->_alerts = ![fields[1] isEqualToString:@EVENT_CHANGE];
    return event;
}

@end
