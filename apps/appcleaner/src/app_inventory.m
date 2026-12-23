/*
 * app_inventory.m — the apps on this Mac: the list the window shows, and the
 * wider inventory that decides whether a file still has an owner.
 */
#import "app_inventory.h"

#include "look.h"

@implementation app_item
@end

/*
 * app_is_candidate — decide whether a path may be listed or deleted.
 *
 * Inputs:
 *   path — filesystem path, must not be nil
 * Output:
 *   YES if path is a directory named *.app that is neither one of Apple's
 *   apps nor this program's own bundle, NO otherwise.
 */
BOOL
app_is_candidate(NSString *path)
{
    BOOL is_dir = NO;

    if ([path.pathExtension caseInsensitiveCompare:@"app"] != NSOrderedSame) {
        return NO;
    }
    if ([path isEqualToString:NSBundle.mainBundle.bundlePath]) {
        return NO;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&is_dir] || !is_dir) {
        return NO;
    }
    return ![[NSBundle bundleWithPath:path].bundleIdentifier hasPrefix:@"com.apple."];
}

/*
 * app_display_name — the name Finder shows for an app, without ".app".
 *
 * Inputs:
 *   path — path of an app bundle
 * Output:
 *   display name string.
 */
NSString *
app_display_name(NSString *path)
{
    NSString *name = [[NSFileManager defaultManager] displayNameAtPath:path];

    if ([name.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) {
        name = name.stringByDeletingPathExtension;
    }
    return name;
}

/*
 * app_items_scan — list user-visible apps in ~/Applications and
 * /Applications, descending into subfolders but not into the apps themselves
 * (Apple's com.apple.* apps and this program are left out).  Stubs stay in:
 * their stone-block icon tells them apart, and the list is how one is deleted.
 *
 * Output:
 *   array of app_item sorted by name. Touches the filesystem, so call it
 *   off the main thread.
 */
NSArray<app_item *> *
app_items_scan(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[
        [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"],
        @"/Applications",
    ];
    NSMutableArray<app_item *> *items = [NSMutableArray array];

    for (NSString *dir in dirs) {
        NSDirectoryEnumerator<NSString *> *walk = [fm enumeratorAtPath:dir];

        for (NSString *file in walk) {
            NSString *path = [dir stringByAppendingPathComponent:file];
            app_item *item;

            if ([file.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) {
                [walk skipDescendants];
            }
            if (!app_is_candidate(path)) {
                continue;
            }
            item = [[app_item alloc] init];
            item.path = path;
            item.name = app_display_name(path);
            item.bundle_id = [NSBundle bundleWithPath:path].bundleIdentifier;
            item.icon = [[NSWorkspace sharedWorkspace] iconForFile:path];
            item.icon.size = NSMakeSize(look_icon_side, look_icon_side);
            [items addObject:item];
        }
    }

    [items sortUsingComparator:^NSComparisonResult(app_item *a, app_item *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return items;
}

/*
 * app_inventory_read — the identity of everything installed on this Mac,
 * which is what decides whether a file still has an owner.
 *
 * Spotlight is the quick way to list applications but not a dependable one:
 * indexing can be switched off or incomplete, and an app it misses would have
 * its own files offered for deletion.  So the application folders are walked
 * as well and everything found is added, whether Spotlight knew of it or not;
 * a duplicate costs one extra name comparison per candidate and nothing else.
 * Apple's apps and AppCleaner's own stubs are included, because the question
 * here is who owns a file, not what the user might want to uninstall.
 *
 * Inputs:
 *   count — set to the number of records
 * Output:
 *   malloc'd array of app_info_t, freed by the caller with free(). NULL on
 *   failure, with count set to 0. Touches the filesystem, so call it off the
 *   main thread.
 */
app_info_t *
app_inventory_read(int *count)
{
    int found = 0;
    app_info_t *spotlight = apps_discover(&found, 1, 1, APPS_SCOPE_ALL);
    NSArray<app_item *> *walked = app_items_scan();
    app_info_t *merged = calloc((size_t)found + walked.count + 1, sizeof(app_info_t));
    int n = 0;

    *count = 0;
    if (merged == NULL) {
        apps_free(spotlight);
        return NULL;
    }
    for (int i = 0; i < found; i++) {
        merged[n++] = spotlight[i];
    }
    apps_free(spotlight);

    for (app_item *item in walked) {
        snprintf(merged[n].path, sizeof(merged[n].path), "%s", item.path.fileSystemRepresentation);
        snprintf(merged[n].name, sizeof(merged[n].name), "%s", item.name.UTF8String ?: "");
        snprintf(merged[n].bundle_id, sizeof(merged[n].bundle_id), "%s", item.bundle_id.UTF8String ?: "");
        n++;
    }
    *count = n;
    return merged;
}
