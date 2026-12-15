#include "scan.h"
#include "apps.h"
#include "util.h"

#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/*
 * Directories scanned at depth 1 for leftover files.  Paths beginning with ~
 * are expanded at runtime.
 */
static const char *SCAN_DIRS[] = {
    "~/Library/Application Support",
    "~/Library/Caches",
    "~/Library/Preferences",
    "~/Library/LaunchAgents",
    "~/Library/Containers",
    "~/Library/Group Containers",
    "~/Library/Logs",
    "~/Library/Saved Application State",
    "~/Library/WebKit",
    "~/Library/HTTPStorages",
    "/Library/Application Support",
    "/Library/Caches",
    "/Library/Preferences",
    "/Library/LaunchAgents",
    "/Library/LaunchDaemons",
    "/Library/PrivilegedHelperTools",
    "/private/var/db/receipts",
    "/usr/local/bin",
    "/usr/local/etc",
    "/usr/local/opt",
    "/usr/local/share",
    NULL
};

/* Extensions stripped from filenames before matching. */
static const char *STRIP_EXTS[] = {
    ".plist", ".bom", ".log", ".savedState", ".state", ".lock",
    ".db", ".sqlite", ".sqlite3", ".cache", ".crash",
    NULL
};

void
scan_fingerprint(const app_info_t *app, app_fingerprint_t *fp, int sensitivity)
{
    memset(fp, 0, sizeof(*fp));

    str_normalize(app->name, fp->normalized_name, sizeof(fp->normalized_name));
    str_letters_only(app->name, fp->letters_only, sizeof(fp->letters_only));
    str_normalize(app->bundle_id, fp->full_bundle, sizeof(fp->full_bundle));

    /* Split bundle ID on dots. */
    char bid[256];
    snprintf(bid, sizeof(bid), "%s", app->bundle_id);
    char *parts[16];
    int n_parts = 0;
    char *tok = strtok(bid, ".");
    while (tok && n_parts < 16) {
        parts[n_parts++] = tok;
        tok = strtok(NULL, ".");
    }

    if (n_parts >= 2) {
        char tmp[256];
        snprintf(tmp, sizeof(tmp), "%s%s", parts[n_parts - 2], parts[n_parts - 1]);
        str_normalize(tmp, fp->bundle_tail, sizeof(fp->bundle_tail));
    } else if (n_parts == 1) {
        str_normalize(parts[0], fp->bundle_tail, sizeof(fp->bundle_tail));
    }

    /* Middle component (company) for 3+-part bundle IDs. */
    if (n_parts >= 3)
        str_normalize(parts[n_parts - 2], fp->company, sizeof(fp->company));

    if (sensitivity == SCAN_SENSITIVITY_DEEP && app->path[0]) {
        app_team_id(app->path, fp->team_id, sizeof(fp->team_id));
        str_lower(fp->team_id);
    }
}

/*
 * strip_extension — remove a trailing well-known extension from name in place.
 */
static void
strip_extension(char *name)
{
    char *dot = strrchr(name, '.');
    if (!dot)
        return;
    for (int i = 0; STRIP_EXTS[i]; i++) {
        if (strcasecmp(dot, STRIP_EXTS[i]) == 0) {
            *dot = '\0';
            return;
        }
    }
}

void
scan_name_base(const char *raw_name, char *out, size_t out_len)
{
    snprintf(out, out_len, "%s", raw_name);
    strip_extension(out);
}

void
scan_name_token(const char *raw_name, char *out, size_t out_len)
{
    char base[SCAN_TOKEN_MAX];

    scan_name_base(raw_name, base, sizeof(base));
    str_normalize(base, out, out_len);
}

int
scan_name_matches(const char *raw_name, const app_fingerprint_t *fp, int sensitivity)
{
    char norm[SCAN_TOKEN_MAX];

    scan_name_token(raw_name, norm, sizeof(norm));

    /*
     * A name with no letters or digits ("_", "-") normalizes to "" and would
     * equal any empty fingerprint field (an app with no bundle ID has empty
     * bundle_tail and full_bundle), so it never matches.
     */
    if (norm[0] == '\0')
        return 0;

    /* Sanity: skip very short tokens to avoid false positives. */
    size_t norm_len = strlen(norm);

    if (sensitivity == SCAN_SENSITIVITY_STRICT) {
        return strcmp(norm, fp->normalized_name) == 0
            || strcmp(norm, fp->bundle_tail) == 0
            || strcmp(norm, fp->full_bundle) == 0;
    }

    if (sensitivity >= SCAN_SENSITIVITY_ENHANCED) {
        if (fp->normalized_name[0] && strlen(fp->normalized_name) >= 3
                && norm_len >= 3
                && strstr(norm, fp->normalized_name))
            return 1;
        if (fp->letters_only[0] && strlen(fp->letters_only) >= 4
                && strstr(norm, fp->letters_only))
            return 1;
        if (fp->bundle_tail[0] && strlen(fp->bundle_tail) >= 4
                && strstr(norm, fp->bundle_tail))
            return 1;
        if (fp->full_bundle[0] && strstr(norm, fp->full_bundle))
            return 1;
    }

    if (sensitivity >= SCAN_SENSITIVITY_DEEP) {
        if (fp->company[0] && strlen(fp->company) >= 4
                && strstr(norm, fp->company))
            return 1;
        if (fp->team_id[0] && strstr(norm, fp->team_id))
            return 1;
    }

    return 0;
}

/*
 * list_add — append a path and its size to the leftover list, growing the
 * backing array as needed.
 */
static void
list_add(leftover_list_t *list, const char *path, int64_t size)
{
    if (list->count >= list->capacity) {
        list->capacity = list->capacity ? list->capacity * 2 : 64;
        list->items = realloc(list->items,
                              (size_t)list->capacity * sizeof(leftover_t));
    }
    snprintf(list->items[list->count].path,
             sizeof(list->items[list->count].path), "%s", path);
    list->items[list->count].size = size;
    list->total_size += size;
    list->count++;
}

/*
 * scan_dir — walk one directory, matching entries against the fingerprint.
 * depth controls how many additional levels to recurse for unmatched dirs.
 */
static void
scan_dir(const char *dir_path, const app_fingerprint_t *fp, int sensitivity,
         int depth, leftover_list_t *list)
{
    if (depth < 0)
        return;

    DIR *d = opendir(dir_path);
    if (!d)
        return;

    struct dirent *ent;
    char child[APP_MAX_PATH];

    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.')
            continue;

        snprintf(child, sizeof(child), "%s/%s", dir_path, ent->d_name);

        if (scan_name_matches(ent->d_name, fp, sensitivity)) {
            struct stat st;
            int64_t size = 0;
            if (stat(child, &st) == 0)
                size = S_ISDIR(st.st_mode) ? dir_size(child) : st.st_size;
            list_add(list, child, size);
        } else if (depth > 0) {
            struct stat st;
            if (stat(child, &st) == 0 && S_ISDIR(st.st_mode))
                scan_dir(child, fp, sensitivity, depth - 1, list);
        }
    }
    closedir(d);
}

leftover_list_t *
scan_leftovers(const app_info_t *app, int sensitivity)
{
    leftover_list_t *list = calloc(1, sizeof(leftover_list_t));
    if (!list)
        return NULL;

    app_fingerprint_t fp;
    scan_fingerprint(app, &fp, sensitivity);

    char expanded[APP_MAX_PATH];
    for (int i = 0; SCAN_DIRS[i]; i++) {
        path_expand(SCAN_DIRS[i], expanded, sizeof(expanded));
        scan_dir(expanded, &fp, sensitivity, 1, list);
    }

    return list;
}

void
scan_free(leftover_list_t *list)
{
    if (!list)
        return;
    free(list->items);
    free(list);
}
