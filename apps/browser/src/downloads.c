/*
 * downloads — the download record (downloads.h).
 */

#include "downloads.h"

#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "browser_paths.h"
#include "look.h"

/*
 * record_path — the record file's path.
 *
 * Output:
 *   malloc'd path, or NULL when there is no data directory.
 */
static char *
record_path(void)
{
    char *dir = browser_data_dir();
    if (dir == NULL) {
        return NULL;
    }
    char *path = browser_path_join(dir, BROWSER_DOWNLOADS_FILE);
    free(dir);
    return path;
}

/*
 * parse — the record file's lines as records, oldest first; a line that
 * is not "<time>\t<path>" is skipped.
 *
 * Inputs:
 *   text  — the file's contents, NUL-terminated; cut into lines in place
 *   count — receives how many records
 *
 * Output:
 *   malloc'd array (paths point into text), or NULL with *count 0.
 */
static browser_download_record *
parse(char *text, size_t *count)
{
    size_t lines = 0;
    for (const char *p = text; *p != '\0'; p++) {
        lines += *p == '\n';
    }
    browser_download_record *records = lines > 0 ? calloc(lines, sizeof *records) : NULL;
    *count = 0;
    if (records == NULL) {
        return NULL;
    }
    char *line = text;
    while (*line != '\0') {
        char *end = strchr(line, '\n');
        if (end == NULL) {
            break;
        }
        *end = '\0';
        char *tab = strchr(line, '\t');
        if (tab != NULL && tab[1] == '/') {
            *tab = '\0';
            records[*count].time = (int64_t)strtoll(line, NULL, 10);
            records[*count].path = tab + 1;
            (*count)++;
        }
        line = end + 1;
    }
    return records;
}

/*
 * browser_downloads_record — see downloads.h.
 */
int
browser_downloads_record(const char *path, int64_t time, char **err)
{
    if (path == NULL || path[0] != '/' || strchr(path, '\n') != NULL) {
        return browser_set_error(err, "downloads: not an absolute single-line path");
    }
    char *file = record_path();
    if (file == NULL) {
        return browser_set_error(err, "downloads: no data directory");
    }
    size_t count = 0;
    char *old_text = browser_read_file(file, NULL);
    browser_download_record *old = old_text != NULL ? parse(old_text, &count) : NULL;

    /* The last keep - 1 old records, then the new one. */
    size_t keep  = (size_t)browser_look_downloads_keep;
    size_t first = count + 1 > keep ? count + 1 - keep : 0;
    size_t size  = strlen(path) + 32;
    for (size_t i = first; i < count; i++) {
        size += strlen(old[i].path) + 32;
    }
    char *text = malloc(size);
    if (text == NULL) {
        free(old);
        free(old_text);
        free(file);
        return browser_set_error(err, "downloads: out of memory");
    }
    size_t at = 0;
    for (size_t i = first; i < count; i++) {
        at += (size_t)snprintf(text + at, size - at, "%" PRId64 "\t%s\n", old[i].time, old[i].path);
    }
    at += (size_t)snprintf(text + at, size - at, "%" PRId64 "\t%s\n", time, path);
    int rc = browser_write_file(file, text, at);
    if (rc != 0) {
        browser_set_error(err, "downloads: cannot write %s: %s", file, strerror(errno));
    }
    free(text);
    free(old);
    free(old_text);
    free(file);
    return rc;
}

/*
 * browser_downloads_clear — see downloads.h.
 */
int
browser_downloads_clear(char **err)
{
    char *file = record_path();
    if (file == NULL) {
        return browser_set_error(err, "downloads: no data directory");
    }
    int rc = browser_write_file(file, "", 0);
    if (rc != 0) {
        browser_set_error(err, "downloads: cannot write %s: %s", file, strerror(errno));
    }
    free(file);
    return rc;
}

/*
 * browser_downloads_recent — see downloads.h.
 */
browser_download_record *
browser_downloads_recent(size_t *count)
{
    *count = 0;
    char *file = record_path();
    char *text = file != NULL ? browser_read_file(file, NULL) : NULL;
    free(file);
    if (text == NULL) {
        return NULL;
    }
    size_t all = 0;
    browser_download_record *lines = parse(text, &all);
    browser_download_record *records = all > 0 ? calloc(all, sizeof *records) : NULL;
    if (records != NULL) {
        for (size_t i = all; i-- > 0;) {
            if (access(lines[i].path, F_OK) == 0) {
                records[*count].path = strdup(lines[i].path);
                records[*count].time = lines[i].time;
                if (records[*count].path != NULL) {
                    (*count)++;
                }
            }
        }
    }
    free(lines);
    free(text);
    if (*count == 0) {
        free(records);
        return NULL;
    }
    return records;
}

/*
 * browser_downloads_free — see downloads.h.
 */
void
browser_downloads_free(browser_download_record *records, size_t count)
{
    for (size_t i = 0; records != NULL && i < count; i++) {
        free(records[i].path);
    }
    free(records);
}
