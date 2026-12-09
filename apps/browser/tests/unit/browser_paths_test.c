/*
 * browser_paths_test — the core's shared helpers: trimming, list growth,
 * the home directory and path joining.
 */

#include "check.h"
#include "browser_paths.h"

#include <stdlib.h>
#include <string.h>

int
main(void)
{
    size_t      len = 9;
    const char *t   = browser_trim("  a b\t\n  ", &len);
    check(len == 3 && strncmp(t, "a b", 3) == 0, "trim: blanks at both ends go");
    len = 3;
    browser_trim("   ", &len);
    check(len == 0, "trim: an all-blank run is empty");
    len = 0;
    browser_trim("", &len);
    check(len == 0, "trim: an empty run stays empty");
    char line[] = "\t key = value \r\n";
    check_str(browser_trim_line(line), "key = value", "trim_line: in place, line ending included");

    int   *items = NULL;
    size_t cap   = 0;
    int    ok    = 1;
    for (size_t i = 0; i < 100 && ok; i++) {
        ok = browser_grow((void **)&items, &cap, i, sizeof *items) == 0 && cap > i;
        if (ok) {
            items[i] = (int)i;
        }
    }
    check(ok && items[99] == 99 && cap >= 100, "grow: room for each of 100 items");
    size_t before = cap;
    check(browser_grow((void **)&items, &cap, 50, sizeof *items) == 0 && cap == before, "grow: no growth while there is room");
    free(items);

    const char *home = browser_home_dir();
    check(home != NULL && home[0] == '/', "home: an absolute path");
    char *joined = browser_path_join("/a", "b");
    check_str(joined, "/a/b", "join: dir/name");
    free(joined);
    return check_result();
}
