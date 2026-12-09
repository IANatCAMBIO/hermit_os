/*
 * downloads_test — the download record: recording, newest first, files
 * that are gone left out, the cap, bad paths refused.
 */

#include "check.h"
#include "downloads.h"
#include "look.h"

/*
 * touch — make an empty file.
 */
static void
touch(const char *path)
{
    FILE *f = fopen(path, "w");
    if (f != NULL) {
        fclose(f);
    }
}

int
main(void)
{
    char scratch[1024];
    check_scratch_dir(scratch, sizeof scratch);
    char a[1200], b[1200], gone[1200];
    snprintf(a, sizeof a, "%s/a.pdf", scratch);
    snprintf(b, sizeof b, "%s/b.zip", scratch);
    snprintf(gone, sizeof gone, "%s/gone.txt", scratch);
    touch(a);
    touch(b);

    size_t count = 7;
    check(browser_downloads_recent(&count) == NULL && count == 0, "recent: none before any download");

    char *err = NULL;
    check(browser_downloads_record("relative.txt", 1, &err) == -1 && err != NULL, "record: a relative path is refused");
    free(err);
    err = NULL;
    check(browser_downloads_record("/tmp/two\nlines", 1, &err) == -1 && err != NULL, "record: a newline in the path is refused");
    free(err);
    err = NULL;

    check(browser_downloads_record(a, 1000, &err) == 0, "record: a");
    check(browser_downloads_record(gone, 2000, &err) == 0, "record: a file that will go");
    check(browser_downloads_record(b, 3000, &err) == 0, "record: b");
    browser_download_record *recent = browser_downloads_recent(&count);
    check(count == 2 && recent != NULL, "recent: the two files that exist");
    if (count == 2) {
        check_str(recent[0].path, b, "recent: the newest first");
        check(recent[0].time == 3000 && recent[1].time == 1000, "recent: their times");
        check_str(recent[1].path, a, "recent: the older second");
    }
    browser_downloads_free(recent, count);

    /* The cap: after keep + 3 more, the oldest are gone, the newest kept. */
    for (int i = 0; i < browser_look_downloads_keep + 3; i++) {
        char path[1300];
        snprintf(path, sizeof path, "%s/file-%02d.bin", scratch, i);
        touch(path);
        check(browser_downloads_record(path, 10000 + i, &err) == 0, "record: one of many");
    }
    recent = browser_downloads_recent(&count);
    check(count == (size_t)browser_look_downloads_keep, "cap: the last browser_look_downloads_keep remain");
    if (count > 0) {
        char last[1300];
        snprintf(last, sizeof last, "%s/file-%02d.bin", scratch, browser_look_downloads_keep + 2);
        check_str(recent[0].path, last, "cap: the newest first");
        check(recent[count - 1].time == 10003, "cap: a and b and the first three of many dropped");
    }
    browser_downloads_free(recent, count);
    browser_downloads_free(NULL, 0);
    return check_result();
}
