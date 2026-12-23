/*
 * app_inventory.h — the apps on this Mac: the list the window shows, and the
 * wider inventory that decides whether a file still has an owner.
 */
#import <Cocoa/Cocoa.h>

#include "apps.h"

/* An app in the list. */
@interface app_item : NSObject
@property (copy) NSString *path;
@property (copy) NSString *name;
@property (copy) NSString *bundle_id;
@property (strong) NSImage *icon;
@end

/*
 * app_is_candidate — whether a path may be listed or deleted: an app bundle
 * that is neither one of Apple's nor this program's own.
 *
 * Inputs:
 *   path — filesystem path, must not be nil
 * Output:
 *   YES if it may.
 */
BOOL app_is_candidate(NSString *path);

/*
 * app_display_name — the name Finder shows for an app, without ".app".
 *
 * Inputs:
 *   path — path of an app bundle
 * Output:
 *   the name.
 */
NSString *app_display_name(NSString *path);

/*
 * app_items_scan — the apps a user may want to delete, stubs included, from
 * ~/Applications and /Applications and their subfolders.
 *
 * Output:
 *   the apps, sorted by name. Touches the filesystem: call it off the main
 *   thread.
 */
NSArray<app_item *> *app_items_scan(void);

/*
 * app_inventory_read — the identity of everything installed on this Mac,
 * Apple's apps and the stubs included, from Spotlight and from the
 * application folders themselves.
 *
 * Inputs:
 *   count — set to the number of records
 * Output:
 *   the records, freed by the caller with free(); NULL on failure, with count
 *   set to 0. Touches the filesystem: call it off the main thread.
 */
app_info_t *app_inventory_read(int *count);
