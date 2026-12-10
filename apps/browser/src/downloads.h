/*
 * downloads — the record of what Browser downloaded, for the toolbar's
 * ⋯ ▸ Show Downloads popover: the files, newest first, that still exist,
 * until the popover's Clear empties it.  Plain C
 * over one text file in the data directory (browser_paths.h), a line per
 * download, "<unix time>\t<path>", oldest first, trimmed to the last
 * browser_look_downloads_keep.  Written whole and atomically
 * (browser_write_file), so a reader never sees half a record.
 */

#ifndef BROWSER_DOWNLOADS_H
#define BROWSER_DOWNLOADS_H

#include <stddef.h>
#include <stdint.h>

/* The record, in the data directory.                                        */
#define BROWSER_DOWNLOADS_FILE "downloads.txt"

/* One download.                                                             */
typedef struct {
    char   *path;   /* where it landed (malloc'd)        */
    int64_t time;   /* when it finished, UNIX seconds     */
} browser_download_record;

/*
 * browser_downloads_record — a download finished: add it to the record,
 * dropping the oldest beyond browser_look_downloads_keep.
 *
 * Inputs:
 *   path — the file's absolute path, without a newline (one would break
 *          the line format and is refused)
 *   time — when it finished, UNIX seconds
 *   err  — optional out: a malloc'd message on failure
 *
 * Output:
 *   0 on success, -1 on failure (a bad path, no data directory, the file
 *   not writable), err set.
 */
int browser_downloads_record(const char *path, int64_t time, char **err);

/*
 * browser_downloads_clear — forget every download: the record is emptied.
 * The files themselves are left where they are.
 *
 * Inputs:
 *   err — optional out: a malloc'd message on failure
 *
 * Output:
 *   0 on success, -1 on failure (no data directory, the file not
 *   writable), err set.
 */
int browser_downloads_clear(char **err);

/*
 * browser_downloads_recent — the recorded downloads whose files still
 * exist, newest first.  A record whose file was moved or deleted is left
 * out (there is nothing to show), without being removed from the file.
 *
 * Inputs:
 *   count — receives how many
 *
 * Output:
 *   malloc'd array (browser_downloads_free it), or NULL with *count 0 when
 *   there are none or the record cannot be read.
 */
browser_download_record *browser_downloads_recent(size_t *count);

/*
 * browser_downloads_free — release what browser_downloads_recent returned.
 *
 * Inputs:
 *   records — the array, may be NULL
 *   count   — how many
 */
void browser_downloads_free(browser_download_record *records, size_t count);

#endif /* BROWSER_DOWNLOADS_H */
