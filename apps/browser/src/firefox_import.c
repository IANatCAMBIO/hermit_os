/*
 * firefox_import — see firefox_import.h.
 */

#include "firefox_import.h"

#include "browser_paths.h"
#include "shared_db.h"

#include <copyfile.h>
#include <errno.h>
#include <sqlite3.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* Where Firefox keeps its profiles, under the home folder.                  */
#define FIREFOX_DIR_RELATIVE "Library/Application Support/Firefox"

/* The files with the bookmarks and history, and with the cookies.           */
static const char *const places_name  = "places.sqlite";
static const char *const cookies_name = "cookies.sqlite";

/* Firefox's roots, by GUID: the folder every bookmark descends from, the
 * toolbar (which becomes BROWSER_BOOKMARKS_TOOLBAR here), and the tags
 * folder, whose "bookmarks" are tag copies and are left out.               */
static const char *const root_guid    = "root________";
static const char *const toolbar_guid = "toolbar_____";
static const char *const tags_guid    = "tags________";

/* How deep a folder path is followed before it is taken for a loop.        */
#define MAX_FOLDER_DEPTH 64

/* ── profiles.ini ───────────────────────────────────────────────────────── */

/*
 * firefox_home — Firefox's folder under the home directory.
 *
 * Output:
 *   malloc'd path, or NULL when the home folder is unknown.
 */
static char *
firefox_home(void)
{
    const char *home = browser_home_dir();
    return home != NULL ? browser_path_join(home, FIREFOX_DIR_RELATIVE) : NULL;
}

/*
 * add_profile — append a profile to the list.
 *
 * Inputs:
 *   list, count, cap — the list and its size and capacity
 *   name, path       — the profile's name and absolute folder (copied)
 *   is_default       — whether it is the default
 *
 * Output:
 *   0, or -1 when memory ran out.
 */
static int
add_profile(firefox_profile **list, size_t *count, size_t *cap, const char *name, const char *path, int is_default)
{
    if (browser_grow((void **)list, cap, *count, sizeof **list) != 0) {
        return -1;
    }
    firefox_profile *p = &(*list)[*count];
    p->name       = strdup(name);
    p->path       = strdup(path);
    p->is_default = is_default;
    if (p->name == NULL || p->path == NULL) {
        free(p->name);
        free(p->path);
        return -1;
    }
    (*count)++;
    return 0;
}

/*
 * firefox_profiles — see firefox_import.h.
 */
int
firefox_profiles(const char *firefox_dir, firefox_profile **out, size_t *count, char **err)
{
    *out   = NULL;
    *count = 0;
    char *home = NULL;
    if (firefox_dir == NULL) {
        home = firefox_home();
        if (home == NULL) {
            return browser_set_error(err, "the home folder is unknown");
        }
        firefox_dir = home;
    }
    char *ini_path = browser_path_join(firefox_dir, "profiles.ini");
    FILE *ini = ini_path != NULL ? fopen(ini_path, "r") : NULL;
    free(ini_path);
    if (ini == NULL) {
        free(home);
        return 0;                                   /* no Firefox: no profiles */
    }

    /* Two passes in one: the profile sections are collected as they come,
     * the [Install…] Default paths remembered to mark the defaults. */
    firefox_profile *list = NULL;
    size_t cap = 0, n = 0;
    char  *installs[16];
    size_t n_installs = 0;
    char   line[2048];
    int    in_profile = 0, in_install = 0, profile_default = 0;
    char   name[256] = "", path[1024] = "";
    int    relative = 1, failed = 0;

#define FLUSH_PROFILE() do {                                                      \
        if (in_profile && path[0] != '\0') {                                      \
            char *full = relative ? browser_path_join(firefox_dir, path) : strdup(path); \
            char *db   = full != NULL ? browser_path_join(full, places_name) : NULL; \
            struct stat st;                                                       \
            if (db != NULL && stat(db, &st) == 0                                  \
                && add_profile(&list, &n, &cap, name[0] != '\0' ? name : path, full, profile_default) != 0) { \
                failed = 1;                                                       \
            }                                                                     \
            free(db);                                                             \
            free(full);                                                           \
        }                                                                         \
        in_profile = 0; in_install = 0; profile_default = 0; relative = 1;        \
        name[0] = '\0'; path[0] = '\0';                                           \
    } while (0)

    while (!failed && fgets(line, sizeof line, ini) != NULL) {
        char *t = browser_trim_line(line);
        if (t[0] == '[') {
            FLUSH_PROFILE();
            in_profile = strncmp(t, "[Profile", 8) == 0;
            in_install = strncmp(t, "[Install", 8) == 0;
            continue;
        }
        char *eq = strchr(t, '=');
        if (eq == NULL) {
            continue;
        }
        *eq = '\0';
        const char *key = browser_trim_line(t), *value = browser_trim_line(eq + 1);
        if (in_profile) {
            if (strcmp(key, "Name") == 0) {
                snprintf(name, sizeof name, "%s", value);
            } else if (strcmp(key, "Path") == 0) {
                snprintf(path, sizeof path, "%s", value);
            } else if (strcmp(key, "IsRelative") == 0) {
                relative = strcmp(value, "0") != 0;
            } else if (strcmp(key, "Default") == 0) {
                profile_default = strcmp(value, "1") == 0;
            }
        } else if (in_install && strcmp(key, "Default") == 0 && n_installs < sizeof installs / sizeof *installs) {
            char *full = value[0] == '/' ? strdup(value) : browser_path_join(firefox_dir, value);
            if (full != NULL) {
                installs[n_installs++] = full;
            }
        }
    }
    FLUSH_PROFILE();
#undef FLUSH_PROFILE
    fclose(ini);
    free(home);

    /* An installation's default outranks a profile's own flag. */
    if (n_installs > 0) {
        for (size_t i = 0; i < n; i++) {
            list[i].is_default = 0;
            for (size_t j = 0; j < n_installs; j++) {
                if (strcmp(list[i].path, installs[j]) == 0) {
                    list[i].is_default = 1;
                }
            }
        }
    }
    for (size_t j = 0; j < n_installs; j++) {
        free(installs[j]);
    }
    if (failed) {
        firefox_profiles_free(list, n);
        return browser_set_error(err, "out of memory");
    }
    /* The default first; the order is otherwise profiles.ini's. */
    for (size_t i = 1; i < n; i++) {
        if (list[i].is_default && !list[0].is_default) {
            firefox_profile first = list[i];
            memmove(&list[1], &list[0], i * sizeof *list);
            list[0] = first;
        }
    }
    *out   = list;
    *count = n;
    return 0;
}

/*
 * firefox_profiles_free — see firefox_import.h.
 */
void
firefox_profiles_free(firefox_profile *profiles, size_t count)
{
    for (size_t i = 0; i < count; i++) {
        free(profiles[i].name);
        free(profiles[i].path);
    }
    free(profiles);
}

/* ── places.sqlite ──────────────────────────────────────────────────────── */

/* A Firefox bookmark folder, for the path of each bookmark, and where its
 * contents go in the store once that is known (resolve_parent).            */
typedef struct {
    sqlite3_int64 id;
    sqlite3_int64 parent;
    char         *title;
    int64_t       store_id;    /* the store folder, 0 for the top level      */
    int           resolved;    /* 0 not yet, 1 store_id set, -1 skipped      */
} folder;

/* The URLs the store holds, so a bookmark is looked up without a query per
 * row (browser_bookmark has no index on url): open addressing, grown at
 * half full.                                                               */
typedef struct {
    char  **slots;
    size_t  cap;
    size_t  count;
} url_set;

/*
 * url_hash — FNV-1a of a string.
 *
 * Inputs:
 *   s — the string
 *
 * Output:
 *   the hash.
 */
static uint64_t
url_hash(const char *s)
{
    uint64_t h = 1469598103934665603ULL;
    for (; *s != '\0'; s++) {
        h = (h ^ (unsigned char)*s) * 1099511628211ULL;
    }
    return h;
}

/*
 * url_set_add — add a URL to the set unless it is there.
 *
 * Inputs:
 *   set — the set
 *   url — the URL (copied)
 *
 * Output:
 *   1 added, 0 already there, -1 when memory ran out.
 */
static int
url_set_add(url_set *set, const char *url)
{
    if (set->count * 2 >= set->cap) {
        size_t  cap   = set->cap == 0 ? 1024 : set->cap * 2;
        char  **slots = calloc(cap, sizeof *slots);
        if (slots == NULL) {
            return -1;
        }
        for (size_t i = 0; i < set->cap; i++) {
            if (set->slots[i] != NULL) {
                size_t j = url_hash(set->slots[i]) % cap;
                while (slots[j] != NULL) {
                    j = (j + 1) % cap;
                }
                slots[j] = set->slots[i];
            }
        }
        free(set->slots);
        set->slots = slots;
        set->cap   = cap;
    }
    size_t i = url_hash(url) % set->cap;
    while (set->slots[i] != NULL) {
        if (strcmp(set->slots[i], url) == 0) {
            return 0;
        }
        i = (i + 1) % set->cap;
    }
    set->slots[i] = strdup(url);
    if (set->slots[i] == NULL) {
        return -1;
    }
    set->count++;
    return 1;
}

/*
 * url_set_free — release a set.
 *
 * Inputs:
 *   set — the set
 */
static void
url_set_free(url_set *set)
{
    for (size_t i = 0; i < set->cap; i++) {
        free(set->slots[i]);
    }
    free(set->slots);
    set->slots = NULL;
    set->cap = set->count = 0;
}

/*
 * remove_copy — close a copied database and remove its folder.
 *
 * Inputs:
 *   db  — the connection, or NULL
 *   tmp — the folder
 */
static void
remove_copy(sqlite3 *db, const char *tmp)
{
    sqlite3_close(db);
    const char *const names[] = { places_name, cookies_name };
    const char *const suffixes[] = { "", "-wal", "-shm", "-journal" };
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        for (size_t j = 0; j < sizeof suffixes / sizeof *suffixes; j++) {
            char name[64];
            snprintf(name, sizeof name, "%s%s", names[i], suffixes[j]);
            char *path = browser_path_join(tmp, name);
            if (path != NULL) {
                unlink(path);
                free(path);
            }
        }
    }
    rmdir(tmp);
}

/*
 * open_copy — copy one of a profile's databases (and its write-ahead log,
 * so nothing recent is missed) to a fresh temporary folder and open the
 * copy.  Firefox holds its databases with an exclusive lock while it
 * runs: the copy is how they are read without quitting it.
 *
 * Inputs:
 *   profile — the profile folder
 *   name    — the database file's name (places_name, cookies_name)
 *   tables  — SQL selecting from the tables it must have, to recognise it
 *   db      — out: the connection
 *   tmp     — out: the temporary folder, to remove afterwards (size >= 1024)
 *   err     — optional error out-param
 *
 * Output:
 *   0, or -1 with the folder removed.
 */
static int
open_copy(const char *profile, const char *name, const char *tables, sqlite3 **db, char *tmp, char **err)
{
    const char *base = getenv("TMPDIR");
    snprintf(tmp, 1024, "%s/browser-import-XXXXXX", base != NULL && base[0] != '\0' ? base : "/tmp");
    if (mkdtemp(tmp) == NULL) {
        return browser_set_error(err, "cannot make a temporary folder: %s", strerror(errno));
    }
    char wal[64];
    snprintf(wal, sizeof wal, "%s-wal", name);
    const char *const names[] = { name, wal };
    for (size_t i = 0; i < 2; i++) {
        char *from = browser_path_join(profile, names[i]);
        char *to   = browser_path_join(tmp, names[i]);
        int rc = from != NULL && to != NULL ? copyfile(from, to, NULL, COPYFILE_DATA) : -1;
        int missing = rc != 0 && errno == ENOENT;
        free(from);
        free(to);
        if (rc != 0 && (i == 0 || !missing)) {      /* the log may not exist */
            browser_set_error(err, "cannot copy %s from the profile: %s", names[i], strerror(errno));
            rmdir(tmp);
            return -1;
        }
    }
    char *copy = browser_path_join(tmp, name);
    int rc = copy != NULL ? sqlite3_open_v2(copy, db, SQLITE_OPEN_READWRITE, NULL) : SQLITE_NOMEM;
    free(copy);
    if (rc != SQLITE_OK) {
        browser_set_error(err, "cannot open the copied %s: %s", name, *db != NULL ? sqlite3_errmsg(*db) : "out of memory");
        remove_copy(*db, tmp);
        *db = NULL;
        return -1;
    }
    /* Firefox's tables must be there (a damaged file opens, then fails here). */
    if (sqlite3_exec(*db, tables, NULL, NULL, NULL) != SQLITE_OK) {
        browser_set_error(err, "%s is not a Firefox database: %s", name, sqlite3_errmsg(*db));
        remove_copy(*db, tmp);
        *db = NULL;
        return -1;
    }
    return 0;
}

/*
 * folder_by_id — find a folder.
 *
 * Inputs:
 *   folders, count — the folders
 *   id             — the one wanted
 *
 * Output:
 *   the folder, or NULL.
 */
static folder *
folder_by_id(folder *folders, size_t count, sqlite3_int64 id)
{
    for (size_t i = 0; i < count; i++) {
        if (folders[i].id == id) {
            return &folders[i];
        }
    }
    return NULL;
}

/*
 * folder_chain — the folders a bookmark is in, top level first: the titles
 * between a root child and it; under the toolbar root,
 * BROWSER_BOOKMARKS_TOOLBAR comes first, so what was on Firefox's bar is
 * on this one.
 *
 * Inputs:
 *   folders, count — every folder
 *   parent         — the bookmark's parent
 *   root           — the root's id
 *   toolbar        — the toolbar root's id
 *   tags           — the tags folder's id
 *   names          — receives the titles (MAX_FOLDER_DEPTH of them at most)
 *   depth          — out: how many
 *
 * Output:
 *   0, or -1 when the bookmark is a tag copy or its chain is broken (skip).
 */
static int
folder_chain(folder *folders, size_t count, sqlite3_int64 parent, sqlite3_int64 root,
             sqlite3_int64 toolbar, sqlite3_int64 tags, const char **names, size_t *depth)
{
    const char *up[MAX_FOLDER_DEPTH];
    size_t n = 0;
    sqlite3_int64 id = parent;
    while (id != root) {
        folder *f = folder_by_id(folders, count, id);
        if (f == NULL || id == tags || n == MAX_FOLDER_DEPTH) {
            return -1;
        }
        if (f->parent == root) {
            break;                                  /* a root child: not named, except the toolbar */
        }
        up[n++] = f->title;
        id = f->parent;
    }
    if (id == toolbar) {
        if (n == MAX_FOLDER_DEPTH) {
            return -1;
        }
        up[n++] = BROWSER_BOOKMARKS_TOOLBAR;
    }
    *depth = n;
    for (size_t i = 0; i < n; i++) {
        names[i] = up[n - 1 - i];
    }
    return 0;
}

/*
 * page_url — is this a URL of a page worth keeping (not a Firefox query,
 * internal page or script)?
 *
 * Inputs:
 *   url — the URL
 *
 * Output:
 *   1 or 0.
 */
static int
page_url(const char *url)
{
    return url != NULL && url[0] != '\0' && strncmp(url, "place:", 6) != 0 && strncmp(url, "about:", 6) != 0
           && strncmp(url, "javascript:", 11) != 0 && strncmp(url, "moz-extension:", 14) != 0;
}

/*
 * root_id — the id of a root folder by GUID.
 *
 * Inputs:
 *   db   — places.sqlite
 *   guid — the GUID
 *
 * Output:
 *   the id, or -1 when absent.
 */
static sqlite3_int64
root_id(sqlite3 *db, const char *guid)
{
    sqlite3_stmt *st = NULL;
    sqlite3_int64 id = -1;
    if (sqlite3_prepare_v2(db, "SELECT id FROM moz_bookmarks WHERE guid = ?1", -1, &st, NULL) == SQLITE_OK) {
        sqlite3_bind_text(st, 1, guid, -1, SQLITE_STATIC);
        if (sqlite3_step(st) == SQLITE_ROW) {
            id = sqlite3_column_int64(st, 0);
        }
    }
    sqlite3_finalize(st);
    return id;
}

/*
 * resolve_parent — the store folder a Firefox folder's bookmarks go in,
 * found or made once per folder (folder_chain, browser_store_folder_resolve)
 * and remembered in it; the root itself is the top level.
 *
 * Inputs:
 *   s              — the store
 *   folders, count — every folder
 *   parent         — the Firefox folder
 *   root, toolbar, tags — the roots (folder_chain)
 *   id             — out: the store folder, 0 for the top level
 *   err            — optional error out-param
 *
 * Output:
 *   1 with id set, 0 when bookmarks there are skipped, -1 on failure.
 */
static int
resolve_parent(browser_store *s, folder *folders, size_t count, sqlite3_int64 parent,
               sqlite3_int64 root, sqlite3_int64 toolbar, sqlite3_int64 tags, int64_t *id, char **err)
{
    folder *f = parent == root ? NULL : folder_by_id(folders, count, parent);
    if (parent != root && f == NULL) {
        return 0;
    }
    if (f != NULL && f->resolved != 0) {
        *id = f->store_id;
        return f->resolved > 0;
    }
    const char *names[MAX_FOLDER_DEPTH];
    size_t      depth = 0;
    int rc = folder_chain(folders, count, parent, root, toolbar, tags, names, &depth) == 0
           ? browser_store_folder_resolve(s, names, depth, 1, id, err) : 0;
    if (rc < 0) {
        return -1;
    }
    if (f != NULL) {
        f->resolved = rc > 0 ? 1 : -1;
        f->store_id = *id;
    }
    return rc > 0;
}

/*
 * import_bookmarks — every bookmark into the store (see firefox_import).
 *
 * Inputs:
 *   s   — the store, inside a batch
 *   db  — places.sqlite
 *   out — the counts, added to
 *   err — optional error out-param
 */
static int
import_bookmarks(browser_store *s, sqlite3 *db, firefox_import_result *out, char **err)
{
    sqlite3_int64 root    = root_id(db, root_guid);
    sqlite3_int64 toolbar = root_id(db, toolbar_guid);
    sqlite3_int64 tags    = root_id(db, tags_guid);
    if (root < 0) {
        return browser_set_error(err, "places.sqlite has no bookmark root; is this a Firefox profile?");
    }
    /* The folders, to name each bookmark's. */
    folder *folders = NULL;
    size_t  n_folders = 0, cap = 0;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT id, parent, title FROM moz_bookmarks WHERE type = 2", -1, &st, NULL) != SQLITE_OK) {
        return browser_set_error(err, "%s", sqlite3_errmsg(db));
    }
    while (sqlite3_step(st) == SQLITE_ROW) {
        if (browser_grow((void **)&folders, &cap, n_folders, sizeof *folders) != 0) {
            break;
        }
        const char *title = (const char *)sqlite3_column_text(st, 2);
        folders[n_folders].id       = sqlite3_column_int64(st, 0);
        folders[n_folders].parent   = sqlite3_column_int64(st, 1);
        folders[n_folders].title    = strdup(title != NULL ? title : "");
        folders[n_folders].resolved = 0;
        if (folders[n_folders].title != NULL) {
            n_folders++;
        }
    }
    sqlite3_finalize(st);

    /* The URLs already bookmarked, once; the import's own go in as added. */
    url_set known = { 0 };
    browser_bookmark_list have = { 0 };
    int rc = browser_store_bookmarks(s, NULL, &have, err);
    for (size_t i = 0; rc == 0 && i < have.count; i++) {
        if (have.items[i].url[0] != '\0' && url_set_add(&known, have.items[i].url) < 0) {
            rc = browser_set_error(err, "out of memory");
        }
    }
    browser_bookmark_list_free(&have);

    if (rc == 0 && sqlite3_prepare_v2(db, "SELECT b.parent, b.title, p.url, b.dateAdded FROM moz_bookmarks b"
                                          " JOIN moz_places p ON p.id = b.fk WHERE b.type = 1 ORDER BY b.parent, b.position",
                                      -1, &st, NULL) != SQLITE_OK) {
        rc = browser_set_error(err, "%s", sqlite3_errmsg(db));
    }
    while (rc == 0 && sqlite3_step(st) == SQLITE_ROW) {
        const char *title = (const char *)sqlite3_column_text(st, 1);
        const char *url   = (const char *)sqlite3_column_text(st, 2);
        time_t added = (time_t)(sqlite3_column_int64(st, 3) / 1000000);
        int64_t parent = 0;
        int wanted = page_url(url)
                   ? resolve_parent(s, folders, n_folders, sqlite3_column_int64(st, 0), root, toolbar, tags, &parent, err) : 0;
        int fresh  = wanted > 0 ? url_set_add(&known, url) : 0;
        if (wanted < 0 || fresh < 0) {
            rc = wanted < 0 ? -1 : browser_set_error(err, "out of memory");
            break;
        }
        if (fresh == 0) {
            out->bookmarks_skipped++;
            continue;
        }
        if (browser_store_bookmark_add(s, title != NULL ? title : "", url, parent, added > 0 ? added : time(NULL), err) < 0) {
            rc = -1;
            break;
        }
        out->bookmarks_added++;
    }
    sqlite3_finalize(st);
    url_set_free(&known);
    for (size_t i = 0; i < n_folders; i++) {
        free(folders[i].title);
    }
    free(folders);
    return rc;
}

/*
 * import_history — every visited page into the store (see firefox_import).
 *
 * Inputs:
 *   s   — the store, inside a batch
 *   db  — places.sqlite
 *   out — the counts, added to
 *   err — optional error out-param
 */
static int
import_history(browser_store *s, sqlite3 *db, firefox_import_result *out, char **err)
{
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, "SELECT p.url, p.title, p.visit_count, p.last_visit_date,"
                               " (SELECT MIN(visit_date) FROM moz_historyvisits v WHERE v.place_id = p.id)"
                               " FROM moz_places p WHERE p.visit_count > 0 AND p.hidden = 0",
                           -1, &st, NULL) != SQLITE_OK) {
        return browser_set_error(err, "%s", sqlite3_errmsg(db));
    }
    int rc = 0;
    while (sqlite3_step(st) == SQLITE_ROW) {
        const char *url   = (const char *)sqlite3_column_text(st, 0);
        const char *title = (const char *)sqlite3_column_text(st, 1);
        int64_t visits = sqlite3_column_int64(st, 2);
        time_t  last   = (time_t)(sqlite3_column_int64(st, 3) / 1000000);
        time_t  first  = sqlite3_column_type(st, 4) == SQLITE_NULL ? last : (time_t)(sqlite3_column_int64(st, 4) / 1000000);
        if (!page_url(url) || visits < 1) {
            continue;
        }
        if (browser_store_history_import(s, url, title, visits, first, last > 0 ? last : first, err) != 0) {
            rc = -1;
            break;
        }
        out->history_pages++;
        out->history_visits += (size_t)visits;
    }
    sqlite3_finalize(st);
    return rc;
}

/*
 * firefox_import — see firefox_import.h.
 */
int
firefox_import(browser_store *s, const char *profile, int bookmarks, int history,
               firefox_import_result *out, char **err)
{
    memset(out, 0, sizeof *out);
    if (!bookmarks && !history) {
        return 0;
    }
    sqlite3 *db = NULL;
    char tmp[1024];
    if (open_copy(profile, places_name, "SELECT 1 FROM moz_bookmarks, moz_places, moz_historyvisits LIMIT 1",
                  &db, tmp, err) != 0) {
        return -1;
    }
    int rc = browser_store_batch_begin(s, err);
    if (rc == 0 && bookmarks) {
        rc = import_bookmarks(s, db, out, err);
    }
    if (rc == 0 && history) {
        rc = import_history(s, db, out, err);
    }
    if (browser_store_batch_end(s, rc == 0, rc == 0 ? err : NULL) != 0) {
        rc = -1;
    }
    if (rc != 0) {
        memset(out, 0, sizeof *out);
    }
    remove_copy(db, tmp);
    return rc;
}

/* ── cookies.sqlite ─────────────────────────────────────────────────────── */

/*
 * firefox_cookies — see firefox_import.h.
 */
int
firefox_cookies(const char *profile, firefox_cookie **out, size_t *count, char **err)
{
    *out   = NULL;
    *count = 0;
    char *path = browser_path_join(profile, cookies_name);
    struct stat st;
    int present = path != NULL && stat(path, &st) == 0;
    free(path);
    if (!present) {
        return 0;
    }
    sqlite3 *db = NULL;
    char tmp[1024];
    if (open_copy(profile, cookies_name, "SELECT 1 FROM moz_cookies LIMIT 1", &db, tmp, err) != 0) {
        return -1;
    }
    sqlite3_stmt *stmt = NULL;
    int rc = 0;
    if (sqlite3_prepare_v2(db, "SELECT name, value, host, path, expiry, isSecure, isHttpOnly, sameSite FROM moz_cookies"
                               " WHERE originAttributes = '' AND expiry > ?1 ORDER BY host, path, name",
                           -1, &stmt, NULL) != SQLITE_OK) {
        rc = browser_set_error(err, "%s", sqlite3_errmsg(db));
    } else {
        sqlite3_bind_int64(stmt, 1, (sqlite3_int64)time(NULL));
    }
    firefox_cookie *list = NULL;
    size_t cap = 0, n = 0;
    while (rc == 0 && sqlite3_step(stmt) == SQLITE_ROW) {
        if (browser_grow((void **)&list, &cap, n, sizeof *list) != 0) {
            rc = browser_set_error(err, "out of memory");
            break;
        }
        firefox_cookie *c = &list[n];
        const char *name  = (const char *)sqlite3_column_text(stmt, 0);
        const char *value = (const char *)sqlite3_column_text(stmt, 1);
        const char *host  = (const char *)sqlite3_column_text(stmt, 2);
        const char *cpath = (const char *)sqlite3_column_text(stmt, 3);
        if (name == NULL || name[0] == '\0' || host == NULL || host[0] == '\0') {
            continue;
        }
        c->name      = strdup(name);
        c->value     = strdup(value != NULL ? value : "");
        c->host      = strdup(host);
        c->path      = strdup(cpath != NULL && cpath[0] != '\0' ? cpath : "/");
        c->expiry    = sqlite3_column_int64(stmt, 4);
        c->secure    = sqlite3_column_int(stmt, 5) != 0;
        c->http_only = sqlite3_column_int(stmt, 6) != 0;
        c->same_site = sqlite3_column_int(stmt, 7);
        if (c->name == NULL || c->value == NULL || c->host == NULL || c->path == NULL) {
            free(c->name);
            free(c->value);
            free(c->host);
            free(c->path);
            rc = browser_set_error(err, "out of memory");
            break;
        }
        n++;
    }
    sqlite3_finalize(stmt);
    remove_copy(db, tmp);
    if (rc != 0) {
        firefox_cookies_free(list, n);
        return -1;
    }
    *out   = list;
    *count = n;
    return 0;
}

/*
 * firefox_cookies_free — see firefox_import.h.
 */
void
firefox_cookies_free(firefox_cookie *cookies, size_t count)
{
    for (size_t i = 0; i < count; i++) {
        free(cookies[i].name);
        free(cookies[i].value);
        free(cookies[i].host);
        free(cookies[i].path);
    }
    free(cookies);
}
