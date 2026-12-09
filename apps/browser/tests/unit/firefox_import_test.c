/*
 * firefox_import_test — the Firefox importer on a made-up Firefox folder:
 * profiles.ini parsing (defaults, relative paths, profiles without a
 * places.sqlite), and an import from a places.sqlite built here with
 * Firefox's tables: folders, tags, smart folders, duplicates, history
 * merging, and the whole thing in one transaction.
 */

#include "check.h"
#include "firefox_import.h"

#include <sqlite3.h>

/*
 * write_text — a text file.
 */
static void
write_text(const char *path, const char *text)
{
    FILE *f = fopen(path, "w");
    if (f != NULL) {
        fputs(text, f);
        fclose(f);
    }
}

/*
 * run_sql — run statements on a database, exiting on failure.
 */
static void
run_sql(sqlite3 *db, const char *sql)
{
    char *msg = NULL;
    if (sqlite3_exec(db, sql, NULL, NULL, &msg) != SQLITE_OK) {
        fprintf(stderr, "sql: %s\n", msg);
        exit(2);
    }
}

/*
 * make_places — a places.sqlite with Firefox's layout and a few rows.
 *
 * Inputs:
 *   path — where to make it
 */
static void
make_places(const char *path)
{
    sqlite3 *db = NULL;
    if (sqlite3_open(path, &db) != SQLITE_OK) {
        exit(2);
    }
    run_sql(db,
        "CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR, visit_count INTEGER DEFAULT 0,"
        " hidden INTEGER DEFAULT 0 NOT NULL, last_visit_date INTEGER, guid TEXT);"
        "CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER DEFAULT NULL, parent INTEGER,"
        " position INTEGER, title LONGVARCHAR, dateAdded INTEGER, lastModified INTEGER, guid TEXT);"
        "CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, from_visit INTEGER, place_id INTEGER, visit_date INTEGER,"
        " visit_type INTEGER);"
        /* Firefox's roots. */
        "INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 0, '', 0, 0, 'root________');"
        "INSERT INTO moz_bookmarks VALUES (2, 2, NULL, 1, 0, 'menu', 0, 0, 'menu________');"
        "INSERT INTO moz_bookmarks VALUES (3, 2, NULL, 1, 1, 'toolbar', 0, 0, 'toolbar_____');"
        "INSERT INTO moz_bookmarks VALUES (4, 2, NULL, 1, 2, 'tags', 0, 0, 'tags________');"
        "INSERT INTO moz_bookmarks VALUES (5, 2, NULL, 1, 3, 'unfiled', 0, 0, 'unfiled_____');"
        /* Pages. */
        "INSERT INTO moz_places VALUES (10, 'https://webkit.org/', 'WebKit', 5, 0, 1700000500000000, 'p10');"
        "INSERT INTO moz_places VALUES (11, 'https://example.com/deep', 'Deep', 0, 0, NULL, 'p11');"
        "INSERT INTO moz_places VALUES (12, 'https://a.example/', 'A', 2, 0, 1700000900000000, 'p12');"
        "INSERT INTO moz_places VALUES (13, 'place:sort=8', 'Most Visited', 0, 0, NULL, 'p13');"
        "INSERT INTO moz_places VALUES (14, 'https://hidden.example/', 'Hidden', 3, 1, 1700000000000000, 'p14');"
        "INSERT INTO moz_places VALUES (15, 'about:config', 'Config', 9, 0, 1700000000000000, 'p15');"
        "INSERT INTO moz_places VALUES (16, 'https://tagged.example/', 'Tagged', 1, 0, 1700000100000000, 'p16');"
        "INSERT INTO moz_places VALUES (17, 'https://untitled.example/', NULL, 1, 0, 1700000200000000, 'p17');"
        /* Bookmarks: one on the toolbar, one two folders deep in the menu,
         * one already bookmarked here, a smart folder, one tagged (its copy
         * under the tag must not count), a separator. */
        "INSERT INTO moz_bookmarks VALUES (20, 1, 10, 3, 0, 'WebKit', 1600000000000000, 0, 'b20');"
        "INSERT INTO moz_bookmarks VALUES (21, 2, NULL, 2, 0, 'Work', 0, 0, 'f21');"
        "INSERT INTO moz_bookmarks VALUES (22, 2, NULL, 21, 0, 'Clients', 0, 0, 'f22');"
        "INSERT INTO moz_bookmarks VALUES (23, 1, 11, 22, 0, 'Deep', 1600000001000000, 0, 'b23');"
        "INSERT INTO moz_bookmarks VALUES (24, 1, 12, 5, 0, 'A again', 1600000002000000, 0, 'b24');"
        "INSERT INTO moz_bookmarks VALUES (25, 1, 13, 2, 1, 'Most Visited', 0, 0, 'b25');"
        "INSERT INTO moz_bookmarks VALUES (26, 2, NULL, 4, 0, 'mytag', 0, 0, 'f26');"
        "INSERT INTO moz_bookmarks VALUES (27, 1, 16, 26, 0, NULL, 0, 0, 'b27');"
        "INSERT INTO moz_bookmarks VALUES (28, 1, 16, 2, 2, 'Tagged', 1600000003000000, 0, 'b28');"
        "INSERT INTO moz_bookmarks VALUES (29, 3, NULL, 2, 3, NULL, 0, 0, 'b29');"
        /* Visits: WebKit's first visit is older than its last. */
        "INSERT INTO moz_historyvisits VALUES (1, 0, 10, 1700000000000000, 1);"
        "INSERT INTO moz_historyvisits VALUES (2, 0, 10, 1700000500000000, 1);"
        "INSERT INTO moz_historyvisits VALUES (3, 0, 12, 1700000900000000, 1);");
    sqlite3_close(db);
}

int
main(void)
{
    char scratch[1024];
    check_scratch_dir(scratch, sizeof scratch);
    char path[2048];

    /* A Firefox folder with three profiles: one without a places.sqlite. */
    snprintf(path, sizeof path, "%s/firefox/Profiles/aaaa.default", scratch);
    char *cmd = NULL;
    (void)cmd;
    char dir[1200];
    snprintf(dir, sizeof dir, "%s/firefox", scratch);
    mkdir(dir, 0700);
    snprintf(dir, sizeof dir, "%s/firefox/Profiles", scratch);
    mkdir(dir, 0700);
    snprintf(dir, sizeof dir, "%s/firefox/Profiles/aaaa.default", scratch);
    mkdir(dir, 0700);
    snprintf(dir, sizeof dir, "%s/firefox/Profiles/bbbb.default-release", scratch);
    mkdir(dir, 0700);
    snprintf(dir, sizeof dir, "%s/firefox/Profiles/cccc.empty", scratch);
    mkdir(dir, 0700);
    snprintf(path, sizeof path, "%s/firefox/Profiles/aaaa.default/places.sqlite", scratch);
    write_text(path, "not a database, but present");
    snprintf(path, sizeof path, "%s/firefox/Profiles/bbbb.default-release/places.sqlite", scratch);
    make_places(path);
    snprintf(path, sizeof path, "%s/firefox/profiles.ini", scratch);
    write_text(path,
        "[General]\nStartWithLastProfile=1\nVersion=2\n\n"
        "[Profile1]\nName=default\nIsRelative=1\nPath=Profiles/aaaa.default\nDefault=1\n\n"
        "[Profile0]\nName=default-release\nIsRelative=1\nPath=Profiles/bbbb.default-release\n\n"
        "[Profile2]\nName=empty\nIsRelative=1\nPath=Profiles/cccc.empty\n\n"
        "[Install0123]\nDefault=Profiles/bbbb.default-release\nLocked=1\n");
    snprintf(dir, sizeof dir, "%s/firefox", scratch);

    firefox_profile *profiles = NULL;
    size_t n = 0;
    char *err = NULL;
    check(firefox_profiles(dir, &profiles, &n, &err) == 0 && n == 2, "profiles: the two with a places.sqlite");
    check(n == 2 && strcmp(profiles[0].name, "default-release") == 0 && profiles[0].is_default,
          "profiles: the installation's default comes first, over the profile's own flag");
    check(n == 2 && strcmp(profiles[1].name, "default") == 0 && !profiles[1].is_default, "profiles: the other follows");
    check(n == 2 && strstr(profiles[0].path, "/firefox/Profiles/bbbb.default-release") != NULL, "profiles: relative paths resolved");
    char profile_path[1200];
    snprintf(profile_path, sizeof profile_path, "%s", n == 2 ? profiles[0].path : "");
    firefox_profiles_free(profiles, n);

    snprintf(path, sizeof path, "%s/nowhere", scratch);
    check(firefox_profiles(path, &profiles, &n, &err) == 0 && n == 0, "profiles: no profiles.ini means none, not an error");

    /* The import. */
    browser_store *s = browser_store_open(1, &err);
    if (s == NULL) {
        fprintf(stderr, "store: %s\n", err);
        return 2;
    }
    browser_store_bookmark_add(s, "A", "https://a.example/", 0, 1000, NULL);
    browser_store_history_record(s, "https://webkit.org/", "", 1700001000, NULL);   /* a visit of its own, no title */

    firefox_import_result r;
    check(firefox_import(s, profile_path, 1, 1, &r, &err) == 0, "import: succeeds");
    if (err != NULL) printf("     %s\n", err);
    check(r.bookmarks_added == 3 && r.bookmarks_skipped == 3, "import: 3 bookmarks added (WebKit, Deep, Tagged); 3 skipped (duplicate, smart folder, tag copy)");
    if (r.bookmarks_added != 3 || r.bookmarks_skipped != 3) printf("     added=%zu skipped=%zu\n", r.bookmarks_added, r.bookmarks_skipped);
    check(r.history_pages == 4 && r.history_visits == 9, "import: 4 history pages with 9 visits (hidden and about: left out)");
    if (r.history_pages != 4 || r.history_visits != 9) printf("     pages=%zu visits=%zu\n", r.history_pages, r.history_visits);

    browser_bookmark_list bookmarks = { 0 };
    browser_store_bookmarks(s, NULL, &bookmarks, NULL);
    size_t pages = 0;
    for (size_t i = 0; i < bookmarks.count; i++) {
        pages += !browser_bookmark_is_folder(&bookmarks.items[i]);
    }
    check(pages == 4 && bookmarks.count == 7, "bookmarks: four in all, in three folders (Bookmarks Toolbar, Work, Clients)");
    int deep_ok = 0, webkit_ok = 0;
    for (size_t i = 0; i < bookmarks.count; i++) {
        char *path = browser_bookmark_list_path(&bookmarks, bookmarks.items[i].parent_id);
        if (strcmp(bookmarks.items[i].url, "https://example.com/deep") == 0) {
            deep_ok = strcmp(path, "Work / Clients") == 0 && bookmarks.items[i].created_at == 1600000001;
        }
        if (strcmp(bookmarks.items[i].url, "https://webkit.org/") == 0) {
            webkit_ok = strcmp(path, BROWSER_BOOKMARKS_TOOLBAR) == 0 && strcmp(bookmarks.items[i].title, "WebKit") == 0;
        }
        free(path);
    }
    check(deep_ok, "bookmarks: the folders below the root are made, nested, with Firefox's date");
    check(webkit_ok, "bookmarks: a toolbar bookmark lands in the Bookmarks Toolbar folder");
    browser_bookmark_list_free(&bookmarks);

    browser_visit_list visits = { 0 };
    browser_store_history(s, "webkit", 0, &visits, NULL);
    check(visits.count == 1 && visits.items[0].visits == 6 && visits.items[0].first_visit == 1700000000
          && visits.items[0].last_visit == 1700001000 && strcmp(visits.items[0].title, "WebKit") == 0,
          "history: merged with the existing row: visits added, range widened, title filled");
    if (visits.count == 1) printf("     visits=%lld first=%lld last=%lld title=%s\n", (long long)visits.items[0].visits,
                                  (long long)visits.items[0].first_visit, (long long)visits.items[0].last_visit, visits.items[0].title);
    browser_visit_list_free(&visits);
    browser_store_history(s, "untitled", 0, &visits, NULL);
    check(visits.count == 1 && strcmp(visits.items[0].title, "") == 0, "history: a NULL title is ''");
    browser_visit_list_free(&visits);

    /* Bookmarks only, again: everything is a duplicate now. */
    check(firefox_import(s, profile_path, 1, 0, &r, &err) == 0 && r.bookmarks_added == 0 && r.bookmarks_skipped == 6
          && r.history_pages == 0, "import: a second run adds nothing");
    check(firefox_import(s, profile_path, 0, 0, &r, &err) == 0 && r.history_pages == 0, "import: nothing asked, nothing done");

    /* A bad profile fails cleanly, writing nothing. */
    snprintf(path, sizeof path, "%s/firefox/Profiles/aaaa.default", scratch);
    check(firefox_import(s, path, 1, 1, &r, &err) != 0 && err != NULL, "import: a corrupt places.sqlite is an error");
    if (err != NULL) { printf("     (%s)\n", err); free(err); err = NULL; }
    snprintf(path, sizeof path, "%s/firefox/Profiles/cccc.empty", scratch);
    check(firefox_import(s, path, 1, 1, &r, &err) != 0 && err != NULL, "import: a profile without places.sqlite is an error");
    free(err);
    err = NULL;
    browser_store_history(s, NULL, 0, &visits, NULL);
    check(visits.count == 4, "import: the failures wrote nothing");
    if (visits.count != 4) printf("     %zu history rows\n", visits.count);
    browser_visit_list_free(&visits);

    /* Batches themselves. */
    check(browser_store_batch_begin(s, &err) == 0 && browser_store_batch_begin(s, &err) != 0, "batch: not nestable");
    free(err);
    err = NULL;
    browser_store_bookmark_add(s, "Rolled", "https://rolled.example/", 0, 1, NULL);
    check(browser_store_batch_end(s, 0, &err) == 0, "batch: rolled back");
    int64_t id = 0;
    check(browser_store_bookmark_find(s, "https://rolled.example/", &id, NULL) == 0, "batch: the rolled-back bookmark is not there");
    check(browser_store_batch_end(s, 1, &err) != 0, "batch: ending a batch that is not open is an error");
    free(err);
    err = NULL;
    browser_store_close(s);
    return check_result();
}
