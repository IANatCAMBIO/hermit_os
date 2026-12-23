/*
 * delete_plan.h — what deleting an app, or clearing up after one that is
 * gone, would remove: the review panel shows a plan per app, and what is left
 * ticked goes to the Trash.
 */
#import <Foundation/Foundation.h>

#include "apps.h"
#include "orphan.h"
#include "stub.h"

/* One file or folder. */
@interface plan_entry : NSObject
@property (copy) NSString *path;
@property int64_t size;
@property BOOL selected;  /* ticked in the review panel; only these are deleted */
@end

/* One app's. */
@interface delete_plan : NSObject
@property (copy) NSString *name;
@property (copy) NSString *note;                          /* what Claude made of the group; may be nil */
@property (copy) NSString *detail;                        /* shown beside the heading; may be nil */
@property (strong) NSMutableArray<plan_entry *> *entries; /* bundle first, then auxiliary files */
@property (copy) NSString *bundle_path;                   /* the app deleted; nil for orphan groups */
@property stub_identity_t stub_identity;                  /* a stub's names, read while the app is there */
@end

/*
 * plan_build — everything that deleting one app would remove: the bundle and
 * the files scan_leftovers() matches to it.
 *
 * Inputs:
 *   path        — app bundle path
 *   installed   — the apps on this Mac (app_inventory_read), whose files are
 *                 left out; may be NULL
 *   count       — number of entries in installed
 *   sensitivity — SCAN_SENSITIVITY_*
 * Output:
 *   the plan, the bundle its first entry, all ticked but the files that may
 *   be another app's (leftover_t's sure). Walks the disk: call it off the
 *   main thread.
 */
delete_plan *plan_build(NSString *path, const app_info_t *installed, int count, int sensitivity);

/*
 * plans_from_orphans — an orphan scan's groups as plans, with nothing ticked:
 * the scan guesses, so taking anything is the user's decision.
 *
 * Inputs:
 *   list — a completed scan
 * Output:
 *   one plan per group, largest first; empty if the scan found nothing. Uses
 *   a date formatter: call it on the main thread.
 */
NSArray<delete_plan *> *plans_from_orphans(const orphan_list_t *list);
