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
 * Locations scanned for leftover files, and the folders directly in them.
 * Paths beginning with ~ are expanded at runtime.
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

int
scan_name_protected(const char *name)
{
    return strcasestr(name, "com.apple.") != NULL || strcasecmp(name, "Hermit OS") == 0;
}

/* The shortest whole bundle ID looked for inside a longer name. */
#define SCAN_BUNDLE_MIN 8

/* Everything one leftover scan carries down through the folders. */
typedef struct {
    app_fingerprint_t fp;      /* the app being deleted */
    app_fingerprint_t *others; /* every other installed app */
    int other_count;
    int sensitivity;
    leftover_list_t *list;
} scan_state_t;

/*
 * carries_bundle — whether an entry's name holds an app's whole bundle ID.
 *
 * Inputs:
 *   token — the entry's match token (scan_name_token)
 *   fp    — the app's fingerprint
 *
 * Output:
 *   1 if it does, 0 if not or the bundle ID is too short to mean anything.
 */
static int
carries_bundle(const char *token, const app_fingerprint_t *fp)
{
    return strlen(fp->full_bundle) >= SCAN_BUNDLE_MIN && strstr(token, fp->full_bundle) != NULL;
}

/*
 * judge — decide whether one entry belongs to the app being deleted.
 *
 * Inputs:
 *   name  — the entry's name
 *   state — the scan
 *   depth — 0 for an entry directly in a scanned location, 1 for one a
 *           folder down
 *   sure  — set to leftover_t's sure when the entry matches
 *
 * Output:
 *   1 to offer the entry, 0 to leave it out.
 */
static int
judge(const char *name, const scan_state_t *state, int depth, int *sure)
{
    char token[SCAN_TOKEN_MAX];
    int own;

    scan_name_token(name, token, sizeof(token));
    own = carries_bundle(token, &state->fp);
    if (!own && (depth > 0 || !scan_name_matches(name, &state->fp, state->sensitivity)))
        return 0;
    /* "Bartender" is the folder of "Bartender 6" as much as "Bartender 6" is. */
    *sure = own || scan_name_matches(name, &state->fp, SCAN_SENSITIVITY_STRICT) ||
            strcmp(token, state->fp.letters_only) == 0;

    for (int i = 0; i < state->other_count; i++) {
        const app_fingerprint_t *other = &state->others[i];

        /* The longer of two bundle IDs in one name is the owner's: com.foo.app
         * is also inside com.foo.app.beta.plist. */
        if (carries_bundle(token, other) &&
            (!own || strlen(other->full_bundle) > strlen(state->fp.full_bundle)))
            return 0;
        if (!own && scan_name_matches(name, other, SCAN_SENSITIVITY_STRICT))
            *sure = 0;
    }
    return 1;
}

/*
 * list_add — append a leftover to the list, growing the backing array as
 * needed.
 *
 * Inputs:
 *   list — the list
 *   path — the entry's path
 *   size — its size in bytes
 *   sure — see leftover_t
 *
 * Output:
 *   none; an entry there is no memory for is left out, which only keeps a
 *   file.
 */
static void
list_add(leftover_list_t *list, const char *path, int64_t size, int sure)
{
    if (list->count >= list->capacity) {
        int capacity = list->capacity ? list->capacity * 2 : 64;
        leftover_t *items = realloc(list->items, (size_t)capacity * sizeof(leftover_t));

        if (items == NULL)
            return;
        list->items = items;
        list->capacity = capacity;
    }
    snprintf(list->items[list->count].path,
             sizeof(list->items[list->count].path), "%s", path);
    list->items[list->count].size = size;
    list->items[list->count].sure = sure;
    list->total_size += size;
    list->count++;
}

/*
 * scan_dir — walk one directory, matching entries against the app, and one
 * level of the folders in it that do not match.
 *
 * Inputs:
 *   dir_path — the directory
 *   state    — the scan; matches are added to its list
 *   depth    — 0 for a scanned location, 1 for a folder in one
 *
 * Output:
 *   none; a directory that cannot be read adds nothing.
 */
static void
scan_dir(const char *dir_path, scan_state_t *state, int depth)
{
    DIR *d = opendir(dir_path);
    if (!d)
        return;

    struct dirent *ent;
    char child[APP_MAX_PATH];

    while ((ent = readdir(d)) != NULL) {
        struct stat st;
        int sure = 0;

        if (ent->d_name[0] == '.' || scan_name_protected(ent->d_name))
            continue;

        snprintf(child, sizeof(child), "%s/%s", dir_path, ent->d_name);
        /* lstat: a link is an entry of its own, and what it points at may be
         * the user's documents. */
        if (lstat(child, &st) != 0)
            continue;
        if (judge(ent->d_name, state, depth, &sure))
            list_add(state->list, child, S_ISDIR(st.st_mode) ? dir_size(child) : st.st_size, sure);
        else if (depth == 0 && S_ISDIR(st.st_mode))
            scan_dir(child, state, depth + 1);
    }
    closedir(d);
}

/*
 * is_same_app — whether an installed app is the one being deleted: the same
 * bundle, another copy of it, or a helper inside it.
 *
 * Inputs:
 *   app   — the app being deleted
 *   other — an installed app
 *
 * Output:
 *   1 if it is, 0 if it is an app of its own.
 */
static int
is_same_app(const app_info_t *app, const app_info_t *other)
{
    size_t len = strlen(app->path);

    if (app->bundle_id[0] != '\0' && strcasecmp(app->bundle_id, other->bundle_id) == 0)
        return 1;
    return len > 0 && strncmp(other->path, app->path, len) == 0 &&
           (other->path[len] == '\0' || other->path[len] == '/');
}

leftover_list_t *
scan_leftovers(const app_info_t *app, const app_info_t *installed, int count, int sensitivity)
{
    leftover_list_t *list = calloc(1, sizeof(leftover_list_t));
    app_fingerprint_t *others = calloc((size_t)count + 1, sizeof(*others));
    scan_state_t state;

    if (list == NULL || others == NULL) {
        free(list);
        free(others);
        return NULL;
    }

    memset(&state, 0, sizeof(state));
    scan_fingerprint(app, &state.fp, sensitivity);
    state.others = others;
    state.sensitivity = sensitivity;
    state.list = list;
    for (int i = 0; i < count; i++) {
        /* ENHANCED: every token but the team ID, which costs a codesign call. */
        if (!is_same_app(app, &installed[i]))
            scan_fingerprint(&installed[i], &others[state.other_count++], SCAN_SENSITIVITY_ENHANCED);
    }

    for (int i = 0; SCAN_DIRS[i]; i++) {
        char expanded[APP_MAX_PATH];

        path_expand(SCAN_DIRS[i], expanded, sizeof(expanded));
        scan_dir(expanded, &state, 0);
    }

    free(others);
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
