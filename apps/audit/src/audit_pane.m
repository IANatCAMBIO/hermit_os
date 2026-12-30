/*
 * audit_pane.m — the list of what a security audit found.
 */
#import "audit_pane.h"

#import "shared_commands.h"

#include "look.h"

static const shared_list_column columns[] = {
    { @"severity", @"Severity", @"rank", 70, NO, NO, NO },
    { @"title", @"Finding", @"title", 260, YES, NO, NO },
    { @"advice", @"Claude’s View", @"advice_level", 260, NO, YES, NO },
    { @"status", @"Status", @"excepted_at", 80, NO, NO, NO },
};

@implementation audit_pane

/*
 * init — the pane, the worst first and exceptions last.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    self = [super init_with_columns:columns count:sizeof(columns) / sizeof(columns[0]) sorted_by:@"severity"
                               menu:@[ @"fix", @"except", shared_command_rule, @"reveal", @"copy-details" ]];
    if (self != nil) {
        [self.table tableColumnWithIdentifier:@"title"].maxWidth = look_issue_title_max_w;
    }
    return self;
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(issue *)entry column:(NSString *)ident
{
    if ([ident isEqualToString:@"severity"]) {
        return issue_severity_text(entry.severity);
    }
    if ([ident isEqualToString:@"title"]) {
        return entry.title;
    }
    if ([ident isEqualToString:@"status"]) {
        return entry.excepted_at != nil ? @"Exception" : @"Open";
    }
    return entry.advice ?: @"";
}

/*
 * colour_for:column: — see shared_list_pane.h.
 */
- (NSColor *)
colour_for:(issue *)entry column:(NSString *)ident
{
    if (entry.excepted_at != nil) {
        return NSColor.secondaryLabelColor;
    }
    if ([ident isEqualToString:@"severity"]) {
        return entry.severity == issue_high ? NSColor.systemRedColor
             : entry.severity == issue_medium ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    }
    return [ident isEqualToString:@"title"] || entry.advice_level == advice_problem ? NSColor.labelColor
                                                                                    : NSColor.secondaryLabelColor;
}

@end
