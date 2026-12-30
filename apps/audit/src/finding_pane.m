/*
 * finding_pane.m — the System Baseline, or what has changed since, as a list.
 */
#import "finding_pane.h"

#import "audit_event.h"
#import "advisor.h"
#import "shared_commands.h"

#include "look.h"

static const shared_list_column columns[] = {
    { @"change", @"Change", @"change", 70, NO, NO, NO },
    { @"kind", @"Kind", @"kind", 60, YES, NO, NO },
    { @"name", @"Item", @"name", 220, YES, NO, NO },
    { @"advice", @"Advice", @"advice_level", 200, NO, YES, NO },
    { @"approved", @"Baseline", @"approved", 120, YES, NO, NO },
    { @"current", @"Now", @"current", 120, YES, NO, NO },
};

@implementation finding_pane {
    BOOL _changes;
}

/*
 * init_for_changes: — see finding_pane.h.
 */
- (instancetype)
init_for_changes:(BOOL)changes
{
    self = [super init_with_columns:columns count:sizeof(columns) / sizeof(columns[0])
                          sorted_by:changes ? @"change" : @"kind" menu:@[ @"reveal", @"copy-details" ]];
    if (self != nil) {
        _changes = changes;
        [self.table tableColumnWithIdentifier:@"change"].hidden = !changes;
        self.established = NO;
        [self.table tableColumnWithIdentifier:@"name"].maxWidth = look_item_max_w;
        [self.table tableColumnWithIdentifier:@"approved"].maxWidth = look_value_max_w;
        [self.table tableColumnWithIdentifier:@"current"].maxWidth = look_value_max_w;
    }
    return self;
}

/*
 * setEstablished: — show the baseline, or what it would be.
 *
 * Inputs:
 *   established — which
 */
- (void)
setEstablished:(BOOL)established
{
    _established = established;
    [self.table tableColumnWithIdentifier:@"approved"].hidden = !_changes && !established;
    [self.table tableColumnWithIdentifier:@"current"].hidden = !_changes && established;
}

/*
 * sort_by_advice — see finding_pane.h.
 */
- (void)
sort_by_advice
{
    self.table.sortDescriptors = @[ [self.table tableColumnWithIdentifier:@"advice"].sortDescriptorPrototype ];
}

/*
 * wants: — see shared_list_pane.h.
 */
- (BOOL)
wants:(finding *)entry
{
    return _changes ? entry.changed : !_established || entry.approved != nil;
}

/*
 * value_text — a value short enough for a column: a hash's first digits.
 *
 * Inputs:
 *   value — the value; nil for none
 *
 * Output: the text.
 */
static NSString *
value_text(NSString *value)
{
    static NSRegularExpression *hash;
    NSString *plain = audit_plain_text(value ?: @"—");

    if (hash == nil) {
        hash = [NSRegularExpression regularExpressionWithPattern:@"\\b([0-9a-f]{8})[0-9a-f]{32,}" options:0 error:nil];
    }
    return [hash stringByReplacingMatchesInString:plain options:0 range:NSMakeRange(0, plain.length)
                                     withTemplate:@"$1…"];
}

/*
 * item_text — a finding's name with a path's last part first, which is what
 * tells it from the next and what a narrow column has to show.
 *
 * Inputs:
 *   name — the name
 *
 * Output: the text.
 */
static NSString *
item_text(NSString *name)
{
    return !name.isAbsolutePath ? name
        : [NSString stringWithFormat:@"%@ — %@", name.lastPathComponent,
                                     name.stringByDeletingLastPathComponent.stringByAbbreviatingWithTildeInPath];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(finding *)entry column:(NSString *)ident
{
    if ([ident isEqualToString:@"change"]) {
        return entry.change;
    }
    if ([ident isEqualToString:@"advice"]) {
        return entry.advice ?: @"";
    }
    if ([ident isEqualToString:@"kind"]) {
        return entry.kind.localizedCapitalizedString;
    }
    if ([ident isEqualToString:@"name"]) {
        return item_text(audit_plain_text(entry.name));
    }
    return value_text([ident isEqualToString:@"approved"] ? entry.approved : entry.current);
}

/*
 * tip_for:column: — see shared_list_pane.h.  Values in full.
 */
- (NSString *)
tip_for:(finding *)entry column:(NSString *)ident
{
    if ([ident isEqualToString:@"approved"] || [ident isEqualToString:@"current"]) {
        return audit_plain_text(([ident isEqualToString:@"approved"] ? entry.approved : entry.current) ?: @"");
    }
    return [ident isEqualToString:@"name"] ? audit_plain_text(entry.name) : [self text_for:entry column:ident];
}

/*
 * colour_for:column: — see shared_list_pane.h.
 */
- (NSColor *)
colour_for:(finding *)entry column:(NSString *)ident
{
    if ([ident isEqualToString:@"change"]) {
        return NSColor.systemRedColor;
    }
    if ([ident isEqualToString:@"advice"]) {
        return entry.advice_level == advice_problem ? NSColor.systemRedColor
             : entry.advice_level == advice_check ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    }
    return [ident isEqualToString:@"name"] || (entry.changed && [ident isEqualToString:@"current"])
        ? NSColor.labelColor : NSColor.secondaryLabelColor;
}

@end
