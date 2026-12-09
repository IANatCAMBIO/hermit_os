/*
 * seed — create the development sandbox's database with a few bookmarks
 * and visits, through the store API, so `make run` has something to show.
 * Run by `make seed` with HERMIT_SHARED_DB and BROWSER_DATA_DIR set to the
 * sandbox.
 *
 * Output: exit status 0 when the database was written, 1 otherwise.
 */

#include "store.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* The bookmarks seeded: title, URL, folder path.  Two on the bar, a folder
 * on the bar, and two for the menu only.                                   */
static const char *const bookmarks[][3] = {
    { "Acid3",                    "http://acid3.acidtests.org/",          BROWSER_BOOKMARKS_TOOLBAR },
    { "DuckDuckGo",               "https://duckduckgo.com/",              BROWSER_BOOKMARKS_TOOLBAR },
    { "WebKit",                   "https://webkit.org/",                  BROWSER_BOOKMARKS_TOOLBAR BROWSER_FOLDER_SEP "Web" },
    { "MDN Web Docs",             "https://developer.mozilla.org/",       BROWSER_BOOKMARKS_TOOLBAR BROWSER_FOLDER_SEP "Web" },
    { "uBlock Origin",            "https://github.com/gorhill/uBlock",    "Reading" BROWSER_FOLDER_SEP "Tools" },
    { "Apple",                    "https://www.apple.com/",               "" },
};

/*
 * main — write the seed.
 *
 * Output:
 *   0 on success, 1 on a store error.
 */
int
main(void)
{
    if (getenv(SHARED_DB_ENV_VAR) == NULL) {
        fprintf(stderr, "seed: %s is not set; run `make seed`\n", SHARED_DB_ENV_VAR);
        return 1;
    }
    char *err = NULL;
    browser_store *store = browser_store_open(1, &err);
    if (store == NULL) {
        fprintf(stderr, "seed: cannot open the database: %s\n", err != NULL ? err : "?");
        free(err);
        return 1;
    }
    time_t now = time(NULL);
    for (size_t i = 0; i < sizeof bookmarks / sizeof bookmarks[0]; i++) {
        int64_t parent = 0;
        if (browser_store_folder_by_path(store, bookmarks[i][2], 1, &parent, &err) < 0
            || browser_store_bookmark_add(store, bookmarks[i][0], bookmarks[i][1], parent, now, &err) < 0) {
            fprintf(stderr, "seed: %s\n", err);
            free(err);
            browser_store_close(store);
            return 1;
        }
        browser_store_history_record(store, bookmarks[i][1], bookmarks[i][0], now - (time_t)i * 3600, NULL);
    }
    printf("seeded %s with %zu bookmarks\n", shared_db_file(browser_store_db(store)), sizeof bookmarks / sizeof bookmarks[0]);
    browser_store_close(store);
    return 0;
}
