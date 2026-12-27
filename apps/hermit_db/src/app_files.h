/* ===========================================================================
 * app_files.h — the apps' own small files, archived and put back
 *
 * Beside the shared database, in the Hermit OS folder, are Notes' and
 * Tasks' settings and Browser's open tabs, downloads list and plugins.  The
 * other apps' settings are in macOS's user defaults (app_settings.h).  An
 * archive of all these goes with each backup of the shared database.  What an
 * app can fetch or make again (Browser's filter lists, compiled rules and
 * site icons) is not in it, nor is anything in the run folder.
 * =========================================================================== */

#ifndef APP_FILES_H
#define APP_FILES_H

#include "shared_db.h"

/* An archive's name: "hermit_files-YYYYMMDD-HHMMSSZ.tgz". */
#define APP_FILES_PREFIX "hermit_files-"
#define APP_FILES_SUFFIX ".tgz"

/*
 * app_files_backup — make one, under the shared database's backup policy:
 * the same folder, as many kept.
 *
 * Inputs:
 *   db   — an open read-write connection
 *   path — the shared database
 *   err  — receives the reason on failure
 *
 * Output: 0 when made or there is nothing to archive, -1 on failure.
 */
int app_files_backup(shared_db *db, const char *path, char **err);

/*
 * app_files_restore — put an archive's files back.  Refused while another
 * process has the shared database open: Notes, Tasks or Browser would write
 * its own over them; the caller sees to it that no other app is running
 * (app_settings_import).  The archive is unpacked in a folder of its own first;
 * each file it replaces is moved into a pre-restore-files-… folder beside
 * the database, which nothing ever deletes, and so are the settings the
 * archive's replace.  A file the archive does not
 * have is left as it is.
 *
 * Inputs:
 *   path    — the shared database
 *   archive — the archive
 *   message — receives the reason on failure
 *
 * Output: 0 when all are back, -1 when not.
 */
int app_files_restore(const char *path, const char *archive, char **message);

#endif /* APP_FILES_H */
