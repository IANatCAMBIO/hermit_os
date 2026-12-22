#include "clean.h"
#include "util.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * remove_recursive — delete a file or directory tree rooted at path.
 * Returns 0 on success, -1 if any entry could not be removed.
 */
static int
remove_recursive(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0; /* already gone */

    if (!S_ISDIR(st.st_mode))
        return unlink(path) == 0 ? 0 : -1;

    DIR *d = opendir(path);
    if (!d)
        return -1;

    struct dirent *ent;
    char child[APP_MAX_PATH];
    int ret = 0;

    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.' &&
            (ent->d_name[1] == '\0' ||
             (ent->d_name[1] == '.' && ent->d_name[2] == '\0')))
            continue;
        snprintf(child, sizeof(child), "%s/%s", path, ent->d_name);
        if (remove_recursive(child) != 0)
            ret = -1;
    }
    closedir(d);

    if (rmdir(path) != 0)
        ret = -1;
    return ret;
}

int
clean_remove(const app_info_t *app, const leftover_list_t *leftovers,
             int execute)
{
    char bundle_sz[32], left_sz[32], total_sz[32];
    format_bytes(app->bundle_size, bundle_sz, sizeof(bundle_sz));
    format_bytes(leftovers->total_size, left_sz, sizeof(left_sz));
    format_bytes(app->bundle_size + leftovers->total_size, total_sz,
                 sizeof(total_sz));

    printf("\nApp:       %s  (%s)\n", app->name, bundle_sz);
    printf("Bundle:    %s\n", app->path);
    printf("Auxiliary: %d item(s), %s\n", leftovers->count, left_sz);
    printf("Total:     %s\n", total_sz);

    if (leftovers->count > 0) {
        printf("\nAuxiliary files:\n");
        for (int i = 0; i < leftovers->count; i++) {
            char sz[32];
            format_bytes(leftovers->items[i].size, sz, sizeof(sz));
            printf("  %8s  %s%s\n", sz, leftovers->items[i].path,
                   leftovers->items[i].sure ? "" : "  (partial match)");
        }
    }

    if (!execute) {
        printf("\nThis was only a dry run. Nothing has been deleted."
               " To delete, run again with --execute\n");
        return 0;
    }

    printf("\n");
    if (!confirm("Delete app bundle and all auxiliary files?"))
        return 0;

    int ret = 0;
    printf("\nRemoving %s ...\n", app->path);
    if (remove_recursive(app->path) != 0) {
        fprintf(stderr, "  error: could not fully remove %s\n", app->path);
        ret = -1;
    } else {
        printf("  ok\n");
    }

    for (int i = 0; i < leftovers->count; i++) {
        char sz[32];
        format_bytes(leftovers->items[i].size, sz, sizeof(sz));
        if (remove_recursive(leftovers->items[i].path) == 0) {
            printf("  removed  %s (%s)\n", leftovers->items[i].path, sz);
        } else {
            fprintf(stderr, "  error    %s\n", leftovers->items[i].path);
            ret = -1;
        }
    }

    if (ret == 0) {
        char freed[32];
        format_bytes(app->bundle_size + leftovers->total_size, freed,
                     sizeof(freed));
        printf("\nFreed %s.\n", freed);
    } else {
        fprintf(stderr,
                "\nSome items could not be removed (may need sudo).\n");
    }

    return ret;
}
