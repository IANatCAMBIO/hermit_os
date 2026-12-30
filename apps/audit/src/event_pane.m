/*
 * event_pane.m — the list of what has happened.
 */
#import "event_pane.h"

static const shared_list_column columns[] = {
    { @"when", @"Time", @"when", 130, NO, NO, NO },
    { @"title", @"Event", @"title", 120, YES, NO, NO },
    { @"program", @"Program", @"program", 160, YES, NO, NO },
    { @"detail", @"What It Did", @"detail", 200, YES, YES, NO },
};

@implementation event_pane

/*
 * init — the pane, the latest first.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    return [super init_with_columns:columns count:sizeof(columns) / sizeof(columns[0]) sorted_by:@"when"
                               menu:@[ @"copy-details" ]];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(audit_event *)event column:(NSString *)ident
{
    if ([ident isEqualToString:@"when"]) {
        return event.when_text;
    }
    if ([ident isEqualToString:@"title"]) {
        return event.title;
    }
    return [ident isEqualToString:@"program"] ? event.program : event.detail;
}

/*
 * colour_for:column: — see shared_list_pane.h.
 */
- (NSColor *)
colour_for:(audit_event *)event column:(NSString *)ident
{
    if ([ident isEqualToString:@"title"]) {
        return event.alerts ? NSColor.systemOrangeColor : NSColor.labelColor;
    }
    return [ident isEqualToString:@"detail"] ? NSColor.labelColor : NSColor.secondaryLabelColor;
}

@end
