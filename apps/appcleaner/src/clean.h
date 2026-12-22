#ifndef CLEAN_H
#define CLEAN_H

#include "apps.h"
#include "scan.h"

/*
 * clean_remove — delete an app bundle and its leftover files.
 *
 * Inputs:
 *   app       — the app to remove
 *   leftovers — leftover files from scan_leftovers
 *   execute   — 0 = dry-run (print only), 1 = actually delete
 * Output:
 *   0 on success (or dry-run), -1 on partial failure.
 */
int clean_remove(const app_info_t *app, const leftover_list_t *leftovers,
                 int execute);

/*
 * remove_recursive — delete a file, or a folder with everything in it.
 * Symbolic links are removed, never followed.
 *
 * Inputs:
 *   path — what to delete
 *
 * Output:
 *   0 when it is gone (or was not there), -1 if anything could not be removed.
 */
int remove_recursive(const char *path);

#endif /* CLEAN_H */
