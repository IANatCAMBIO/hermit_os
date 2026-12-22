#include "disk.h"
#include "clean.h"
#include "util.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define MAX_ENTRIES 2048

typedef struct {
    char name[512];
    char path[4096];
    int64_t size;
} dir_entry_t;

static int
cmp_size_desc(const void *a, const void *b)
{
    const dir_entry_t *da = (const dir_entry_t *)a;
    const dir_entry_t *db = (const dir_entry_t *)b;
    if (db->size > da->size) return  1;
    if (db->size < da->size) return -1;
    return 0;
}

/*
 * scan_top_level — collect each child of dir_path with its recursive size.
 * Returns a sorted (largest first) heap-allocated array; sets *count_out.
 */
static dir_entry_t *
scan_top_level(const char *dir_path, int *count_out)
{
    DIR *d = opendir(dir_path);
    if (!d) {
        *count_out = 0;
        return NULL;
    }

    dir_entry_t *entries = malloc(MAX_ENTRIES * sizeof(dir_entry_t));
    if (!entries) {
        closedir(d);
        *count_out = 0;
        return NULL;
    }

    int count = 0;
    struct dirent *ent;
    char child[4096];

    while ((ent = readdir(d)) != NULL && count < MAX_ENTRIES) {
        if (ent->d_name[0] == '.')
            continue;
        /* A path cut short would name something else. */
        int len = snprintf(child, sizeof(child), "%s/%s", dir_path, ent->d_name);
        if (len < 0 || (size_t)len >= sizeof(child))
            continue;
        int64_t sz = dir_size(child);
        if (sz <= 0)
            continue;
        snprintf(entries[count].name, sizeof(entries[count].name),
                 "%s", ent->d_name);
        snprintf(entries[count].path, sizeof(entries[count].path),
                 "%s", child);
        entries[count].size = sz;
        count++;
    }
    closedir(d);

    qsort(entries, (size_t)count, sizeof(dir_entry_t), cmp_size_desc);
    *count_out = count;
    return entries;
}

/*
 * print_dir — print sorted size breakdown for a directory, optionally
 * deleting all entries after prompting the user.
 */
static void
print_dir(const char *label, const char *path, int execute)
{
    char expanded[4096];
    path_expand(path, expanded, sizeof(expanded));

    int count;
    dir_entry_t *entries = scan_top_level(expanded, &count);

    printf("\n%s: %s\n", label, expanded);

    if (!entries || count == 0) {
        printf("  (empty or not found)\n");
        free(entries);
        return;
    }

    int64_t total = 0;
    for (int i = 0; i < count; i++) {
        char sz[32];
        format_bytes(entries[i].size, sz, sizeof(sz));
        printf("  %8s  %s\n", sz, entries[i].name);
        total += entries[i].size;
    }
    char total_str[32];
    format_bytes(total, total_str, sizeof(total_str));
    printf("  --------\n");
    printf("  %s total across %d items\n", total_str, count);

    if (execute) {
        char prompt[512];
        snprintf(prompt, sizeof(prompt), "Delete all %d items in %s?",
                 count, expanded);
        if (!confirm(prompt)) {
            free(entries);
            return;
        }
        int64_t freed = 0;
        for (int i = 0; i < count; i++) {
            if (remove_recursive(entries[i].path) == 0) {
                freed += entries[i].size;
                printf("  removed  %s\n", entries[i].name);
            } else {
                fprintf(stderr, "  error    %s\n", entries[i].name);
            }
        }
        char freed_str[32];
        format_bytes(freed, freed_str, sizeof(freed_str));
        printf("  Freed %s.\n", freed_str);
    }

    free(entries);
}

void
disk_usage(const char *path, int top_n)
{
    char expanded[4096];
    path_expand(path, expanded, sizeof(expanded));

    int count;
    dir_entry_t *entries = scan_top_level(expanded, &count);
    if (!entries) {
        fprintf(stderr, "Cannot open: %s\n", expanded);
        return;
    }

    int limit = (top_n > 0 && top_n < count) ? top_n : count;
    int64_t shown = 0;

    printf("Disk usage: %s\n\n", expanded);
    for (int i = 0; i < limit; i++) {
        char sz[32];
        format_bytes(entries[i].size, sz, sizeof(sz));
        printf("  %8s  %s\n", sz, entries[i].name);
        shown += entries[i].size;
    }
    if (limit < count)
        printf("  ... (%d more not shown)\n", count - limit);

    char shown_str[32];
    format_bytes(shown, shown_str, sizeof(shown_str));
    printf("\n  Total: %s across %d item(s)\n", shown_str, limit);

    free(entries);
}

void
disk_caches(int execute)
{
    if (execute)
        printf("Cache cleanup\n");
    else
        printf("Cache analysis  (dry-run — pass --execute to clean)\n");

    print_dir("User caches", "~/Library/Caches", execute);
    print_dir("System caches", "/Library/Caches", execute);
}

void
disk_logs(int execute)
{
    if (execute)
        printf("Log cleanup\n");
    else
        printf("Log analysis  (dry-run — pass --execute to clean)\n");

    print_dir("User logs", "~/Library/Logs", execute);
    print_dir("System logs", "/private/var/log", execute);
}
