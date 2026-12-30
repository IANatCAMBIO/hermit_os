# shared_data — the database Notes, Tasks and Browser share

One SQLite file holds the apps' data.  A Notes action item is an ordinary
row in `tasks`; a `note_task` row links it to the note it was written in.
This directory holds the module the apps compile in, `src/shared_db.[ch]`,
which is the only place that:

- defines the schema (version 212: ONE set of tags both apps organise
  everything by — no folders, no lists — Tasks' tables with `cal_task`,
  its scheduled sessions' calendar events, and `task_completion`, a
  recurring task's completed iterations, and `task_pomodoro`, the
  pomodoros worked on a task, Notes' tables, the view and the
  triggers that keep the tag rules for every writer (the `Action Items`
  tag of a Notes item, the `Recurring` tag of a recurring task),
  `note_task`, `shared_settings` (the backup policy, and the calendar
  settings both apps' Settings show, `shared_ui/src/shared_calendar.h`, Audit's
  signed System Baseline, wrapped key, exceptions and last findings, and
  the settings of Browser and of the Vault backups),
  `note_file`, `cal_note`, the note Notes took for a calendar event, and
  Browser's `browser_bookmark` (a tree: a folder is a row with no URL),
  `browser_history`, `browser_site` (each site's zoom, ad blocking and
  camera, microphone, screen-sharing and pop-up permissions), `browser_address` and `browser_card`);
- stamps a new file (`PRAGMA application_id = 0x43414D42` "CAMB",
  `PRAGMA user_version = 212`) and refuses, untouched, every other file —
  an old `tasks.db` or `notes.db` is never opened by mistake;
- migrates a shared file at an older version (100, 200 to 211) in place when
  an app opens it read-write: a verified backup first, then ONE transaction,
  step by step to the present version.  The step from 100 turns every list,
  list group, folder and `#word` tag into a shared tag, rebuilds `tasks` and
  `notes` without their old columns, and commits only when the foreign-key
  and integrity checks pass (the rules:
  `../../apps/hermit_db/skill/reference/SCHEMA.md`, "The migration from
  100"; the plan: `docs/PLAN_TAGS.md`); a read-only open (the scripts,
  checkers) refuses it until then;
- opens connections: WAL, 5 s busy timeout, `synchronous = NORMAL`,
  foreign keys on, local disk only, never inside iCloud Drive /
  CloudStorage / Dropbox / Google Drive;
- creates a missing file atomically (built complete under a hidden
  temporary name `.<name>.new-XXXXXX`, then linked into place — renamed
  exclusively on volumes without hard links), so a 0-byte or schema-less
  file is never legitimate and is refused; a crashed creation's temporary
  file older than an hour is swept by the next creation;
- resolves the file's location, detects other writers' commits
  (`PRAGMA data_version`) and says WHICH app's data changed (the
  `change_rev` table, kept by triggers), wraps write transactions
  (`BEGIN IMMEDIATE`), takes verified, crash-safe backups (`VACUUM INTO`)
  and checks integrity and the cross-table invariants;
- defines the values and SQL both apps must agree on: the task status
  codes, the one "this action item needs a pull" predicate, the one
  "tombstone a task with its live subtasks" fragment, the default note
  title, the polling and backup-policy constants.

It never deletes or truncates the database or its `-wal` / `-shm` files
and never `VACUUM`s in place.  It renames them in one call only,
`shared_db_restore`, which moves them into a `pre-restore-…` folder beside
the file and keeps them there (see Restoring a backup).  `docs/PLAN.md` is the
original design, kept as a record.

## Where the file lives

1. `$HERMIT_SHARED_DB` (an absolute path), if set and non-empty;
2. else the path in `~/Library/Application Support/Hermit OS/location` (one
   line), if there is a `location` file;
3. else `~/Library/Application Support/Hermit OS/shared_data.db`.

A missing file is created there, complete, on first open — but only by
Hermit OS Database Manager's connection at launch (`shared_db_open`).  Every
other connection (the other apps', and every worker thread's) opens with
`shared_db_open_existing`, which refuses a missing file instead of creating
one: a file moved aside during a restore or rollback is never silently
replaced by an empty database.

**Backups** go to the `backup_dir` setting when it is set; otherwise to a
`backups` folder **in the directory of the open database file** — one rule
everywhere: the default `Hermit OS/shared_data.db` backs up to
`Hermit OS/backups`, a sandbox (`$HERMIT_SHARED_DB`) or a file opened from
another folder to a `backups` folder beside itself.  The backup policy
(`backup_enabled`, `backup_dir`, `backup_interval_min`, `backup_keep`)
lives in the file's `shared_settings` table, so there is one policy.
Hermit OS Database Manager runs the due backups; a ten-minute lease
(`backup_claim_at`) keeps two processes from running the same one.  Backups
are ON by default: daily, keeping the newest 2.  A database whose rows are
those of its newest backup is not copied again (`backup_same_at` records the
look), so the two kept are two different states.

Backup files are named `shared_data-YYYYMMDD-HHMMSSZ.db` — the time in
**UTC**, so names sort chronologically across daylight-saving changes —
with `_01` … `_99` before `.db` when that second is taken; retention sorts
by name and only ever deletes names of exactly this shape.  The backup made
before a migration is `shared_data-before-update-….db`, a series of its own
under the same `backup_keep`: ordinary backups never push it out.  Each copy is
written inside a private `.in-progress-XXXXXX` directory in the backup
folder, verified, and only then linked to its final name, so a crash can
leave only such a directory (never a half-written backup or an empty
placeholder); one older than an hour is removed by the next backup.
`backup_last_at` is written whenever a verified copy was made (even when
removing old backups then failed) and releases the claim;
`backup_last_error` records the last failure, including a pruning failure
after a good copy.

**A second series.** `shared_series_*` runs the same pass for another
file: Hermit OS Database Manager backs up the Vault database (a KeePass
file, never part of this one) with it.  That file's path is the
`vault_path` setting.  There is one policy, the keys above, for every
series, and one cadence: a backup of the shared database makes the others
due.  What a series' own passes record is under the same keys after its
prefix (`vault_backup_last_at`, …).  A series
may say which backups it knows to be good (`good`); pruning never deletes
the newest of those.

## Restoring a backup

`shared_db_restore(path, backup, guard, ctx, &safety, &aside, &err)` makes
a backup the database at `path`, with every connection to `path` closed.
`guard` is asked first whether any process has the file open (the module
cannot see other processes; Hermit OS Database Manager answers with
libproc), so the usual refusal comes before anything is done.  Then:

1. the backup is checked — a stamped shared database at this schema
   version or one an open can migrate, passing `integrity_check`;
2. it is copied (`VACUUM INTO`) to a hidden temporary file beside `path`,
   first, so the next step's retention cannot remove it;
3. the live file is backed up in the usual scheme — best effort, since a
   damaged file may not copy (step 6 keeps it anyway) — and its retention
   spares the backup being restored;
4. the backup settings (`backup_enabled`, `backup_dir`,
   `backup_interval_min`, `backup_keep`, `backup_last_at`) are carried from
   the live file into the copy, with `vault_path`, when the Vault database
   was last backed up, `vault_proofs` and `vault_copy_sha256`, and
   `backup_claim_at` and `backup_last_error` dropped: they say where and
   when backups are made now, not then;
5. the copy is verified, then `guard` is asked again, in case an app was
   started meanwhile;
6. the live file and its `-wal`, `-shm` and `-journal` are renamed into a
   new `pre-restore-YYYYMMDD-HHMMSSZ` folder beside it — nothing deletes
   that folder;
7. the copy is renamed into place (`RENAME_EXCL`: a file an app created
   meanwhile is never replaced).

A failure before step 6 leaves the live file as it was, one in step 6 puts
back what had moved, and one in step 7 leaves both files named in the
error.  The restored copy may be at an older schema version: the next
read-write open migrates it, after its own backup.

## Installation

Nothing is installed.  The apps compile the files of `src/` they use into their
core from `SHARED_DATA_DIR` (default `../../lib/shared_data` from an app's
folder in the Hermit OS repository).  `make install` only says so.

Prerequisites, to build and test it on its own: Xcode command-line tools
(clang) and MacPorts `sqlite3` + `pkgconf` (see `docs/BUILD.md`).

```sh
make        # build/libshared_db.a and the test binary
make test   # run the tests (all files under dev/test/)
```

There is no configuration beyond the location above, and nothing to run
(`make run` says so).

## Using it from an app

```c
char *err = NULL;
char *path = shared_db_path(&err);
shared_db *db = path ? shared_db_open(path, &err) : NULL;
if (db == NULL) { /* show err; free(err) */ }
/* A worker thread's own connection: never creates the file.            */
shared_db *worker = shared_db_open_existing(path, &err);

if (shared_db_begin(db, &err) == 0) {
    /* writes on shared_db_handle(db) */
    shared_db_commit(db, &err);          /* rolls back on failure */
}
/* Rows: a read that fails half-way is not the end of the data.           */
int failed = 0;
while (shared_db_next_row(stmt, &failed)) { /* read the row */ }
/* Every SHARED_DB_POLL_SECONDS, and right after each of my own commits:
 * did anyone else commit, and to my data?  One snapshot answers both.    */
int changed = 0;
int64_t rev_tasks = 0, rev_notes = 0;
if (shared_db_poll(db, &changed, &rev_tasks, &rev_notes, &err) == 0) {
    if (changed && rev_tasks != last_loaded_rev) { /* refresh */ }
    last_loaded_rev = rev_tasks;  /* changed == 0: the move was my own */
}
shared_db_close(worker);
shared_db_close(db);
```

Every function's contract is documented in `src/shared_db.h`. Four smaller
files build on it:
`src/shared_query.h` (statements that log their failures, and transactions
that join one already open), `src/shared_tags.h` (the tags Notes and
Tasks share), `src/shared_attachments.h` (tasks' attachments follow the
files that Files moves) and `src/shared_pomodoro.h` (the pomodoros worked on
tasks). `src/shared_config.h` is the settings file each of the two
keeps; `src/shared_loop.h` gives plain C timers and background work,
`src/shared_lock.h` is the lock that allows one running copy, and
`src/shared_socket.h` the Unix sockets Browser and Vault talk over;
`src/shared_terms.h` splits a search into its terms. These five do not touch the database.

## The agent skill

The `hermit_data` skill an AI agent uses to read and change the file
directly and safely lives in this repository (`apps/hermit_db/skill`),
beside the app that keeps the database.  Its reference pages describe
this module's schema (`reference/SCHEMA.md`) and the note-blob format, and
its tests compile this module (`make -C ../../apps/hermit_db/skill test`).
