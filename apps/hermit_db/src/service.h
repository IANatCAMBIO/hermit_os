/* ===========================================================================
 * service.h — the daemon: the open database, its verdict, and the passes
 *
 * One cdb_service is the whole of what Hermit OS Database Manager does while it
 * sits in the menu bar.  Starting it resolves where the shared database
 * is (shared_db_path), takes the one-copy lock beside it, adopts the file
 * or creates it, runs the integrity check, and arms two timers: the
 * backup poll (every SHARED_BACKUP_POLL_MIN minutes, the first soon after
 * launch, so a backup that fell due while nothing was running is made at
 * once) and the daily integrity check.  The window asks it for the facts
 * it shows and tells it to check or back up now.
 *
 * It does the same for the Vault database (vault_file.h) once the user has
 * said which file that is (cdb_service_set_vault); most calls take a
 * cdb_which.  The two are looked after separately: a check, backup or
 * restore of one does not wait for the other, except that a restore of
 * the shared database, which holds the settings of both, waits for a
 * backup of either.
 *
 * When Vault records what it proved about its database's contents
 * (lib/vault_proof), after an unlock or a save, the file is checked again
 * within a second or so.
 *
 * Threading: MAIN THREAD ONLY, apart from the passes, which run on a
 * global dispatch queue with a connection of their own (a connection
 * never crosses threads) and hand their outcome back to the main queue.
 * The hooks are called on the main thread.  A pass still running when the
 * service stops finishes on its own and reports to no one.
 *
 * Plain C: strings are malloc'd and freed with free().
 * =========================================================================== */

#ifndef CDB_SERVICE_H
#define CDB_SERVICE_H

#include "cdb.h"

typedef struct cdb_service cdb_service;

/*
 * What the service tells its owner.  Each may be NULL.
 *
 *   state_changed — a fact the window shows moved: a check started or
 *                   landed, a probe of the file's size and digest landed,
 *                   a backup pass ended, the backup policy was stored.
 *                   Repaint.
 *   problem       — something the user must see: the integrity check
 *                   found damage or could not run, Back Up Now failed or
 *                   was refused, a restore failed or was refused, a file
 *                   could not be taken on as the Vault database.
 *
 * A success is never announced: the window reads the verdict, the last
 * backup and the file's state from the service when it repaints.
 */
typedef struct {
    void (*state_changed)(cdb_service *service, void *ctx);
    void (*problem)(cdb_service *service, const char *title, const char *message,
                    void *ctx);
    void *ctx;
} cdb_service_hooks;

/*
 * cdb_service_start — bring the daemon up (see the header above).  The
 * one place the database may be CREATED: no other process does.
 *
 * Inputs:
 *   hooks — how to reach the owner; copied
 *   kind  — optional; receives whether the file was adopted or created
 *   err   — optional; receives the reason on failure: the location could
 *           not be resolved, another copy holds the lock ("already
 *           running"), or the file could not be opened or created
 *
 * Output: the service (cdb_service_stop it), or NULL.
 */
cdb_service *cdb_service_start(const cdb_service_hooks *hooks, cdb_open_kind *kind,
                               char **err);

/*
 * cdb_service_stop — end the daemon's work: the timers go, the database
 * is closed, the lock released, and no hook is called again.  Safe with
 * NULL.
 *
 * Inputs:
 *   service — the service
 */
void cdb_service_stop(cdb_service *service);

/*
 * cdb_service_db — the main connection, for the window's reads and the
 * policy writes.
 *
 * Inputs:
 *   service — the service
 *
 * Output: the connection (borrowed); NULL while a restore runs, and after
 *         one whose database would not open again.
 */
shared_db *cdb_service_db(cdb_service *service);

/*
 * cdb_service_changed — tell the owner a shown fact moved (the
 * state_changed hook).  The service calls it for its own work; Settings
 * calls it after storing the backup policy, so the window says the new one.
 *
 * Inputs:
 *   service — the service
 */
void cdb_service_changed(cdb_service *service);

/*
 * cdb_service_path — a database's file.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: the absolute path (borrowed); NULL for the Vault database until
 *         the user has chosen one.
 */
const char *cdb_service_path(cdb_service *service, cdb_which which);

/*
 * cdb_service_set_vault — take a KeePass file on as the Vault database, or
 * stop looking after the one there is.  The file is read and checked on a
 * worker (cdb_service_checking meanwhile); when it is a KeePass file, sound
 * or damaged, its path goes into shared_settings and its first backup is
 * made at once.  One that is not, or cannot be read, is refused through
 * the problem hook and the file there was stays.  Refused, the same way,
 * while a pass over the present file is running.  Nothing is ever written
 * to, moved or deleted, and the backups of the previous file stay.
 *
 * Inputs:
 *   service — the service
 *   path    — the file, absolute (copied; a link is followed); NULL to
 *             stop looking after it
 */
void cdb_service_set_vault(cdb_service *service, const char *path);

/*
 * cdb_service_format — the Vault database's format as the last check read
 * it (vault_bytes_check).
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: the words (borrowed), or NULL when unknown, as always for the
 *         shared database.
 */
const char *cdb_service_format(cdb_service *service, cdb_which which);

/*
 * cdb_service_health — the last verdict, held in memory for the life of
 * the service and never written down (cdb.h says why).
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: the verdict (borrowed; `when` is 0 before the first lands).
 */
const cdb_health *cdb_service_health(cdb_service *service, cdb_which which);

/*
 * cdb_service_checking — whether an integrity check is running now.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true while one is.
 */
bool cdb_service_checking(cdb_service *service, cdb_which which);

/*
 * cdb_service_backing_up — whether a backup pass is running now.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true while one is.
 */
bool cdb_service_backing_up(cdb_service *service, cdb_which which);

/*
 * cdb_service_file_size — the file's size as the last probe read it.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: bytes; -1 before the first probe, or when the file could not be
 *         read.
 */
int64_t cdb_service_file_size(cdb_service *service, cdb_which which);

/*
 * cdb_service_sha256 — the file's digest as the last probe read it.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: the hex digest (borrowed), or NULL before the first probe or
 *         when the file could not be read.
 */
const char *cdb_service_sha256(cdb_service *service, cdb_which which);

/*
 * cdb_service_probing — whether the size and digest are being read now.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true while they are.
 */
bool cdb_service_probing(cdb_service *service, cdb_which which);

/*
 * cdb_service_peers — the processes holding the database open, as the
 * last peer scan found them (cdb_peers_read).
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *   count   — receives how many
 *
 * Output: the array (borrowed; NULL before the first scan or when empty).
 */
const cdb_peer *cdb_service_peers(cdb_service *service, cdb_which which, size_t *count);

/*
 * cdb_service_scanned — whether a peer scan has landed, so that an empty
 * list means nobody rather than not known yet.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true once one has, for the file it is now.
 */
bool cdb_service_scanned(cdb_service *service, cdb_which which);

/*
 * cdb_service_scan_peers — scan for the processes holding the database
 * open, on a worker (the scan walks every process's descriptors);
 * state_changed when the list lands.  Ignored while a scan is running.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 */
void cdb_service_scan_peers(cdb_service *service, cdb_which which);

/*
 * cdb_service_busy — whether a pass over a database is running, so that no
 * restore, and no other file, can take its place now.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true while a check, probe, backup or restore of it is.
 */
bool cdb_service_busy(cdb_service *service, cdb_which which);

/*
 * cdb_service_probe — read the file's size and digest again on a worker
 * (the window opening, or a check); state_changed when
 * they land.  A probe already running is left to finish; a newer one
 * outdates it.  For the Vault database it is the whole check
 * (cdb_service_check_now), so that the verdict is never about contents
 * other than the digest's.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 */
void cdb_service_probe(cdb_service *service, cdb_which which);

/*
 * cdb_service_check_now — Check Now: the integrity check on a worker, then
 * the probe.  Ignored while a check is running.  Its verdict lands in
 * the health, and reaches the problem hook when anything is wrong.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 */
void cdb_service_check_now(cdb_service *service, cdb_which which);

/*
 * cdb_service_backup_now — Back Up Now: one backup pass of each database, on
 * workers, regardless of the schedule; a failure reaches the problem hook.
 * Ignored for a database whose pass is running; refused, through the problem hook,
 * when there is no usable backup folder.
 *
 * Inputs:
 *   service — the service
 */
void cdb_service_backup_now(cdb_service *service);

/*
 * cdb_service_restore — Restore from Backup: close the main connection,
 * run cdb_restore on a worker, then open the database again (the
 * restored copy, or the untouched file when the restore was refused or
 * failed) and check it.  A failure reaches the problem hook.  While it runs the database is
 * closed: cdb_service_db is NULL, and no backup, check or probe starts.
 * Refused, through the problem hook, while a check, probe or backup pass is
 * running (each has the file open).
 *
 * For the Vault database: vault_file_restore on a worker, then a check.
 * The shared database stays open throughout.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *   backup  — the file to restore (copied)
 *
 * Output: true when the restore started, false when it was refused.
 */
bool cdb_service_restore(cdb_service *service, cdb_which which, const char *backup);

/*
 * cdb_service_restore_files — put an archive of the apps' files back
 * (app_files_restore) on a worker.  A failure reaches the problem hook.
 *
 * Inputs:
 *   service — the service
 *   archive — the archive (copied)
 */
void cdb_service_restore_files(cdb_service *service, const char *archive);

/*
 * cdb_service_restoring — whether a restore is running now.
 *
 * Inputs:
 *   service — the service
 *   which   — the database
 *
 * Output: true while one is.
 */
bool cdb_service_restoring(cdb_service *service, cdb_which which);

#endif /* CDB_SERVICE_H */
