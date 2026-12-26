/*
 * drive_pane.m — the window's list.
 */
#import "drive_pane.h"

#import "shared_commands.h"

static const shared_list_column columns[] = {
    { @"state", @"Status", @"state_order", 100, YES, NO, NO },
    { @"name", @"Drive", @"name", 140, YES, NO, NO },
    { @"access", @"Access", @"access_text", 80, YES, NO, NO },
    { @"folder", @"Folder", @"mount.folder", 140, YES, YES, NO },
    { @"link", @"Link", @"link", 80, YES, NO, NO },
};

@implementation drive_pane

/*
 * init — the pane; what needs the user comes first, then what is mounted.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    return [super init_with_columns:columns count:sizeof(columns) / sizeof(columns[0]) sorted_by:@"state"
                               menu:@[ @"mount", @"mount-read-only", shared_command_rule, @"reveal", @"link",
                                       @"remove-link", shared_command_rule, @"remount", @"unmount" ]];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(drive_record *)drive column:(NSString *)ident
{
    if ([ident isEqualToString:@"state"]) {
        return drive.state_text;
    }
    if ([ident isEqualToString:@"name"]) {
        return drive.name;
    }
    if ([ident isEqualToString:@"access"]) {
        return drive.access_text;
    }
    return [([ident isEqualToString:@"folder"] ? drive.mount.folder : drive.link) ?: @""
        stringByAbbreviatingWithTildeInPath];
}

/*
 * tip_for:column: — see shared_list_pane.h.  The status says more.
 */
- (NSString *)
tip_for:(drive_record *)drive column:(NSString *)ident
{
    if (![ident isEqualToString:@"state"] || drive.mount == nil) {
        return [self text_for:drive column:ident];
    }
    switch (drive.state) {
    case mount_state_not_allowed:
        return @"macOS keeps this mount off until you allow it in System Settings. Double-click to do so.";
    case mount_state_stuck:
        return @"This mount has stopped answering. Remount it.";
    case mount_state_errors:
        return @"macOS has logged errors for this mount. Window ▸ Activity shows them.";
    case mount_state_checking:
        return @"Not checked yet: a new mount can take a minute to answer.";
    case mount_state_ok:
        return @"Mounted, and answering.";
    }
}

/*
 * colour_for:column: — see shared_list_pane.h.
 */
- (NSColor *)
colour_for:(drive_record *)drive column:(NSString *)ident
{
    if (drive.mount == nil) {
        return [ident isEqualToString:@"name"] ? NSColor.labelColor : NSColor.secondaryLabelColor;
    }
    if (![ident isEqualToString:@"state"]) {
        return NSColor.labelColor;
    }
    switch (drive.state) {
    case mount_state_not_allowed:
    case mount_state_stuck:
        return NSColor.systemRedColor;
    case mount_state_errors:
        return NSColor.systemOrangeColor;
    case mount_state_checking:
        return NSColor.secondaryLabelColor;
    case mount_state_ok:
        return NSColor.systemGreenColor;
    }
}

/*
 * summary — see drive_pane.h.
 */
- (NSString *)
summary
{
    NSUInteger mounted = 0;

    for (drive_record *drive in self.all_rows) {
        mounted += drive.mount != nil;
    }
    return [NSString stringWithFormat:@"%@, %lu mounted", shared_list_count_text(self.all_rows.count, @"drive"),
                                      (unsigned long)mounted];
}

@end
