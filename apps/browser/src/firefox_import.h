/*
 * firefox_import — bring bookmarks and history over from Firefox.  Plain
 * C.  Firefox keeps both in places.sqlite inside a profile folder
 * (~/Library/Application Support/Firefox/Profiles/<id>.<name>), and
 * profiles.ini beside the Profiles folder names the profiles and which is
 * the default.
 *
 * Firefox holds places.sqlite open with an exclusive lock while it runs,
 * so the importer copies the file (and its write-ahead log) to a
 * temporary folder and reads the copy; Firefox need not be quit.
 *
 * Every function returning int returns 0 on success and -1 on failure;
 * `err` receives a malloc'd message on failure.
 */

#ifndef BROWSER_FIREFOX_IMPORT_H
#define BROWSER_FIREFOX_IMPORT_H

#include "store.h"

#include <stddef.h>

/* One Firefox profile with a places.sqlite.                                 */
typedef struct {
    char *name;         /* profiles.ini Name                                  */
    char *path;         /* the profile folder, absolute                       */
    int   is_default;   /* the profile Firefox opens by default               */
} firefox_profile;

/*
 * firefox_profiles — the profiles that have a places.sqlite, the default
 * first (then in profiles.ini order).  A profile is the default when an
 * [Install…] section's Default names it, or failing that when its own
 * section says Default=1.
 *
 * Inputs:
 *   firefox_dir — the folder holding profiles.ini, or NULL for Firefox's
 *                 own (~/Library/Application Support/Firefox)
 *   out         — out: malloc'd array; free with firefox_profiles_free
 *   count       — out: how many
 *   err         — optional error out-param
 *
 * Output:
 *   0 (with count 0 when Firefox has no profiles), -1 when the folder
 *   cannot be read.
 */
int firefox_profiles(const char *firefox_dir, firefox_profile **out, size_t *count, char **err);

/*
 * firefox_profiles_free — free what firefox_profiles returned.
 *
 * Inputs:
 *   profiles — the array, or NULL
 *   count    — its length
 */
void firefox_profiles_free(firefox_profile *profiles, size_t count);

/* What an import did.                                                       */
typedef struct {
    size_t bookmarks_added;     /* new bookmarks                              */
    size_t bookmarks_skipped;   /* already bookmarked here, or unusable URLs  */
    size_t history_pages;       /* pages merged into the history              */
    size_t history_visits;      /* their visits                               */
} firefox_import_result;

/*
 * firefox_import — import a profile's bookmarks and/or history into the
 * store, in one transaction (nothing is written when it fails).
 *
 * Bookmarks keep their folder: the folder titles below Firefox's roots
 * (Bookmarks Menu, Bookmarks Toolbar, Other Bookmarks, Mobile Bookmarks)
 * joined with " / ", so a bookmark straight under a root goes to the top
 * level.  Tags, separators, smart folders (place: URLs) and other
 * non-page URLs are left out, as is any page already bookmarked here.
 * History merges every visited page with its visit count and first and
 * last visit (browser_store_history_import).
 *
 * Inputs:
 *   s         — the store
 *   profile   — the profile folder (firefox_profile.path)
 *   bookmarks — 1 to import bookmarks
 *   history   — 1 to import history
 *   out       — out: the counts; always initialised
 *   err       — optional error out-param
 */
int firefox_import(browser_store *s, const char *profile, int bookmarks, int history,
                   firefox_import_result *out, char **err);

/* One cookie from a profile's cookies.sqlite.  Strings are malloc'd.       */
typedef struct {
    char   *name;
    char   *value;
    char   *host;          /* ".example.com" for a domain cookie, "example.com" for a host one */
    char   *path;
    int64_t expiry;        /* unix seconds                                     */
    int     secure;
    int     http_only;
    int     same_site;     /* 0 none, 1 lax, 2 strict                          */
} firefox_cookie;

/*
 * firefox_cookies — the cookies of a profile that are still valid and
 * belong to no container or partition (Firefox keeps a tab's partitioned
 * copies of third-party cookies beside the real ones; those stay).  Read
 * from a copy of cookies.sqlite, as the import reads places.sqlite.
 *
 * Inputs:
 *   profile — the profile folder
 *   out     — out: malloc'd array; free with firefox_cookies_free
 *   count   — out: how many
 *   err     — optional error out-param
 *
 * Output:
 *   0, or -1 (no cookies.sqlite counts as 0 cookies, not an error).
 */
int firefox_cookies(const char *profile, firefox_cookie **out, size_t *count, char **err);

/*
 * firefox_cookies_free — free what firefox_cookies returned.
 *
 * Inputs:
 *   cookies — the array, or NULL
 *   count   — its length
 */
void firefox_cookies_free(firefox_cookie *cookies, size_t count);

#endif /* BROWSER_FIREFOX_IMPORT_H */
