/* ===========================================================================
 * shared_db.h — the one SQLite file Notes, Tasks and Browser share (public API)
 *
 * Plain C11 + SQLite.  This module is the ONLY place that
 *   - holds the schema (every table, index, view and trigger of the apps,
 *     schema version SHARED_DB_SCHEMA_VERSION);
 *   - stamps a new file (PRAGMA application_id = SHARED_DB_APPLICATION_ID,
 *     PRAGMA user_version = SHARED_DB_SCHEMA_VERSION) and REFUSES, untouched,
 *     any other file that does not carry both stamps — an old tasks.db or
 *     notes.db can never be opened by mistake;
 *   - opens connections the one way the file is meant to be used: WAL,
 *     busy timeout, synchronous NORMAL, foreign keys ON, local disk only,
 *     never inside a cloud-synced folder;
 *   - resolves where the file lives ($HERMIT_SHARED_DB, else the pointer
 *     file "location", else the default path);
 *   - creates a missing file atomically (built complete under a temporary
 *     name, then linked into place);
 *   - says which app's data changed (change_rev, shared_db_rev);
 *   - backs the file up (VACUUM INTO + verify + retention) and checks it;
 *   - defines the values and SQL fragments both apps must agree on
 *     (status codes, the "needs a pull" predicate, backup policy).
 *
 * It NEVER deletes or truncates the database or its -wal / -shm sidecars,
 * and never VACUUMs in place.  It renames them only in shared_db_restore,
 * which moves them into a folder beside the file and keeps them there.
 *
 * Conventions used by every function below:
 *   - Functions returning int return 0 on success and -1 on failure unless
 *     their comment says otherwise.  Functions returning a pointer return
 *     NULL on failure.
 *   - `err` is an optional out-parameter (may be NULL).  On failure *err
 *     receives a malloc'd, human-readable message the caller free()s; on
 *     success *err is left untouched.
 *   - Every string returned to the caller is malloc'd; free it with free().
 *   - A shared_db connection belongs to ONE thread: open one per thread,
 *     never share one across threads (the handle is opened NOMUTEX).
 * =========================================================================== */

#ifndef SHARED_DB_H
#define SHARED_DB_H

#include <sqlite3.h>
#include <stddef.h>
#include <stdint.h>
#include <time.h>

/* ------------------------------------------------------------------------ */
/* The file's identity                                                       */
/* ------------------------------------------------------------------------ */

/* PRAGMA application_id: the ASCII bytes "CAMB".                            */
#define SHARED_DB_APPLICATION_ID 0x43414D42

/* PRAGMA user_version of the schema this build creates and opens.  A change
 * to the schema is a migration in shared_db.c: a read-write open
 * (shared_db_open, shared_db_open_existing) makes a verified backup, then
 * brings a file at an older version up to this one in place, in one
 * transaction; a read-only open refuses it.  200: one set of tags for
 * Notes and Tasks; no lists, no folders (from 100: they became tags).
 * 201: a task may carry no tag (it is listed under All Tasks alone); the
 * trigger that kept a live task's last tag is dropped.  202: a task records
 * when it was created (tasks.created_at; 0 = unknown).  203: a note owns
 * the files attached to it (note_file); they go with the note (since
 * Notes' BNBF version 9 its pictures are such rows too).  204: a
 * cached calendar event lists its attendees (gcal_event.attendees), and a
 * note may be bound to the event it was taken for (gcal_note).  205: the
 * apps read the macOS Calendar: no Google event cache (gcal_calendar,
 * gcal_event gone), Tasks' bindings are cal_task, Notes' are cal_note,
 * keyed by EventKit's event id and occurrence.  206: a recurring task is
 * never Done — completing it logs the iteration (task_completion) and
 * moves its due date to the next one; the reset lead and the next-
 * occurrence stamp go (tasks.recur_lead, tasks.recur_next), and every
 * recurring task carries the tag SHARED_DB_RECUR_TAG_NAME, kept by
 * triggers.  207: a schedule is a count of days, weeks, months or years
 * (recur_unit renumbered without minutes and hours) from the due date,
 * every occurrence due at SHARED_DB_TASK_RECUR_DUE_TIME; the schedule's
 * own start date and time of day go (tasks.recur_start, tasks.recur_time).
 * 208: the Browser app keeps its bookmarks (browser_bookmark), its history
 * (browser_history, one row per URL) and its per-site choices
 * (browser_site) here, under a third change_rev row, SHARED_DB_REV_BROWSER.
 * 209: Browser's form autofill: saved addresses (browser_address) and
 * payment cards (browser_card: holder, last four digits and expiry; the
 * number itself is in the macOS Keychain, never here).
 * 210: Browser's bookmarks become a tree: a folder is a bookmark row with
 * no URL, and every row names its parent (parent_id; NULL = the top level)
 * in place of the old folder-path text, so a folder exists in its own
 * right, empty or not, and is renamed or moved as one row.
 * 211: a site's permissions in Browser (browser_site.camera, microphone,
 * screen and popups: SHARED_DB_SITE_*), each 0 for the default its
 * Settings give every site.
 * 212: the pomodoros worked on a task (task_pomodoro), logged by the
 * Pomodoro app and shown by Tasks. */
#define SHARED_DB_SCHEMA_VERSION 212

/* A browser_site permission column's values (since 211).                  */
#define SHARED_DB_SITE_DEFAULT 0   /* what Settings set for every site     */
#define SHARED_DB_SITE_ASK     1
#define SHARED_DB_SITE_ALLOW   2
#define SHARED_DB_SITE_DENY    3

/* How long a connection waits for another writer before SQLITE_BUSY.       */
#define SHARED_DB_BUSY_TIMEOUT_MS 5000

/* ------------------------------------------------------------------------ */
/* Where the file lives                                                      */
/* ------------------------------------------------------------------------ */

/* Environment variable naming the database file (absolute path).  Every
 * development build, run and test sets it to a path under its repo's dev/. */
#define SHARED_DB_ENV_VAR "HERMIT_SHARED_DB"

/* The per-user directory, relative to the home directory (getpwuid).       */
#define SHARED_DB_DIR_RELATIVE "Library/Application Support/Hermit OS"

/* The database's file name inside that directory (the default location).  */
#define SHARED_DB_FILE_NAME "shared_data.db"

/* The one-line pointer file inside that directory: an absolute path that
 * "Open Database File… / Set as Default" writes, so both apps follow it.   */
#define SHARED_DB_POINTER_NAME "location"

/* The folder inside that directory for what exists only while an app runs:
 * locks and sockets.  Nothing in it is worth a backup.                    */
#define SHARED_DB_RUN_DIR_NAME "run"

/* The default backup directory's name inside that directory.               */
#define SHARED_DB_BACKUP_DIR_NAME "backups"

/* Backup file names: SHARED_DB_BACKUP_PREFIX "YYYYMMDD-HHMMSS" "Z" ".db"
 * (the time in UTC, so names never repeat or go backwards across a
 * daylight-saving change), or with "_NN" (01..99) before ".db" when that
 * second is already taken.  Names sort chronologically; retention sorts by
 * name and only ever touches names of exactly this shape.                  */
#define SHARED_DB_BACKUP_PREFIX "shared_data-"
/* The same for the backup made before a migration: a series of its own, so
 * ordinary backups never push it out.  Each keeps SHARED_SETTING_BACKUP_KEEP. */
#define SHARED_DB_MIGRATION_BACKUP_PREFIX "shared_data-before-update-"

/* A backup in progress is built inside a private directory in the backup
 * directory named SHARED_DB_BACKUP_TMP_PREFIX + 6 mkdtemp characters, and
 * only then linked to its final name.  A directory of exactly that shape
 * older than SHARED_DB_TMP_STALE_SEC is a crashed run's leftover and is
 * removed at the start of the next backup.                                 */
#define SHARED_DB_BACKUP_TMP_PREFIX ".in-progress-"

/* A new database file is built under the hidden name "." <file name>
 * SHARED_DB_CREATE_TMP_INFIX + 6 mkstemp characters beside it, then linked
 * into place.  A file of exactly that shape (or its -wal / -shm / -journal)
 * older than SHARED_DB_TMP_STALE_SEC is a crashed creation's leftover and
 * is removed by the next creation in that directory.                       */
#define SHARED_DB_CREATE_TMP_INFIX ".new-"

/* Age, in seconds, after which a temporary leftover of either shape above
 * belongs to a crashed run (no live run takes anywhere near this long).    */
#define SHARED_DB_TMP_STALE_SEC 3600

/* ------------------------------------------------------------------------ */
/* Column defaults and fixed values the apps share (one definition each)     */
/* ------------------------------------------------------------------------ */

/* Turn a numeric macro into its digits inside an SQL string literal, e.g.
 * "status = " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE).                   */
#define SHARED_DB_STR_(x) #x
#define SHARED_DB_STR(x)  SHARED_DB_STR_(x)

/* tasks.status.  Notes' "done" is status = DONE; every other value is "not
 * done" to Notes.  (Plain integer literals: SHARED_DB_STR uses them.)      */
#define SHARED_DB_TASK_STATUS_NEW         0
#define SHARED_DB_TASK_STATUS_IN_PROGRESS 1
#define SHARED_DB_TASK_STATUS_DONE        2

/* SET fragment over `tasks` (unqualified columns): un-strike a task the way
 * Notes does — Done becomes In Progress, New and In Progress stay as they
 * are (Notes never pushes New / In Progress).                              */
#define SHARED_DB_SQL_UNTICK_STATUS \
    "status = CASE WHEN status = " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE) \
    " THEN " SHARED_DB_STR(SHARED_DB_TASK_STATUS_IN_PROGRESS) \
    " ELSE status END"

/* WHERE fragment, the ONE definition of "this note_task row needs a pull":
 * the linked task changed since the note line last agreed with it (title,
 * done-ness, due) or someone else tombstoned it, and Notes did not tombstone
 * it itself.  Aliases: `nt` = note_task, `t` = tasks joined on
 * t.id = nt.task_id.                                                        */
#define SHARED_DB_SQL_ACTION_PENDING \
    "(nt.seen_deleted = 0 AND (t.deleted = 1 OR t.title <> nt.seen_title" \
    " OR (t.status = " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE) ")" \
    " <> (nt.seen_done <> 0) OR t.due <> nt.seen_due))"

/* WHERE fragment over `tasks` (unqualified columns): the ONE definition of
 * "tombstone a task with its live subtasks", for
 *   UPDATE tasks SET deleted = 1, updated_at = <now>
 *    WHERE SHARED_DB_SQL_TOMBSTONE_WHERE("?2")
 * `id` is a string literal naming the task id in the statement: a bound
 * parameter ("?2", ":task_id") or, in the note_task_tombstone trigger,
 * "OLD.task_id".  Already-deleted subtasks keep their own updated_at, so an
 * undo can tell those tombstoned with the parent (same updated_at) apart. */
#define SHARED_DB_SQL_TOMBSTONE_WHERE(id) \
    "(id = " id " OR parent_id = " id ") AND deleted = 0"

/* notes.title of a note whose text gives no title (the column default).   */
#define SHARED_DB_NOTE_DEFAULT_TITLE "New Note"

/* The time of day every occurrence of a recurring task is due, minutes
 * past local midnight (08:00): the due_time Tasks writes with a recurring
 * task's due date, and what the step to 207 gives the tasks already
 * recurring.  A schedule has no date or time of its own — it is a count of
 * days, weeks, months or years from the due date, which is always the next
 * iteration (tasks/src/recur.h).                                            */
#define SHARED_DB_TASK_RECUR_DUE_TIME 480

/* tasks.due_time: the time of day a due date means, minutes past local
 * midnight (17:00).                                                         */
#define SHARED_DB_TASK_DUE_TIME_DEFAULT 1020

/* tasks.scheduled_duration: a day-planner session's length in minutes.    */
#define SHARED_DB_TASK_SCHEDULED_DURATION_DEFAULT 60

/* The tag every Notes-born task carries (trigger note_task_action_tag),
 * with the emoji it gets when the tag is new.                              */
#define SHARED_DB_ACTION_LIST_NAME  "Action Items"
#define SHARED_DB_ACTION_LIST_EMOJI "\xe2\x9d\x97"   /* U+2757 */

/* The tag every recurring task carries while it recurs (the tasks_recur_tag
 * triggers: given when recur_interval becomes nonzero, taken off when it
 * goes back to 0), with the emoji it gets when the tag is new.             */
#define SHARED_DB_RECUR_TAG_NAME  "Recurring"
#define SHARED_DB_RECUR_TAG_EMOJI "\xf0\x9f\x94\x84"   /* U+1F504 */


/* WHERE fragment over `notes` (unqualified columns): the note is visible in
 * normal, non-Trash views.  The action_items view is built from it.         */
#define SHARED_DB_NOTE_VISIBLE_SQL "trashed = 0"

/* How often, in seconds, each app polls shared_db_changed on its main
 * connection (and then shared_db_rev to see which data changed).          */
#define SHARED_DB_POLL_SECONDS 1.0

/* ------------------------------------------------------------------------ */
/* Change revisions: which app's data changed                                */
/* ------------------------------------------------------------------------ */

/* Rows of the change_rev table.  Triggers add 1 to "tasks" on every
 * INSERT / UPDATE / DELETE of tasks, attachments, note_task, task_tags and
 * task_completion, to "notes" on every row change of notes and note_tags,
 * to BOTH on a change to tags (both apps show them), and to "browser" on
 * every row change of browser_bookmark, browser_history and browser_site
 * (the Browser app alone reads those) — whoever writes (an app, the
 * skill, the sqlite3 shell).                                               */
#define SHARED_DB_REV_TASKS   "tasks"
#define SHARED_DB_REV_NOTES   "notes"
#define SHARED_DB_REV_BROWSER "browser"

/* ------------------------------------------------------------------------ */
/* shared_settings keys (the backup policy both apps obey)                   */
/* ------------------------------------------------------------------------ */

/* "1" / "0": run periodic backups.  Default SHARED_BACKUP_ENABLED_DEFAULT. */
#define SHARED_SETTING_BACKUP_ENABLED      "backup_enabled"
/* Absolute destination directory; unset or "" = the default: "backups" in
 * the directory of the open database file (shared_db_backup_dir).         */
#define SHARED_SETTING_BACKUP_DIR          "backup_dir"
/* Minutes between periodic backups; 0 = only on explicit request.  Held to
 * 0..SHARED_BACKUP_INTERVAL_MIN_MAX.                                       */
#define SHARED_SETTING_BACKUP_INTERVAL_MIN "backup_interval_min"
/* How many backup files to retain (held to KEEP_MIN..KEEP_MAX).           */
#define SHARED_SETTING_BACKUP_KEEP         "backup_keep"
/* Unix seconds of the last SUCCESSFUL backup (written here only).         */
#define SHARED_SETTING_BACKUP_LAST_AT      "backup_last_at"
/* Unix seconds at which an app claimed the due periodic backup (a lease:
 * another app skips the due backup while the claim is younger than
 * SHARED_BACKUP_CLAIM_LEASE_SEC).  Removed when that backup succeeds; a
 * failed or crashed run leaves it, so the next try waits out the lease.   */
#define SHARED_SETTING_BACKUP_CLAIM_AT     "backup_claim_at"
/* Message of the last failed backup; removed by a successful one.         */
#define SHARED_SETTING_BACKUP_LAST_ERROR   "backup_last_error"
/* Unix seconds a periodic pass last found the content identical to its
 * newest backup and made no copy (shared_backup_series' copy).            */
#define SHARED_SETTING_BACKUP_SAME_AT      "backup_same_at"

/* The Vault database Hermit OS Database Manager looks after: a KeePass file
 * of its own, never part of this one.  Its absolute path; unset = none.   */
#define SHARED_SETTING_VAULT_PATH          "vault_path"
/* It is backed up with the shared database, under the one policy above.
 * What its passes record (SHARED_SETTING_BACKUP_LAST_AT, _SAME_AT,
 * _CLAIM_AT, _LAST_ERROR) is its own, after this prefix.                  */
#define SHARED_VAULT_KEY_PREFIX            "vault_"
/* What Vault proved about its database's contents (lib/vault_proof).      */
#define SHARED_SETTING_VAULT_PROOFS "vault_proofs"
/* SHA-256 of the fixed-name copy of the Vault database last put in the
 * backup folder (apps/hermit_db, vault_file.h).                           */
#define SHARED_SETTING_VAULT_COPY   "vault_copy_sha256"
/* Audit's System Baseline, signed, and the Secure Enclave's
 * wrapped form of the key it was signed with, of use on this Mac alone
 * (apps/audit, baseline.h, approver.h).                                   */
#define SHARED_SETTING_AUDIT_BASELINE "audit_baseline"
#define SHARED_SETTING_AUDIT_KEY      "audit_key"
/* The findings of a security audit the user made an exception of, not signed
 * (apps/audit, security_audit.h).                                         */
#define SHARED_SETTING_AUDIT_EXCEPTIONS "audit_exceptions"
/* What the last audit found, for the next to miss none of it, not signed
 * (apps/audit, audit_memory.h).                                           */
#define SHARED_SETTING_AUDIT_MEMORY   "audit_memory"

#define SHARED_BACKUP_ENABLED_DEFAULT      1
#define SHARED_BACKUP_INTERVAL_MIN_DEFAULT 1440    /* daily                */
#define SHARED_BACKUP_INTERVAL_MIN_MAX     10080   /* one week             */
#define SHARED_BACKUP_INTERVAL_MIN_STEP    15      /* the settings stepper */
#define SHARED_BACKUP_KEEP_DEFAULT          2
#define SHARED_BACKUP_KEEP_MIN             1
#define SHARED_BACKUP_KEEP_MAX             500
#define SHARED_BACKUP_CLAIM_LEASE_SEC      600     /* ten minutes          */

/* Minutes between each app's calls of shared_db_backup_if_due.            */
#define SHARED_BACKUP_POLL_MIN             1

/* ------------------------------------------------------------------------ */
/* Connections                                                               */
/* ------------------------------------------------------------------------ */

/* One open connection to the shared file (opaque).                          */
typedef struct shared_db shared_db;

/*
 * shared_db_path — resolve which file the apps use.
 *
 * Order: $HERMIT_SHARED_DB when set and non-empty (must be absolute);
 * else the path in the pointer file ~/Library/Application Support/Hermit OS/
 * location when that file exists (must hold one absolute path); else
 * ~/Library/Application Support/Hermit OS/shared_data.db, creating the
 * Hermit OS directory 0700 when missing.  Home comes from getpwuid, not $HOME.
 *
 * Inputs:
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd absolute path; NULL on failure (a relative env value, an
 *   unreadable or malformed pointer file, no home directory, mkdir failed).
 */
char *shared_db_path(char **err);

/*
 * shared_db_set_default_path — make `path` the file both apps open from now
 * on ("Set as Default"), by rewriting the pointer file atomically (a new
 * temporary file, fsync, rename over the old one).  It does not check what
 * `path` holds; open it with shared_db_open first.  Refused while
 * $HERMIT_SHARED_DB is set, so a sandboxed run never changes the per-user
 * default.
 *
 * Inputs:
 *   path — absolute path of the database file, or NULL to remove the
 *          pointer file and return to the default location.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (relative path, I/O error, sandboxed run).
 */
int shared_db_set_default_path(const char *path, char **err);

/*
 * shared_db_open — open a read-write connection to the shared file.
 *
 * Refuses a file that is not on a local filesystem (statfs MNT_LOCAL) or
 * that lives under a cloud-synced folder (~/Library/Mobile Documents,
 * ~/Library/CloudStorage, ~/Dropbox, ~/Google Drive).  A MISSING file is
 * created atomically: the whole schema and both stamps are built in a new
 * temporary file in the same directory, which is then link()ed to `path`
 * (on a volume without hard links, renamex_np with RENAME_EXCL; when
 * another process won that race, its file is opened instead) and the
 * temporary name removed — so a file at `path` is always complete.  The
 * same step removes stale leftovers of crashed creations
 * (SHARED_DB_CREATE_TMP_INFIX names older than SHARED_DB_TMP_STALE_SEC).  Hence
 * an existing file that is empty (0 bytes) or has no schema and no stamps
 * is never legitimate and is refused untouched, as is a missing file with
 * a non-empty -wal beside it.  A file stamped with the current version is
 * not written to.  Any other file is refused and left exactly as found.
 * Only an app's MAIN connection, opened at launch or by "Create New", may
 * use this call; every other connection (a worker thread, a background
 * job, a second handle) uses shared_db_open_existing, so a file moved
 * aside during a restore is never silently replaced by an empty one.
 * Then: busy timeout
 * SHARED_DB_BUSY_TIMEOUT_MS, journal_mode WAL (refused unless SQLite
 * reports "wal"), synchronous NORMAL, foreign_keys ON.
 *
 * Inputs:
 *   path — absolute path of the database file (see shared_db_path).
 *   err  — optional error out-param.
 *
 * Output:
 *   a new connection (close with shared_db_close); NULL on refusal or error.
 */
shared_db *shared_db_open(const char *path, char **err);

/*
 * shared_db_open_existing — open a read-write connection to a file that
 * already exists, for every connection other than an app's main one
 * (backup, sync, search, health and other worker threads).  Exactly as
 * shared_db_open except that it never creates a file: a missing file is
 * refused with a message saying so, and an unstamped or out-of-date file
 * is refused as by shared_db_open.
 *
 * Inputs:
 *   path — absolute path of an existing database file.
 *   err  — optional error out-param.
 *
 * Output:
 *   a new connection (close with shared_db_close); NULL on refusal or error.
 */
shared_db *shared_db_open_existing(const char *path, char **err);

/*
 * shared_db_open_readonly — open a read-only connection, for checkers and
 * tools that must not write.  Applies the same location and stamp checks
 * as shared_db_open but never creates or stamps a file; a missing or
 * unstamped file is refused.  The journal mode is not changed (a non-WAL
 * file is reported by shared_db_check).
 *
 * Inputs:
 *   path — absolute path of an existing database file.
 *   err  — optional error out-param.
 *
 * Output:
 *   a new read-only connection; NULL on refusal or error.
 */
shared_db *shared_db_open_readonly(const char *path, char **err);

/*
 * shared_db_close — close a connection and free it.  Any open transaction
 * is rolled back by SQLite.
 *
 * Inputs:
 *   db — connection, or NULL (ignored).
 *
 * Output:
 *   none.
 */
void shared_db_close(shared_db *db);

/*
 * shared_db_handle — the underlying SQLite handle, for the apps' own
 * queries.  Do not close it; do not change its PRAGMAs.
 *
 * Inputs:
 *   db — open connection.
 *
 * Output:
 *   the sqlite3 handle (owned by db).
 */
sqlite3 *shared_db_handle(shared_db *db);

/*
 * shared_db_file — the path this connection was opened with.
 *
 * Inputs:
 *   db — open connection.
 *
 * Output:
 *   the path (owned by db, valid until shared_db_close).
 */
const char *shared_db_file(shared_db *db);

/*
 * shared_db_changed — has ANOTHER connection (this process or another)
 * committed to the file since the last call on this connection (or since
 * it was opened)?  Compares PRAGMA data_version with the value last seen;
 * this connection's own commits do not count.  Cheap: poll it about once a
 * second and when the app becomes active.
 *
 * Inputs:
 *   db — open connection.
 *
 * Output:
 *   1 when changed, 0 when not, -1 when the PRAGMA failed.
 */
int shared_db_changed(shared_db *db);

/*
 * shared_db_poll — shared_db_changed and both change revisions read in ONE
 * read snapshot, so the three always agree (two separate autocommit reads
 * could straddle another connection's commit).  Intended use:
 *   - every SHARED_DB_POLL_SECONDS and when the app becomes active: when
 *     *changed is 1, refresh the data whose rev differs from the one last
 *     loaded (Tasks: rev_tasks; Notes: rev_notes for the library, rev_tasks
 *     for action-item pulls), then remember the revs;
 *   - right after each of the app's OWN commits: call it again.  When
 *     *changed is 0 nobody else committed since the last poll, so every
 *     rev movement is the app's own: adopt the revs without refreshing.
 *     When *changed is 1 another writer committed too: treat it exactly as
 *     a poll that saw a change (refresh where the revs differ).
 * Works inside the caller's transaction (it uses a SAVEPOINT) and on
 * read-only connections.
 *
 * Inputs:
 *   db        — open connection.
 *   changed   — out: 1 when another connection committed since the last
 *               shared_db_changed / shared_db_poll on this connection (or
 *               since it was opened), else 0.
 *   rev_tasks — out: the SHARED_DB_REV_TASKS revision.
 *   rev_notes — out: the SHARED_DB_REV_NOTES revision.
 *   err       — optional error out-param.
 *
 * Output:
 *   0 on success; -1 on error (the outs are then 0 and the last-seen
 *   data_version is unchanged, so the next poll reports the change).
 */
int shared_db_poll(shared_db *db, int *changed, int64_t *rev_tasks,
                   int64_t *rev_notes, char **err);

/*
 * shared_db_rev — the change revision of one app's data (the change_rev
 * row SHARED_DB_REV_TASKS or SHARED_DB_REV_NOTES).  Triggers raise it on
 * every row change of that app's tables, by any writer, so an app refreshes
 * only when the rev it depends on differs from the one it last loaded.
 * The app's own commits raise it too: read it again after them (or accept
 * one extra refresh at the next outside change).
 *
 * Inputs:
 *   db   — open connection.
 *   name — SHARED_DB_REV_TASKS, SHARED_DB_REV_NOTES or SHARED_DB_REV_BROWSER.
 *   rev  — out: the revision.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error (including an unknown name).
 */
int shared_db_rev(shared_db *db, const char *name, int64_t *rev, char **err);

/* ------------------------------------------------------------------------ */
/* Reading rows                                                              */
/* ------------------------------------------------------------------------ */

/*
 * shared_db_next_row — step a query to its next row: the loop condition of
 * every row loop, so that a read that failed half-way is not taken for the
 * end of the data.  A failure is written to stderr.
 *
 * Inputs:
 *   st     — a prepared, bound query.
 *   failed — set to 1 on a failure and otherwise left alone, so the caller
 *            sets it to 0 before the loop; NULL when a short list does no
 *            harm.
 *
 * Output:
 *   1 when there is a row to read, 0 at the end or on a failure.
 */
int shared_db_next_row(sqlite3_stmt *st, int *failed);

/* ------------------------------------------------------------------------ */
/* Transactions                                                              */
/* ------------------------------------------------------------------------ */

/*
 * shared_db_begin — start a write transaction (BEGIN IMMEDIATE): the write
 * lock is taken up front, waiting out the busy timeout, so a write never
 * fails half-way with SQLITE_BUSY.  Transactions do not nest.
 *
 * Refused for good once another program has brought the file to a schema
 * this build does not know (a newer app was installed while this one ran);
 * from the moment shared_db_changed or shared_db_poll sees that, every
 * other write on the connection fails too.  Restarting the app cures it.
 *
 * Inputs:
 *   db  — open read-write connection with no transaction open.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success; -1 when a transaction is already open, BEGIN failed or
 *   the file's schema is no longer this build's.
 */
int shared_db_begin(shared_db *db, char **err);

/*
 * shared_db_commit — COMMIT the open transaction; on failure ROLLBACK it,
 * so the connection is never left inside a failed transaction.
 *
 * Inputs:
 *   db  — open connection inside a transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 when committed; -1 when the commit failed (the work is rolled back).
 */
int shared_db_commit(shared_db *db, char **err);

/*
 * shared_db_rollback — ROLLBACK the open transaction, if any.
 *
 * Inputs:
 *   db — open connection.
 *
 * Output:
 *   0 on success or when no transaction was open; -1 when ROLLBACK failed.
 */
int shared_db_rollback(shared_db *db);

/* ------------------------------------------------------------------------ */
/* shared_settings                                                           */
/* ------------------------------------------------------------------------ */

/*
 * shared_settings_get — read one shared_settings value.
 *
 * Inputs:
 *   db    — open connection.
 *   key   — setting key (the SHARED_SETTING_* constants or an app's own).
 *   value — out: malloc'd value when found, else NULL.
 *   err   — optional error out-param.
 *
 * Output:
 *   1 when found, 0 when the key is unset, -1 on error.
 */
int shared_settings_get(shared_db *db, const char *key, char **value,
                        char **err);

/*
 * shared_settings_get_int — read one shared_settings value as an integer.
 *
 * Inputs:
 *   db    — open connection.
 *   key   — setting key.
 *   def   — value reported when the key is unset or not an integer.
 *   value — out: the integer, or def.
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success (including "unset"), -1 on a database error.
 */
int shared_settings_get_int(shared_db *db, const char *key, int64_t def,
                            int64_t *value, char **err);

/*
 * shared_settings_set — write (or remove) one shared_settings value.  Runs
 * inside the caller's transaction when one is open, else on its own.
 *
 * Inputs:
 *   db    — open read-write connection.
 *   key   — setting key.
 *   value — new value, or NULL to remove the key.
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error.
 */
int shared_settings_set(shared_db *db, const char *key, const char *value,
                        char **err);

/* ------------------------------------------------------------------------ */
/* Backups                                                                   */
/* ------------------------------------------------------------------------ */

/*
 * shared_backup_policy_get — one backup-policy setting as the module
 * applies it: the stored value, or its default when unset or not an
 * integer, held to its range.  SHARED_SETTING_BACKUP_ENABLED → 0 or 1
 * (default SHARED_BACKUP_ENABLED_DEFAULT); _INTERVAL_MIN →
 * 0..SHARED_BACKUP_INTERVAL_MIN_MAX (default _DEFAULT); _KEEP →
 * SHARED_BACKUP_KEEP_MIN..MAX (default _DEFAULT); _LAST_AT and _CLAIM_AT →
 * unix seconds, 0 when unset.  Settings windows show exactly this.
 *
 * Inputs:
 *   db    — open connection.
 *   key   — one of the SHARED_SETTING_BACKUP_* integer keys above.
 *   value — out: the value (the default on error).
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success; -1 on a database error or a key that is not one of them.
 */
int shared_backup_policy_get(shared_db *db, const char *key, int64_t *value,
                             char **err);

/*
 * shared_db_set_backup_dir — choose where backups go
 * (SHARED_SETTING_BACKUP_DIR), after checking the folder: absolute, an
 * existing directory, writable by this user.  NULL or "" removes the
 * setting, returning to the default (shared_db_backup_dir).
 *
 * Inputs:
 *   db   — open read-write connection.
 *   path — the folder, or NULL / "" for the default.
 *   err  — optional error out-param (the reason a folder was refused).
 *
 * Output:
 *   0 on success, -1 when refused or the write failed.
 */
int shared_db_set_backup_dir(shared_db *db, const char *path, char **err);

/*
 * shared_db_backup_dir — where backups go: SHARED_SETTING_BACKUP_DIR when
 * set and non-empty (must be absolute); else SHARED_DB_BACKUP_DIR_NAME
 * ("backups") in the directory of the open database file — the default
 * ~/Library/Application Support/Hermit OS/shared_data.db backs up to
 * Hermit OS/backups, a sandbox or a file opened from elsewhere to a folder
 * beside itself.  The directory is created 0700 when missing.
 *
 * Inputs:
 *   db  — open connection (for the setting and its file's path).
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd directory path; NULL on failure.
 */
char *shared_db_backup_dir(shared_db *db, char **err);

/*
 * shared_db_backup — back up now, regardless of the schedule ("Back Up
 * Now").  First removes crashed runs' leftovers (SHARED_DB_BACKUP_TMP_PREFIX
 * directories older than SHARED_DB_TMP_STALE_SEC, and nothing else) from
 * shared_db_backup_dir.  Then VACUUM INTO a file inside a fresh private
 * temporary directory there, verifies the copy on a read-only connection
 * (integrity_check "ok" and both stamps), link()s it to a new timestamped
 * name (an existing name is never replaced: a taken name gets the next _NN
 * suffix), and removes the temporary directory — no placeholder file is
 * ever created, and a crash leaves only a temporary directory that no
 * retention count includes.  Last, deletes the oldest backups beyond
 * SHARED_SETTING_BACKUP_KEEP — only after the new copy has verified, and
 * only files named like a backup.  Records SHARED_SETTING_BACKUP_LAST_AT
 * (and removes SHARED_SETTING_BACKUP_CLAIM_AT) whenever a verified copy was
 * made — even when pruning then failed, since the copy exists — and
 * SHARED_SETTING_BACKUP_LAST_ERROR whenever anything failed (the copy, or
 * only the pruning; removed by a fully successful pass).  Must be called
 * outside a transaction.
 *
 * Inputs:
 *   db       — open read-write connection, no transaction open.
 *   out_path — optional out: malloc'd path of the new backup (set whenever
 *              a verified copy exists, even if pruning then failed).
 *   err      — optional error out-param.
 *
 * Output:
 *   0 on success; -1 on failure (including a copy made whose pruning
 *   failed: *out_path is then set).
 */
int shared_db_backup(shared_db *db, char **out_path, char **err);

/*
 * shared_db_backup_if_due — the periodic backup, run by whichever app is
 * running (every SHARED_BACKUP_POLL_MIN minutes).  In one BEGIN IMMEDIATE
 * transaction it decides whether a backup is due (enabled, interval > 0,
 * at least interval minutes since SHARED_SETTING_BACKUP_LAST_AT or that
 * stamp is in the future) and whether another app holds the claim
 * (SHARED_SETTING_BACKUP_CLAIM_AT younger than SHARED_BACKUP_CLAIM_LEASE_SEC
 * and not in the future); if due and unclaimed it writes CLAIM_AT = now, so
 * two apps polling at once run it once.  Then shared_db_backup's pass: a
 * verified copy writes LAST_AT and removes the claim (a pruning failure
 * after it is recorded in LAST_ERROR); a failed copy records LAST_ERROR
 * and keeps the claim, so the next attempt waits out the lease.  A database
 * whose rows are those of its newest backup, the backup passes' own records
 * apart, is not copied again: SHARED_SETTING_BACKUP_SAME_AT records the
 * look, which counts as a backup for when the next is due.
 *
 * Inputs:
 *   db       — open read-write connection, no transaction open.
 *   now      — the current time (unix seconds), passed in for testability.
 *   out_path — optional out: as for shared_db_backup.
 *   err      — optional error out-param.
 *
 * Output:
 *   1 when a backup ran and succeeded, 0 when none was due or needed (or
 *   another app holds the claim), -1 on failure.
 */
int shared_db_backup_if_due(shared_db *db, time_t now, char **out_path,
                            char **err);

/*
 * A series of backups: whose they are.  The passes above are one series,
 * the shared database's own; Hermit OS Database Manager keeps a second for
 * the Vault database.  All follow the one policy (enabled, folder,
 * interval, how many to keep); each records its own passes.  Strings are
 * borrowed for the call.
 */
typedef struct {
    const char *key_prefix;   /* before the keys that record its passes      */
    const char *name_prefix;  /* a backup's name before the time...          */
    const char *name_suffix;  /* ... and after it, the extension included    */
    const char *live_path;    /* the file backed up: pruning never deletes it */
    const char *spare_path;   /* a backup pruning leaves alone too, or NULL  */
    /* Write a verified copy of the live file to `dest`, which does not
     * exist.  `newest` is the newest backup on a periodic pass (NULL when
     * there is none, or on Back Up Now): when it already holds the same
     * content the copy may be declined, so an unchanged file does not push
     * its own older versions out.  Returns 0 when `dest` was written, 1
     * when declined, -1 with *err set on failure.                         */
    int       (*copy)(const char *dest, const char *newest, void *ctx,
                      char **err);
    /* Is this backup known to be good?  Optional (NULL: nothing is known).
     * Pruning never deletes the newest one that is, so a run of copies
     * nobody has vouched for cannot push it out; it is then kept beyond
     * SHARED_SETTING_BACKUP_KEEP.  Returns nonzero when it is.             */
    int       (*good)(const char *path, void *ctx);
    void       *ctx;          /* passed to copy and good                     */
} shared_backup_series;

/*
 * shared_series_backup, shared_series_backup_if_due — the shared_db_*
 * calls above for any series: the same folder, checks, order, records and
 * results.  One difference: a series other than the shared database's own
 * is also due when it was last looked at before the shared database's last
 * backup, so the two keep one cadence.
 *
 * Inputs:
 *   db     — as above: the shared database, which holds every series'
 *            settings.
 *   series — the series.
 *   the rest as above.
 *
 * Output:
 *   as above.
 */
int shared_series_backup(shared_db *db, const shared_backup_series *series,
                         char **out_path, char **err);
int shared_series_backup_if_due(shared_db *db,
                                const shared_backup_series *series,
                                time_t now, char **out_path, char **err);

/* ------------------------------------------------------------------------ */
/* Restore                                                                   */
/* ------------------------------------------------------------------------ */

/* shared_db_restore moves the file it replaces, with its -wal, -shm and
 * -journal, into a new folder beside it named SHARED_DB_RESTORE_ASIDE_PREFIX
 * "YYYYMMDD-HHMMSSZ" (UTC; "_NN" when that second is taken).  Nothing ever
 * deletes such a folder: it is the way back.                              */
#define SHARED_DB_RESTORE_ASIDE_PREFIX "pre-restore-"

/*
 * Asked by shared_db_restore before it does anything, and again at the
 * last moment before it moves the live file: does any connection (this
 * process's or another's) still have `path` or its sidecars open?  The module cannot see other processes'
 * open files; the caller can (libproc).
 *
 * Inputs:
 *   path — the live database file.
 *   ctx  — the caller's context.
 *   err  — out: malloc'd reason when the answer is "yes" (who has it).
 *
 * Output:
 *   0 when nobody has it open, nonzero to refuse the restore.
 */
typedef int (*shared_db_restore_guard)(const char *path, void *ctx,
                                       char **err);

/*
 * shared_db_restore — make the backup `backup` the database at `path`,
 * keeping the file it replaces.  The one call in this module that renames
 * the live file — moved aside, never deleted or overwritten.  In order:
 *   0. `guard` is asked (a refusal here has done nothing at all);
 *   1. `backup` is checked: a stamped shared database at this build's
 *      schema version or one a read-write open can migrate, passing
 *      integrity_check;
 *   2. it is copied (VACUUM INTO) to a hidden temporary file beside `path`
 *      (SHARED_DB_CREATE_TMP_INFIX's shape, so a crash's leftover is swept
 *      by the next creation) — before anything else, so step 3's pruning
 *      cannot remove the backup being restored;
 *   3. best effort, a backup of the live file in the usual scheme, whose
 *      pruning spares `backup` (a
 *      damaged live file may fail it; step 6 keeps that file anyway);
 *   4. the backup settings (SHARED_SETTING_BACKUP_ENABLED, _DIR,
 *      _INTERVAL_MIN, _KEEP, _LAST_AT), and the Vault database's path and
 *      backup settings, are carried from the live file into the copy and
 *      _CLAIM_AT and _LAST_ERROR removed from it: they describe where and
 *      when backups are made now, not then;
 *   5. the copy is verified as a backup is, then `guard` is asked again;
 *   6. the live file and its sidecars are renamed into a new
 *      SHARED_DB_RESTORE_ASIDE_PREFIX folder beside it;
 *   7. the copy is renamed to `path` (RENAME_EXCL: a file that appeared
 *      there meanwhile is never replaced).
 * A failure before step 6 leaves the live file as it was; one in step 6
 * puts back what had moved; one in step 7 leaves the live file in the
 * folder and the copy beside it as "restored.db", both named in *err.
 * The copy is in rollback-journal mode and may carry an older schema
 * version: the next read-write open switches it to WAL and migrates it.
 * Every connection to `path` must be closed first, the caller's included.
 *
 * Inputs:
 *   path       — absolute path of the live database file.
 *   backup     — absolute path of the file to restore.
 *   guard      — asked first and before step 6 (see
 *                shared_db_restore_guard); NULL means the caller vouches
 *                that nobody has the file open.
 *   ctx        — passed to guard.
 *   out_safety — optional out: malloc'd path of step 3's backup, NULL when
 *                none was made.
 *   out_aside  — optional out: malloc'd path of step 6's folder (set on
 *                success, and on a failure in step 7).
 *   err        — optional error out-param.
 *
 * Output:
 *   0 when `path` is the restored copy, -1 when it is not.
 */
int shared_db_restore(const char *path, const char *backup,
                      shared_db_restore_guard guard, void *ctx,
                      char **out_safety, char **out_aside, char **err);

/* ------------------------------------------------------------------------ */
/* Integrity check                                                           */
/* ------------------------------------------------------------------------ */

/* What a finding is about.                                                  */
enum shared_db_finding_kind {
    SHARED_DB_FINDING_INTEGRITY = 1,   /* quick_check / integrity_check     */
    SHARED_DB_FINDING_FOREIGN_KEY,     /* foreign_key_check row             */
    SHARED_DB_FINDING_STAMP,           /* application_id / user_version    */
    SHARED_DB_FINDING_JOURNAL_MODE,    /* not in WAL mode (read-write
                                          connections only: backups are
                                          rollback-journal by design)     */
    SHARED_DB_FINDING_NOTE_TASK_TASK,  /* note_task.task_id has no task     */
    SHARED_DB_FINDING_NOTE_TASK_NOTE,  /* note_task.note_id has no note     */
    SHARED_DB_FINDING_UID_SEQ,         /* action_uid_seq.next <= max uid    */
    SHARED_DB_FINDING_SUBTASK_PARENT,  /* tasks.parent_id names no task     */
    SHARED_DB_FINDING_SUBTASK_DEPTH,   /* a subtask's parent is a subtask   */
    SHARED_DB_FINDING_TAG_UNUSED,      /* a tag no note or task carries     */
    SHARED_DB_FINDING_CHANGE_REV       /* one of the change_rev rows is
                                          missing                          */
};

/* One finding: its kind and a human-readable message (malloc'd).          */
typedef struct {
    enum shared_db_finding_kind kind;
    char                       *message;
} shared_db_finding;

/* The list shared_db_check fills; free with shared_db_findings_free.      */
typedef struct {
    shared_db_finding *items;
    size_t             count;
} shared_db_findings;

/*
 * shared_db_check — check the file: quick_check (or integrity_check when
 * `full`), foreign_key_check, both stamps, WAL mode, and the cross-table
 * invariants: every note_task.task_id names a task; every note_task.note_id
 * names a note row; action_uid_seq.next > max(note_task.uid) (and the seq
 * row exists); every tasks.parent_id names a task that is itself
 * top-level; every tag is carried by a note
 * or a task; the three change_rev rows exist.  All queries run
 * in one read transaction (or the caller's), so they see one snapshot.
 * Works on read-only connections.
 *
 * Inputs:
 *   db   — open connection.
 *   full — nonzero for integrity_check, zero for the faster quick_check.
 *   out  — out: the findings (empty when the file is healthy); always
 *          initialised, free with shared_db_findings_free.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when the check ran (look at out->count), -1 when it could not run.
 */
int shared_db_check(shared_db *db, int full, shared_db_findings *out,
                    char **err);

/*
 * shared_db_findings_free — free a findings list and reset it to empty.
 *
 * Inputs:
 *   findings — list filled by shared_db_check, or NULL (ignored).
 *
 * Output:
 *   none.
 */
void shared_db_findings_free(shared_db_findings *findings);

/*
 * shared_db_check_summary — shared_db_check on an open connection, the
 * findings joined into one text (one per line, '\n'-separated), for
 * settings windows and health reports.
 *
 * Inputs:
 *   db     — open connection.
 *   full   — nonzero for integrity_check, zero for quick_check.
 *   detail — out: malloc'd findings text when the result is 1, else NULL.
 *   err    — optional error out-param (why the check could not run).
 *
 * Output:
 *   0 when the check ran and found nothing, 1 when it ran and found
 *   something, -1 when it could not run.
 */
int shared_db_check_summary(shared_db *db, int full, char **detail,
                            char **err);

/*
 * shared_db_check_file — shared_db_check_summary on a file over a fresh
 * READ-ONLY connection (shared_db_open_readonly, which refuses a file that
 * is not a stamped shared database), closed again before returning: for a
 * worker thread's health pass or a file about to be opened.
 *
 * Inputs:
 *   path   — absolute path of the database file.
 *   full   — nonzero for integrity_check, zero for quick_check.
 *   ran    — optional out: 1 when the check ran, 0 when the file was
 *            refused, could not be opened, or the check could not run.
 *   detail — out: malloc'd findings text when the result is 1, else NULL.
 *   err    — optional error out-param (why it did not run).
 *
 * Output:
 *   0 clean, 1 findings, -1 did not run (as shared_db_check_summary).
 */
int shared_db_check_file(const char *path, int full, int *ran, char **detail,
                         char **err);

#endif /* SHARED_DB_H */
