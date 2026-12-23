/* ===========================================================================
 * cdb.h — the database facts and passes, as plain C
 *
 * Everything Hermit OS Database Manager knows or does to the shared file, with no
 * threads and no AppKit, so a test can call it directly: adopting or
 * creating the file, what it holds, its size and fingerprint, the
 * integrity check, one backup pass, the backup policy, and the words
 * the window puts to a moment and a verdict.
 *
 * It looks after two files: the shared database, and the Vault database, a
 * KeePass file the user points it at.  What they have in common is here
 * and takes a cdb_which; what only a KeePass file needs is vault_file.h.
 *
 * The file itself — its schema, location, connections, the copy and its
 * verification — is the shared module's (shared_db.h, compiled in from
 * ../../lib/shared_data); this is the daemon's use of it.  Nothing here writes
 * the database except the policy setters and the backup pass (which
 * records its outcome in shared_settings, as the module does).
 *
 * Strings returned here are malloc'd and freed with free().  Every
 * function is safe on any thread with a connection of that thread's own.
 * =========================================================================== */

#ifndef CDB_H
#define CDB_H

#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

#include "shared_db.h"

/* Which database a fact or a pass is about. */
typedef enum {
    cdb_shared = 0,                  /* Notes, Tasks and Browser's, SQLite  */
    cdb_vault,                       /* Vault's, a KeePass file             */
    cdb_which_count
} cdb_which;

/* ── Opening ─────────────────────────────────────────────────────────────── */

/* Whether cdb_open found the file or made it. */
typedef enum {
    cdb_open_adopted = 0,            /* a shared database was already there */
    cdb_open_created                 /* none was: a complete one was created */
} cdb_open_kind;

/*
 * cdb_open — the daemon's main connection: adopt the shared database at
 * `path` when one exists, create it there when none does.  The module
 * does the creating (shared_db_open: atomically, complete, stamped) and
 * refuses anything that is not a shared database untouched.
 *
 * Inputs:
 *   path — the database file (shared_db_path's answer)
 *   kind — optional; receives whether the file was adopted or created
 *   err  — optional; receives the reason on failure
 *
 * Output: the open connection (shared_db_close it), or NULL.
 */
shared_db *cdb_open(const char *path, cdb_open_kind *kind, char **err);

/* ── What the file holds ─────────────────────────────────────────────────── */

/* The counts the plate's Data line shows. */
typedef struct {
    int64_t notes;                   /* notes not in the Trash              */
    int64_t tasks;                   /* tasks not tombstoned                */
    int64_t tags;                    /* tags (a tag exists while a note or a
                                        live task carries it)              */
} cdb_totals;

/*
 * cdb_totals_read — count the live notes, tasks and tags in one snapshot.
 *
 * Inputs:
 *   db  — an open connection
 *   out — receives the counts (zeroed on failure)
 *   err — optional; receives the reason on failure
 *
 * Output: 0 on success, -1 when the query failed.
 */
int cdb_totals_read(shared_db *db, cdb_totals *out, char **err);

/*
 * cdb_file_size — how much room the database file takes on disk (free
 * pages included: the question is the file's size, not the data's).
 *
 * Inputs:
 *   path — the file
 *
 * Output: its size in bytes, or -1 when it cannot be read.
 */
int64_t cdb_file_size(const char *path);

/*
 * cdb_file_sha256 — hex SHA-256 of the file as it stands, read in chunks
 * so a large database is never held in memory twice.  Never stored: a
 * live database changes with the next edit, so the digest is a
 * fingerprint of this moment, comparable with `shasum -a 256` or a backup.
 *
 * Inputs:
 *   path — the file
 *
 * Output: the 64-character hex digest, or NULL when it cannot be read.
 */
char *cdb_file_sha256(const char *path);

/* ── The integrity check ─────────────────────────────────────────────────── */

/*
 * The outcome of one check.  `ok` is what a caller acts on; `ran` tells
 * "the checks found problems" from "the checks could not be run", which
 * are different sentences to put in front of a user.  `detail` is NULL
 * when there is nothing to say; `when` is 0 before any check.
 */
typedef struct {
    bool     sealed;                 /* the contents are encrypted: a pass
                                        vouches for the structure alone    */
    bool     ok;                     /* the checks ran AND passed           */
    bool     ran;                    /* the checks executed                 */
    int64_t  when;                   /* unix time of the pass, 0 = never    */
    char    *detail;                 /* the findings, or why it did not run */
    int64_t  proved_at;              /* sealed: when Vault, which has the key,
                                        found these very contents sound; 0:
                                        it has not                          */
    int64_t  outdated_at;            /* sealed, proved_at 0: when it last did
                                        for this file, since changed; or 0  */
} cdb_health;

/*
 * cdb_health_check_file — the check over a read-only connection of its
 * own (shared_db_check_file: integrity_check, foreign_key_check, the
 * stamps, WAL, the cross-table invariants), which writes nothing — a
 * verdict stamped into the file would make the check change the file it
 * measured, and the digest beside it move.
 *
 * Inputs:
 *   path — the database file
 *   out  — receives the verdict, its previous detail freed; `when` is now
 */
void cdb_health_check_file(const char *path, cdb_health *out);

/*
 * cdb_health_clear — free a verdict's detail and reset it to "never".
 *
 * Inputs:
 *   health — the verdict
 */
void cdb_health_clear(cdb_health *health);

/*
 * cdb_health_words — the plate's health line and its tooltip.  Three
 * failures are three sentences on purpose: "Problems found" and "Check
 * did not complete" send someone looking for different things.
 *
 * Inputs:
 *   health   — the verdict, or NULL when no check has been made
 *   checking — a check is running now (shown over the previous verdict)
 *   now      — unix time to judge "today" against
 *   summary  — receives "Healthy — checked today @ 13:24"; for a sealed
 *              file "Contents verified — today @ 13:24" when Vault proved
 *              them, "Structure intact — changed since verified" when it
 *              proved earlier ones, else "Structure intact — checked …";
 *              "Problems found — …", "Check did
 *              not complete — …", "Checking…" or "Not checked"
 *   detail   — receives the tooltip: the findings when there are any,
 *              else what the verdict means
 *
 * Output: 1 for a check that ran and passed (a green light), -1 for one
 *         that failed or could not run (red), 0 otherwise (no light).
 */
int cdb_health_words(const cdb_health *health, bool checking, int64_t now,
                     char **summary, char **detail);

/* ── Backups ─────────────────────────────────────────────────────────────── */

/* What one backup pass did. */
typedef enum {
    cdb_backup_none = 0,             /* the poll: nothing was due           */
    cdb_backup_made,                 /* a verified copy, old ones pruned    */
    cdb_backup_made_with_problem,    /* a verified copy whose pruning failed */
    cdb_backup_failed                /* no copy                             */
} cdb_backup_result;

/*
 * cdb_backup_run — one backup pass on a connection of its own (a
 * connection never crosses threads): the module's copy for Back Up Now,
 * or its due-check-and-claim for the poll, which backs up only when the
 * policy in the file says one is due and no other process holds the claim.
 *
 * Two things go with it.  A backup of the shared database is followed by an
 * archive of the apps' own small files (Notes' and Tasks' settings,
 * Browser's open tabs, downloads list and plugins), as many kept.  A pass
 * over the Vault database, one due or not, brings its fixed-name copy up to
 * date (vault_copy_update) unless automatic backups are off.
 *
 * Inputs:
 *   which    — the database to back up
 *   path     — the shared database file, which holds the policy
 *   vault    — the Vault database file (unused for cdb_shared)
 *   periodic — the poll (shared_db_backup_if_due) rather than Back Up Now
 *   message  — receives the one-line outcome to show; NULL when there is
 *              nothing to say (a poll that found nothing due, or a Vault
 *              database the same as its newest backup)
 *
 * Output: what happened.
 */
cdb_backup_result cdb_backup_run(cdb_which which, const char *path, const char *vault,
                                 bool periodic, char **message);

/*
 * cdb_other_holders — which processes besides this one have the shared
 * database open.
 *
 * Inputs:
 *   path — the database
 *
 * Output: their names, "" for none; NULL when that cannot be told.
 */
char *cdb_other_holders(const char *path);

/* What a file chosen for a restore is a backup of. */
typedef enum {
    cdb_kind_none,                   /* nothing this app backs up           */
    cdb_kind_shared,
    cdb_kind_vault,
    cdb_kind_files                   /* the apps' files (app_files.h)       */
} cdb_backup_kind;

/*
 * cdb_kind_of_backup — tell by its first bytes, whatever folder it is in
 * (an archive also by its name).
 *
 * Inputs:
 *   path — the file
 *
 * Output: the kind; cdb_kind_none also when it cannot be read.
 */
cdb_backup_kind cdb_kind_of_backup(const char *path);

/*
 * cdb_restore — make `backup` the database at `path`: the module's
 * restore (shared_db_restore: the backup checked and copied, the live
 * file backed up, the backup settings carried over, the live file and its
 * sidecars moved into a pre-restore folder beside it, the copy put in its
 * place), refused — before anything is done, and again at the last
 * moment — when any process, this one included, has the file open
 * (cdb_peers_read), naming who.  Every
 * connection of this process to `path` must be closed first.  Slow (it
 * copies and checks the whole file twice): call it on a worker.
 *
 * Inputs:
 *   path    — the database file
 *   backup  — the file to restore: a backup, or a file a restore moved aside
 *   message — receives the one-line outcome to show
 *
 * Output: 0 when `path` is the restored copy, -1 when it is not.
 */
int cdb_restore(const char *path, const char *backup, char **message);

/*
 * cdb_restore_guard — a restore's question (shared_db_restore_guard): does
 * any process have the database open, or, for the Vault database, is a
 * KeePass app running at all?  Such an app holds an unlocked copy in
 * memory with the file closed, and would write it over the restored one.
 *
 * Inputs:
 *   path — the database file
 *   ctx  — the cdb_which, by address
 *   err  — receives who has it open, or why that cannot be told
 *
 * Output: 0 when nobody does, -1 otherwise.
 */
int cdb_restore_guard(const char *path, void *ctx, char **err);

/*
 * cdb_policy_value — one integer of the backup policy both databases share, as the module applies it
 * (shared_backup_policy_get: the stored value or its default, held to its
 * range), so the window shows exactly what the backups obey.
 *
 * Inputs:
 *   db  — an open connection
 *   key — SHARED_SETTING_BACKUP_ENABLED, _INTERVAL_MIN or _KEEP
 *
 * Output: the value (the module's default when it cannot be read).
 */
int64_t cdb_policy_value(shared_db *db, const char *key);

/*
 * cdb_backup_time — a moment a database's own backup passes recorded.
 *
 * Inputs:
 *   db    — an open connection
 *   which — the database
 *   key   — SHARED_SETTING_BACKUP_LAST_AT, _SAME_AT or _CLAIM_AT
 *
 * Output: unix seconds, 0 when there is none.
 */
int64_t cdb_backup_time(shared_db *db, cdb_which which, const char *key);

/*
 * cdb_policy_store — write one backup-policy integer to shared_settings,
 * where the backups read it.
 *
 * Inputs:
 *   db    — an open read-write connection
 *   key   — SHARED_SETTING_BACKUP_ENABLED, _INTERVAL_MIN or _KEEP
 *   value — the new value
 *   err   — optional; receives the reason on failure
 *
 * Output: 0 on success, -1 on failure.
 */
int cdb_policy_store(shared_db *db, const char *key, int64_t value, char **err);

/*
 * cdb_cadence_words — how often automatic backups are made, in the largest
 * unit that divides the interval evenly.  A schedule of whole days has a
 * time of day too: the last pass's, as the interval counts from there.
 *
 * Inputs:
 *   interval_min — SHARED_SETTING_BACKUP_INTERVAL_MIN's value, in minutes
 *   last         — unix time of the last pass; 0 when there was none
 *
 * Output: "Backs up once every day @ 13:24", "Backs up once every 90
 *         minutes" and the like; for 0 minutes, that only Back Up Now makes
 *         one (free it).
 */
char *cdb_cadence_words(int64_t interval_min, int64_t last);

/*
 * cdb_last_backup_words — when the last backup was made, whether the file
 * has been found unchanged since, and why the last pass failed.  A Vault
 * database chosen again may match a backup made before it was forgotten:
 * "Already backed up; unchanged as of …".
 *
 * Inputs:
 *   db    — an open connection
 *   which — the database
 *   now   — the current unix time
 *
 * Output: "Last backup today @ 13:24" and the like, one or two lines (free it).
 */
char *cdb_last_backup_words(shared_db *db, cdb_which which, int64_t now);

/*
 * cdb_path_inside — is `dir` the folder `other`, or inside it?  The test
 * behind the backup folder's warning: the default backups folder is
 * INSIDE the database's folder, so losing that folder loses both.
 * Lexical ("." and ".." resolved, repeated and trailing slashes dropped),
 * no symlinks followed.
 *
 * Inputs:
 *   dir, other — two absolute folder paths
 *
 * Output: true when losing `other` loses `dir`.
 */
bool cdb_path_inside(const char *dir, const char *other);

/* ── Who has the file open, and what a crash leaves ──────────────────────── */

/* One process with a database: the file (or its -wal / -shm) open, or a
 * KeePass app running, which may have the Vault database unlocked.        */
typedef struct {
    pid_t pid;
    bool  holds;                     /* it has the file open                */
    char  name[64];                  /* the process name (proc_name)        */
} cdb_peer;

/*
 * cdb_peers_read — every process of this user with the database file, or
 * its -wal or -shm, open, by scanning their file descriptors (libproc).
 * This process is included when it holds a connection.  Other users'
 * processes cannot be seen and are not listed.  A connection does not
 * outlive its process — macOS closes the files and releases the locks of
 * one that crashed — so this list is the whole truth about who is
 * connected now.
 *
 * A KeePass app reads its file, closes it and keeps the unlocked copy in
 * memory, so for the Vault database the KeePass apps that are running are
 * listed too, with `holds` false: whether one has THIS file unlocked
 * cannot be seen from outside.
 *
 * Inputs:
 *   which — the database
 *   path  — the database file
 *   out   — receives a malloc'd array (free it), NULL when empty
 *   count — receives how many
 *
 * Output: 0 on success, -1 when the processes could not be listed.
 */
int cdb_peers_read(cdb_which which, const char *path, cdb_peer **out, size_t *count);

/*
 * cdb_peers_list — that list as the window shows it, those with the file
 * open and the KeePass apps that are running alike.
 *
 * Inputs:
 *   peers, count — cdb_peers_read's answer
 *
 * Output: a bulleted line each, "• Notes (pid 812)", this process as "This
 *         app"; "None" when there are none.  Free it.
 */
char *cdb_peers_list(const cdb_peer *peers, size_t count);

/* What a crashed or interrupted process can leave behind. */
typedef struct {
    int64_t wal_bytes;               /* the -wal file's size, 0 when none   */
    int64_t claim_at;                /* the backup claim's time, 0 for none */
    bool    claim_live;              /* ... and younger than the lease      */
    int     unfinished_backups;      /* .in-progress-* folders left in the
                                        backup folder                      */
} cdb_leftovers;

/*
 * cdb_leftovers_read — what is left behind: write-ahead-log content not
 * yet folded into the file (harmless: the next writer folds it in), a
 * backup claim (a pass that never finished keeps it until the lease
 * expires), and unfinished backup folders (swept once an hour old).
 *
 * Inputs:
 *   db    — an open connection (for the claim)
 *   which — the database (a KeePass file has no write-ahead log)
 *   path  — the database file
 *   now   — the current unix time (passed in so it can be tested)
 *   out   — receives the findings
 */
void cdb_leftovers_read(shared_db *db, cdb_which which, const char *path, int64_t now,
                        cdb_leftovers *out);

/*
 * cdb_leftovers_words — the leftovers as the window says them, one line
 * each; a claim held by this process's own running pass is not a
 * leftover.
 *
 * Inputs:
 *   left       — the findings
 *   backing_up — this process has a backup pass running now
 *   now        — the current unix time
 *
 * Output: the text (free it); "" when there is nothing.
 */
char *cdb_leftovers_words(const cdb_leftovers *left, bool backing_up, int64_t now);

/* ── Words ───────────────────────────────────────────────────────────────── */

/*
 * cdb_words — printf into a new string.
 *
 * Inputs:
 *   fmt — the format and its arguments
 *
 * Output: the string, or NULL when memory runs out.
 */
char *cdb_words(const char *fmt, ...) __attribute__((format(printf, 1, 2)));

/*
 * cdb_take_message — move a message into the caller's slot, or free it when
 * the caller did not ask for one.
 *
 * Inputs:
 *   slot    — the caller's optional out-param
 *   message — the malloc'd message, or NULL
 */
void cdb_take_message(char **slot, char *message);

/*
 * cdb_stamp — a moment in as few words as carry it: "today @ 13:24" on the
 * same local day, otherwise "Sep 8th @ 09:02".
 *
 * Inputs:
 *   when — unix time of the moment
 *   now  — unix time to judge "today" against (passed in so it can be tested)
 *
 * Output: the text; "an unknown time" when `when` cannot be shown.
 */
char *cdb_stamp(int64_t when, int64_t now);

#endif /* CDB_H */
