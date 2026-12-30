/*
 * watch_list.h — what Audit looks after: the files and folders whose every
 * change is reported, and the places System Integrity Protection would keep
 * for macOS, where a change is reported unless macOS made it.
 */
#ifndef AUDIT_WATCH_LIST_H
#define AUDIT_WATCH_LIST_H

#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

typedef enum {
    watch_none,
    watch_file,             /* one file: hashed, and every change reported      */
    watch_tree,             /* a folder and all in it: the same                 */
    watch_guarded,          /* a folder: not hashed; changes macOS did not make */
} watch_kind;

/* The owner of what belongs to no user's home folder. */
#define WATCH_SYSTEM ((uid_t)-1)

typedef struct {
    char *path;             /* as the kernel names it: /private/etc, not /etc   */
    watch_kind kind;
    uid_t owner;            /* the home folder's, or WATCH_SYSTEM               */
} watch_t;

/*
 * watch_list — the list, with the home folders there were at the first call.
 *
 * Inputs:
 *   count — receives how many
 *
 * Output: the list, for as long as the program runs.
 */
const watch_t *watch_list(size_t *count);

/*
 * watch_home_folders — call a block for each user's home folder.
 *
 * Inputs:
 *   each — given the folder and its owner
 */
void watch_home_folders(void (^each)(const char *folder, uid_t owner));

/*
 * watch_kind_of — how a path is watched.
 *
 * Inputs:
 *   path — the path
 *
 * Output: watch_none for one that is not, or that changes all the time and
 *         means nothing.
 */
watch_kind watch_kind_of(const char *path);

/*
 * watch_is_loader — whether a value of DYLD_INSERT_LIBRARIES names nothing
 * but Ammonia's own libraries, in a folder only root can write.
 *
 * Inputs:
 *   value  — the value: paths with a colon between them
 *   length — its length
 *
 * Output: true if so; true too for an empty value.
 */
bool watch_is_loader(const char *value, size_t length);

#endif /* AUDIT_WATCH_LIST_H */
