#ifndef APPS_H
#define APPS_H

#include <stddef.h>
#include <stdint.h>

#define APP_MAX_NAME    256
#define APP_MAX_PATH    4096
#define APP_MAX_BUNDLE  256
#define APP_MAX_VERSION 64
#define APP_MAX_TEAM    64

/* apps_discover scopes. */
#define APPS_SCOPE_STANDARD 0 /* /Applications and ~/Applications, the folders a user installs into */
#define APPS_SCOPE_ALL      1 /* every application bundle Spotlight knows about, system ones included */

typedef struct {
    char path[APP_MAX_PATH];
    char name[APP_MAX_NAME];
    char bundle_id[APP_MAX_BUNDLE];
    char version[APP_MAX_VERSION];
    char team_id[APP_MAX_TEAM];
    int64_t bundle_size;
} app_info_t;

/* The file inside a bundle that marks it as one of AppCleaner's stubs (stub.h). */
#define APP_STUB_MARKER "Contents/.appcleaner_stub"

/*
 * app_is_stub — whether the bundle at app_path is a stub AppCleaner left in
 * place of a deleted app, rather than an app.
 *
 * Inputs:  app_path — the .app path
 * Output:  1 if it carries APP_STUB_MARKER, 0 otherwise.
 */
int app_is_stub(const char *app_path);

/*
 * apps_discover — find installed .app bundles via Spotlight.
 *
 * Inputs:  count         — set to the number of apps found
 *          include_apple — 1 to include com.apple.* apps, 0 to exclude them
 *          include_stubs — 1 to include appcleaner stub placeholders, 0 to hide them
 *          scope         — APPS_SCOPE_STANDARD for the user-facing application
 *                          folders, APPS_SCOPE_ALL for every bundle on every
 *                          mounted volume.  APPS_SCOPE_ALL also keeps bundles
 *                          with no bundle identifier (helper and wrapper
 *                          bundles), since for identifying who owns a file a
 *                          name alone is still worth having; STANDARD drops
 *                          them, as a listing of installed apps should.
 * Output:  heap-allocated array of app_info_t; caller must call apps_free().
 *          Returns NULL on failure.
 */
app_info_t *apps_discover(int *count, int include_apple, int include_stubs, int scope);

/*
 * apps_free — release memory from apps_discover.
 */
void apps_free(app_info_t *apps);

/*
 * app_find — locate an app by name substring or exact bundle ID.
 *
 * Output: pointer into apps array (not a copy), or NULL if not found.
 *         Prefers exact matches over partial ones.
 */
app_info_t *app_find(app_info_t *apps, int count, const char *query);

/*
 * app_find_direct — locate a single app via targeted Spotlight queries
 * without scanning the full app list.  Tries exact bundle ID, then exact
 * display name, then substring display name.
 *
 * Inputs:  query         — bundle ID or app name (may be partial)
 *          include_apple — 1 to allow com.apple.* results, 0 to skip them
 * Output:  heap-allocated app_info_t on success; caller must free().
 *          Returns NULL if not found.
 */
app_info_t *app_find_direct(const char *query, int include_apple);

/*
 * app_team_id — fetch code-signing team identifier for an app bundle.
 *
 * Inputs:  path — .app bundle path, out/out_len — output buffer
 * Output:  1 on success, 0 if not found or unsigned.
 */
int app_team_id(const char *path, char *out, size_t out_len);

#endif /* APPS_H */
