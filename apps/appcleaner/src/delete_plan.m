/*
 * delete_plan.m — what deleting an app, or clearing up after one that is
 * gone, would remove.
 */
#import "delete_plan.h"

#import "app_inventory.h"
#import "shared_ui.h"

#include "util.h"

@implementation plan_entry
@end

@implementation delete_plan
@end

/*
 * plan_build — work out everything that deleting one app would remove:
 * the bundle plus the auxiliary files scan_leftovers() matches to it.
 *
 * Inputs:
 *   path        — app bundle path
 *   installed   — the apps on this Mac (app_inventory_read), whose files
 *                 are left out; may be NULL
 *   count       — number of entries in installed
 *   sensitivity — SCAN_SENSITIVITY_{STRICT,ENHANCED,DEEP}
 * Output:
 *   plan with the bundle as entry 0, sizes filled in, ticked but for the
 *   files that may be another app's (leftover_t's sure). Walks the disk, so
 *   call it off the main thread.
 */
delete_plan *
plan_build(NSString *path, const app_info_t *installed, int count, int sensitivity)
{
    delete_plan *plan = [[delete_plan alloc] init];
    plan_entry *bundle = [[plan_entry alloc] init];
    app_info_t info;
    leftover_list_t *left;

    memset(&info, 0, sizeof(info));
    snprintf(info.path, sizeof(info.path), "%s", path.fileSystemRepresentation);
    snprintf(info.name, sizeof(info.name), "%s", app_display_name(path).UTF8String);
    snprintf(info.bundle_id, sizeof(info.bundle_id), "%s",
             [NSBundle bundleWithPath:path].bundleIdentifier.UTF8String ?: "");
    info.bundle_size = dir_size(info.path);

    stub_identity_t identity;

    stub_identity_read(info.path, &identity);
    plan.stub_identity = identity;
    plan.bundle_path = path;
    plan.name = path.lastPathComponent;
    plan.entries = [NSMutableArray array];
    bundle.path = path;
    bundle.size = info.bundle_size;
    bundle.selected = YES;
    [plan.entries addObject:bundle];

    left = scan_leftovers(&info, installed, count, sensitivity);
    for (int i = 0; left != NULL && i < left->count; i++) {
        plan_entry *entry = [[plan_entry alloc] init];

        entry.path = [NSString stringWithUTF8String:left->items[i].path];
        entry.size = left->items[i].size;
        entry.selected = left->items[i].sure != 0;
        [plan.entries addObject:entry];
    }
    scan_free(left);
    return plan;
}

/*
 * relative_age — how long ago something was last changed, as
 * "3 years ago".
 *
 * Inputs:
 *   when — a modification time, or 0 if unknown
 * Output:
 *   the phrase, or "" when the time is unknown. Uses a date formatter, so
 *   call it on the main thread.
 */
static NSString *
relative_age(time_t when)
{
    static NSRelativeDateTimeFormatter *formatter;

    if (when <= 0) {
        return @"";
    }
    if (formatter == nil) {
        formatter = [[NSRelativeDateTimeFormatter alloc] init];
        formatter.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
    }
    return [formatter localizedStringForDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)when]
                             relativeToDate:[NSDate date]];
}

/*
 * plans_from_orphans — turn an orphan scan's groups into review-panel plans.
 *
 * Nothing is ticked.  When an app is uninstalled the user has said what to
 * remove, so everything the scan found for it starts ticked; here the program
 * is guessing which absent app each file came from, and a wrong guess ticked
 * by default is exactly how a tool like this destroys someone's data.  The
 * heading checkbox is what makes taking a whole app one click instead.
 *
 * Inputs:
 *   list — a completed scan
 * Output:
 *   one plan per group, largest first; empty if the scan found nothing. Uses
 *   a date formatter, so call it on the main thread.
 */
NSArray<delete_plan *> *
plans_from_orphans(const orphan_list_t *list)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<delete_plan *> *plans = [NSMutableArray array];

    for (int i = 0; i < list->count; i++) {
        const orphan_group_t *group = &list->groups[i];
        delete_plan *plan = [[delete_plan alloc] init];
        NSString *age = relative_age(group->modified);

        plan.name = [fm stringWithFileSystemRepresentation:group->label length:strlen(group->label)] ?: @"Unnamed";
        plan.detail = [NSString stringWithFormat:@"%@%@%@ \u00b7 %@", shared_ui_format_bytes(group->total_size),
                                                 age.length > 0 ? @" \u00b7 last changed " : @"", age,
                                                 group->confidence == ORPHAN_CONFIDENCE_STRONG
                                                     ? @"likely orphan" : @"possible orphan"];
        plan.entries = [NSMutableArray array];
        for (int j = 0; j < group->count; j++) {
            plan_entry *entry = [[plan_entry alloc] init];

            entry.path = [fm stringWithFileSystemRepresentation:group->items[j].path
                                                         length:strlen(group->items[j].path)];
            if (entry.path == nil) {
                continue;
            }
            entry.size = group->items[j].size;
            entry.selected = NO;
            [plan.entries addObject:entry];
        }
        if (plan.entries.count > 0) {
            [plans addObject:plan];
        }
    }
    return plans;
}
