#ifndef ORPHAN_H
#define ORPHAN_H

#include "apps.h"
#include "scan.h"

#include <stdint.h>
#include <time.h>

/*
 * How sure the scan is that an item is an uninstalled app's leftover.
 *
 * STRONG — the name is a reverse-DNS bundle identifier, or the item sits in a
 *          directory only applications write to (Containers, Saved
 *          Application State, Preferences, receipts and so on).  Nothing but
 *          an app creates these names, so an unclaimed one is almost
 *          certainly a leftover.
 * WEAK   — a plainly named folder in Application Support, Caches or Logs, or
 *          a dot-entry in the home directory.  These names are also used by
 *          command-line tools, drivers and macOS itself, so an unclaimed one
 *          needs a human to look at it.
 */
#define ORPHAN_CONFIDENCE_WEAK   1
#define ORPHAN_CONFIDENCE_STRONG 2

typedef struct {
    char path[APP_MAX_PATH];
    int64_t size;
    time_t modified;
    int confidence;
} orphan_item_t;

/*
 * orphan_group_t — the items the scan attributes to one absent application.
 */
typedef struct {
    char label[APP_MAX_NAME];   /* the most readable of the group's names, used as its heading */
    char token[SCAN_TOKEN_MAX]; /* the match token the members share */
    int label_rank;             /* how presentable label is; see label_rank() */
    orphan_item_t *items;
    int count;
    int capacity;
    int64_t total_size;
    time_t modified;            /* most recently modified item in the group */
    int confidence;             /* the strongest confidence in the group */
} orphan_group_t;

typedef struct {
    orphan_group_t *groups;
    int count;
    int capacity;
    int item_count;
    int64_t total_size;
    int cancelled;              /* 1 if the progress callback asked to stop */
} orphan_list_t;

/*
 * orphan_progress_fn — called as the scan moves through the disk.
 *
 * Inputs:  where — the directory or item being looked at
 *          ctx   — the caller's context pointer
 * Output:  1 to carry on, 0 to abandon the scan.
 */
typedef int (*orphan_progress_fn)(const char *where, void *ctx);

/*
 * orphan_scan — find support files left behind by applications that are no
 * longer installed, grouped by the app each is attributed to.
 *
 * Every candidate is tested against the supplied app list and against the
 * executables on PATH; what nothing claims is reported.  Sizes are measured
 * only for reported items, so the cost is set by how much is left over rather
 * than by how much is on the disk.
 *
 * Inputs:
 *   apps        — the installed apps, which decide what counts as claimed.
 *                 This must be as complete as possible — an app missing from
 *                 the list has its own files reported as leftovers — so pass
 *                 apps_discover(..., include_apple=1, include_stubs=1,
 *                 APPS_SCOPE_ALL), plus any app found by other means.
 *                 Software with no .app bundle is found by the scan itself:
 *                 the programs on the search path, and everything MacPorts
 *                 and Homebrew report as installed.
 *   app_count   — number of entries in apps
 *   sensitivity — SCAN_SENSITIVITY_*, applied when testing whether an
 *                 installed app claims a file.  A higher level claims more,
 *                 so it reports fewer leftovers and errs towards keeping
 *                 files.  Team IDs are never used here: reading one costs a
 *                 codesign call per app.
 *   progress    — called as the scan proceeds, or NULL
 *   ctx         — passed to progress
 *
 * Output:
 *   heap-allocated orphan_list_t, groups sorted largest first; caller must
 *   call orphan_free().  NULL on allocation failure.  A scan stopped through
 *   the callback returns what it had found with cancelled set to 1.
 */
orphan_list_t *orphan_scan(const app_info_t *apps, int app_count, int sensitivity,
                           orphan_progress_fn progress, void *ctx);

/*
 * orphan_free — release memory from orphan_scan.
 */
void orphan_free(orphan_list_t *list);

#endif /* ORPHAN_H */
