/* ===========================================================================
 * app_files.c — the apps' own small files, archived and put back (see
 * app_files.h)
 * =========================================================================== */

#include "app_files.h"
#include "app_settings.h"
#include "cdb.h"

#include <errno.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* What the archive of the apps' files holds, beside the shared database. */
static const char * const app_files[] = {
    "notes", "tasks", "browser/session.json", "browser/downloads.txt", "browser/plugins"
};
#define APP_FILE_COUNT (sizeof app_files / sizeof *app_files)

/* The archive's folder for the settings that are not files there.          */
#define SETTINGS_DIR "preferences"

/*
 * app_files_there — which of them exist.
 *
 * Inputs:
 *   db_path — the shared database
 *   there   — receives their names, borrowed
 *
 * Output: how many.
 */
static size_t
app_files_there(const char *db_path, const char *there[APP_FILE_COUNT])
{
    size_t count = 0;
    for (size_t i = 0; i < APP_FILE_COUNT; i++) {
        char *path = cdb_words("%.*s/%s", (int)(strrchr(db_path, '/') - db_path), db_path, app_files[i]);
        if (access(path, F_OK) == 0) {
            there[count++] = app_files[i];
        }
        free(path);
    }
    return count;
}

/*
 * run_tar — run tar, directly, no shell, and wait for it.
 *
 * Inputs:
 *   argv — its arguments, "tar" first, NULL last
 *
 * Output: its exit status, or nonzero when it did not run or was killed.
 */
static int
run_tar(const char *const *argv)
{
    char *none[] = { NULL };
    pid_t pid;
    int   status = 0;
    if (posix_spawn(&pid, "/usr/bin/tar", NULL, NULL, (char *const *)argv, none) != 0) {
        return -1;
    }
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
    }
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

/*
 * copy_app_files — the archive's copy (shared_backup_series): tar, run
 * directly, no shell.
 *
 * Inputs:
 *   dest   — the archive to write
 *   newest — unused: one is made with every backup of the shared database
 *   ctx    — the shared database's path
 *   err    — receives the reason on failure
 *
 * Output: 0 when written, -1 on failure.
 */
static int
copy_app_files(const char *dest, const char *newest, void *ctx, char **err)
{
    (void)newest;
    const char *db_path = ctx;
    const char *there[APP_FILE_COUNT];
    size_t      count   = app_files_there(db_path, there);
    char       *dir     = cdb_words("%.*s", (int)(strrchr(db_path, '/') - db_path), db_path);
    char       *made    = cdb_words("%s.d", dest);
    char       *folder  = cdb_words("%s/" SETTINGS_DIR, made);
    int         rc      = mkdir(made, 0700);
    const char *argv[12 + APP_FILE_COUNT + 1] = {
        "tar", "-czf", dest, "--exclude", "*.lock", "--exclude", "*.sock", "-C",
    };
    size_t      n       = 8;
    argv[n++] = dir;
    for (size_t i = 0; i < count; i++) {
        argv[n++] = there[i];
    }
    argv[n++] = "-C";
    argv[n++] = made;
    argv[n++] = SETTINGS_DIR;
    if (rc != 0) {
        *err = cdb_words("the apps' settings could not be copied: %s", strerror(errno));
    } else if ((rc = app_settings_export(folder, err)) == 0 && (rc = run_tar(argv)) != 0) {
        *err = strdup("the apps' own files could not be archived");
    }
    app_settings_discard(folder);
    rmdir(made);
    free(folder);
    free(made);
    free(dir);
    if (rc != 0) {
        return -1;
    }
    chmod(dest, 0600);
    return 0;
}

/*
 * app_files_backup — see app_files.h.
 */
int
app_files_backup(shared_db *db, const char *path, char **err)
{
    const char          *there[APP_FILE_COUNT];
    shared_backup_series series = {
        .key_prefix  = "",
        .name_prefix = APP_FILES_PREFIX,
        .name_suffix = APP_FILES_SUFFIX,
        .live_path   = path,
        .copy        = copy_app_files,
        .ctx         = (void *)path,
    };
    return app_files_there(path, there) == 0 && !app_settings_there() ? 0
         : shared_series_backup(db, &series, NULL, err);
}

/*
 * put_back — one unpacked file or folder to its place, what is there now
 * moved aside.
 *
 * Inputs:
 *   dir    — the Hermit OS folder
 *   staged — the folder the archive was unpacked in
 *   aside  — the folder for what is replaced
 *   name   — the entry of app_files
 *
 * Output: 0 when it is in place or the archive has none, -1 with errno set
 *         when not; what was there is then back.
 */
static int
put_back(const char *dir, const char *staged, const char *aside, const char *name)
{
    char *from = cdb_words("%s/%s", staged, name);
    char *live = cdb_words("%s/%s", dir, name);
    char *kept = cdb_words("%s/%s", aside, name);
    int   rc   = 0;
    if (access(from, F_OK) == 0) {
        char *p = strchr(live + strlen(dir) + 1, '/');
        char *q = strrchr(kept, '/');
        if (p != NULL) {
            *p = *q = '\0';          /* "browser/…": its folder, both sides  */
            mkdir(live, 0700);
            mkdir(kept, 0700);
            *p = *q = '/';
        }
        bool was = access(live, F_OK) == 0;
        rc = was ? rename(live, kept) : 0;
        if (rc == 0 && (rc = rename(from, live)) != 0 && was) {
            int why = errno;
            rename(kept, live);
            errno = why;
        }
    }
    free(from);
    free(live);
    free(kept);
    return rc;
}

/*
 * app_files_restore — see app_files.h.
 */
int
app_files_restore(const char *path, const char *archive, char **message)
{
    char *holders = cdb_other_holders(path);
    if (holders == NULL || holders[0] != '\0') {
        cdb_take_message(message, holders == NULL
            ? cdb_words("Cannot tell which apps are running, so nothing was changed.")
            : cdb_words("The database is open in %s: quit it and restore again.", holders));
        free(holders);
        return -1;
    }
    free(holders);

    time_t    now = time(NULL);
    struct tm tm;
    char      stamp[32] = "";
    if (gmtime_r(&now, &tm) != NULL) {
        strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%SZ", &tm);
    }
    char       *dir    = cdb_words("%.*s", (int)(strrchr(path, '/') - path), path);
    char       *aside  = cdb_words("%s/pre-restore-files-%s", dir, stamp);
    char       *staged = cdb_words("%s/unpacked", aside);
    const char *argv[] = { "tar", "-xzf", archive, "-C", staged, NULL };
    char       *settings = cdb_words("%s/" SETTINGS_DIR, staged);
    char       *replaced = cdb_words("%s/" SETTINGS_DIR, aside);
    int         rc     = -1;
    if (mkdir(aside, 0700) != 0 || mkdir(staged, 0700) != 0) {
        cdb_take_message(message, cdb_words("Cannot make %s: %s", aside, strerror(errno)));
    } else if (run_tar(argv) != 0) {
        cdb_take_message(message, cdb_words("The archive could not be unpacked; nothing was changed."));
    } else {
        /* An archive made before settings were in it has no folder of them. */
        rc = access(settings, F_OK) == 0 ? app_settings_import(settings, replaced, message) : 0;
        for (size_t i = 0; i < APP_FILE_COUNT && rc == 0; i++) {
            rc = put_back(dir, staged, aside, app_files[i]);
            if (rc != 0) {
                cdb_take_message(message, cdb_words("%s could not be put back: %s.  What was replaced before it "
                                                    "is in %s.", app_files[i], strerror(errno), aside));
            }
        }
    }
    char *browser = cdb_words("%s/browser", staged);
    app_settings_discard(settings);
    rmdir(browser);                  /* empty now, or kept with what is left */
    rmdir(staged);
    rmdir(aside);
    free(browser);
    free(replaced);
    free(settings);
    free(staged);
    free(aside);
    free(dir);
    return rc;
}
