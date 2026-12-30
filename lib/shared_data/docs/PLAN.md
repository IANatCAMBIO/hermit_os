# Shared Notes + Tasks database: plan and contract

**A historical record.**  The work it plans is done and the schema has moved
on (now 212).  Where this file and the code differ, the code,
`../README.md` and `../../../apps/hermit_db/skill/reference/SCHEMA.md` are
right.

Written 2026-10-12.  This was the CONTRACT for every work package.  If code and
this file disagree, stop and ask the lead; do not quietly diverge.

**Superseded in part (2026-10-15) by `PLAN_TAGS.md`, schema 200:** folders
and lists are gone (every note and task is organised by one shared set of
tags), the action-item "context" and Notes' AI mode are dropped, and the
`migrate/` tool is retired (the old tasks.db / notes.db were migrated).
Where this file describes folders, lists, `list_id`, `action_items_ctx` or
`migrate_shared`, PLAN_TAGS.md and `skill/reference/SCHEMA.md` win.

## Goal

Notes (`../../apps/notes`, branch `shared-db`) and Tasks (`../../apps/tasks`, branch
`shared-db`) share ONE SQLite file.  A Notes action item IS an ordinary row in
`tasks` (all standard task fields); the only difference is that a `note_task`
row links it to the note it was written in.  Edits made in either app appear
in the other.  Notes' command-line tool is removed; a skill
(`hermit_db/skill/`, the `hermit_data` skill) documents the file so an AI agent can read and write it
directly and safely.

Rollback point: tag `pre-shared-db` in both app repos (pushed to origin).

## Owner decisions (do not re-litigate)

- Default file: `~/Library/Application Support/Hermit OS/shared_data.db`
  (per-user).
- A Notes-born task deleted in Tasks → Notes UNMARKS its line (drops the
  leading `!`, keeps the text as a plain line).
- The Apple Notes importer (`notes/tools/import-apple-notes.sh`) is ported to
  the skill.
- SQLite rules: WAL, busy timeout, local disk only, never delete or move the
  `-wal` / `-shm` sidecars.
- Every dev/test run uses staged test databases.  The owner's live data is
  migrated only at the very end, with explicit approval.

## HARD RULES for every agent

1. NEVER open, read, copy or write the owner's live data:
   `~/Library/Application Support/{Tasks,Notes,Hermit OS}/`,
   `~/.local/share/{tasks,notes}/`, `~/.config/notes/`,
   `~/Library/Mobile Documents/`, `notes.ini` / `dist/` at the notes repo root,
   `~/Applications/{Tasks,Notes}.app`.  Not even to look.
2. Every build/run/test sets `HERMIT_SHARED_DB` (and the app's own
   `TASKS_DATA_DIR` / `NOTES_DATA_DIR`) to a path under the repo's `dev/`.
   Makefile targets must set them; never launch an app binary without them.
3. Never `make install`.  Never push, never create remotes.  Commit on your
   branch only.  Do not touch any file that belongs to another work package.
4. Notes rules from `apps/notes/CLAUDE.md` still apply (no `leaks`, `vmmap`,
   `sample`, `lldb`, `screencapture`; tool panels not NSAlert; etc.), and
   Tasks rules from `apps/tasks/docs/INTERFACES.md`.
5. Owner's code style (`~/.claude/CLAUDE.md`): plain C, snake_case, K&R
   braces with the function's return type and opening brace on their own
   lines, a comment block on EVERY function (purpose, inputs, output and
   error convention), no dead code, no near-duplicates (extend the existing
   helper instead), one definition of every constant.  Each program has a
   Makefile (`make`, `make run`, `make install`, `make test`, `make clean`),
   README.md and BUILD.md, kept current.
6. Commit at the end of each coherent step with a descriptive message ending
   in `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
7. Zero compiler warnings.  All existing tests keep passing unless your
   package deliberately removes them (say so in the commit).

## Architecture

### The shared module: `shared_data/src/shared_db.[ch]`

Plain C11 + SQLite only (no GLib, no AppKit).  Both apps compile it into their
core from `SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data` in their Makefiles.  It is the
ONLY place that:

- **holds the schema**: one `CREATE` for every table, index, view and trigger
  of both apps (below).  The apps' own copies are deleted.
- **stamps and checks the file**: `PRAGMA application_id = 0x43414D42`
  ("CAMB") and `PRAGMA user_version = SHARED_DB_SCHEMA_VERSION` (starts at
  100).  A MISSING file is created atomically: built complete (schema,
  stamps, WAL) under a hidden temporary name in the same directory, then
  `link()`ed to the path (EEXIST: another process won; open its file).  So
  an existing 0-byte or schema-less file is never legitimate and is
  REFUSED, as is a missing file with a non-empty `-wal` beside it.  Any
  other file without both values is REFUSED untouched: an old `tasks.db` /
  `notes.db` can never be opened by mistake.
  Future schema changes are migrations here, version by version.
- **opens a connection** (`shared_db_open`):
  - `sqlite3_open_v2(path, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE |
    SQLITE_OPEN_NOMUTEX)`: one connection per thread, never shared across
    threads; a read-only variant for checkers;
  - **only an app's main connection, at launch or "Create New", may create
    the file** (`shared_db_open`).  Every other connection — backup, gcal
    sync, search, health, media scan, grid cards, any worker thread —
    uses `shared_db_open_existing`: read-write, same checks, but a missing
    file is refused with a clear message, so a worker opening while the
    user has moved the file aside (restore, rollback) never creates a
    fresh empty database at that path;
  - `sqlite3_busy_timeout(5000)`;
  - `PRAGMA journal_mode = WAL` (verify the result is `wal`, else refuse);
  - `PRAGMA synchronous = NORMAL`; `PRAGMA foreign_keys = ON`;
  - refuses a file that is not on a local filesystem (`statfs` MNT_LOCAL),
    or that lives under a cloud-synced folder (`~/Library/Mobile Documents`,
    `~/Library/CloudStorage`, `~/Dropbox`, `~/Google Drive`), with a clear
    error string;
  - runs schema creation inside `BEGIN IMMEDIATE` only when needed (a
    current file is not written on open: compare stamps first).
- **resolves the path** (`shared_db_path`):
  1. `$HERMIT_SHARED_DB` (absolute file path) if set and non-empty;
  2. else the one-line pointer file
     `~/Library/Application Support/Hermit OS/location` (absolute path) if it
     exists; this is what either app's "Open Database File… / Set as
     Default" writes, so both apps always follow the same file;
  3. else `~/Library/Application Support/Hermit OS/shared_data.db`.
  The directory is created 0700.  Home comes from `getpwuid`, not `$HOME`.
- **detects outside changes** (`shared_db_changed`; `shared_db_poll`
  reads it and both revisions below in ONE read snapshot, so an outside
  commit can never be taken for the app's own): compares
  `PRAGMA data_version` with the value last seen on that connection.  Each
  app polls it on its main connection every `SHARED_DB_POLL_SECONDS` and
  when it becomes active.  **Which data changed** (`shared_db_rev`): table
  `change_rev(name, rev)` holds `'tasks'` and `'notes'`; AFTER INSERT /
  UPDATE / DELETE triggers add 1 to `'tasks'` on `tasks`, `lists`,
  `list_groups`, `attachments`, `note_task` and to `'notes'` on `notes`,
  `folders`, `tags`, `note_tags`, whoever writes.  An app refreshes only
  when a rev it depends on differs from the one it last loaded (Tasks:
  `tasks`; Notes: `notes` for the library, `tasks` for action-item pulls),
  and polls again right after its own commits: "not changed" there means
  every rev movement was its own (adopt the revs without a refresh).
- **writes in transactions**: `shared_db_begin` (`BEGIN IMMEDIATE`) /
  `shared_db_commit` (COMMIT, ROLLBACK on failure).
- **backs up** (`shared_db_backup`): removes crashed runs' leftovers
  (`.in-progress-XXXXXX` directories older than an hour, that exact name
  shape only, inside the backup directory only), makes a fresh private
  `mkdtemp` directory `.in-progress-XXXXXX` there, `VACUUM INTO` a file in
  it, verifies the copy (`integrity_check` + stamps on a read-only
  connection), `link()`s it to the final name
  `shared_data-YYYYMMDD-HHMMSSZ.db` (UTC; EEXIST → the next `_NN`), removes
  the temporary directory, then applies retention (sorted by name, backup-
  shaped names only).  No placeholder file is ever created; a crash leaves
  only a temporary directory that no retention count includes.  Policy keys
  live in `shared_settings`, read through `shared_backup_policy_get`
  (defaults and clamps in one place); `shared_db_set_backup_dir` validates
  a chosen folder.  `shared_db_backup_if_due` decides in one `BEGIN
  IMMEDIATE` and takes a lease (`backup_claim_at`, 10 minutes): another app
  skips while the claim is younger; `backup_last_at` is written only on
  success; a failure records `backup_last_error` and keeps the claim (the
  retry waits out the lease).  Default backup directory: `backups` in the
  directory of the OPEN database file (the default file → `Hermit OS/backups`;
  a sandbox or a file opened elsewhere → beside itself).
- **checks integrity** (`shared_db_check`): `quick_check`/`integrity_check`,
  `foreign_key_check`, stamp check, and the cross-table invariants below;
  returns a list of findings.
- NEVER deletes, renames or truncates the database or its `-wal`/`-shm`
  files, and never `VACUUM`s in place.

Hand-written so it stays small; `shared_data/` has its own Makefile
(`make` builds `build/libshared_db.a` and the test, `make test`), README.md,
BUILD.md, and `tests/` (open/refuse/stamp/path/WAL/data_version/backup/check,
plus a two-process concurrent-writer stress test).

### Schema (version 100)

Tasks' tables exactly as `tasks/src/db.c` v14 creates them (`list_groups`,
`lists`, `tasks` including `due_time` default 1020, `scheduled_start`,
`scheduled_duration`; `attachments`; `sync_state`; the four `idx_tasks_*`
indexes) and the gcal tables from `tasks/src/gcal_store.c` (created here now,
not lazily).  Notes' tables exactly as `notes/src/db.c` creates them, with its
ALTER-migrated columns folded into the CREATEs (`folders`, `notes`, `tags`,
`note_tags`, `action_uid_seq`, views `trash_folder_ids` and
`action_items_ctx`, trigger `note_task_tombstone`, the `idx_*` indexes).
Then the changes:

```sql
CREATE TABLE note_task (
  uid          INTEGER PRIMARY KEY,               -- stable id, also in the note blob
  task_id      INTEGER NOT NULL UNIQUE REFERENCES tasks(id) ON DELETE CASCADE,
  note_id      INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
  ord          INTEGER NOT NULL,                  -- position among the note's action lines
  seen_title   TEXT    NOT NULL DEFAULT '',       -- what the note line last agreed with
  seen_done    INTEGER NOT NULL DEFAULT 0,
  seen_due     INTEGER NOT NULL DEFAULT 0,
  seen_deleted INTEGER NOT NULL DEFAULT 0);       -- 1 = Notes itself tombstoned the task
CREATE TABLE shared_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE change_rev (name TEXT PRIMARY KEY, rev INTEGER NOT NULL);
  -- rows 'tasks' and 'notes'; 27 triggers change_rev_<table>_{ins,upd,del}
```

Changed from the apps' text: `action_items_ctx` computes `done` from
`SHARED_DB_TASK_STATUS_DONE`; `note_task_tombstone` tombstones the task AND
its subtasks (`id = OLD.task_id OR parent_id = OLD.task_id`, one
`updated_at`).

`note_task` IS the provenance: a task "was created by Notes" iff a
`note_task` row points at it.  No origin column (it would duplicate the link).

### Action items: who owns what

| Field | Owner |
|---|---|
| `title` ↔ line text, `status = 2` ↔ struck through, `due` ↔ `due <date>` suffix | shared, two-way |
| everything else (`notes`, `priority`, `pinned`, `due_time`, recurrence, `list_id`, `parent_id`, subtasks, attachments, scheduling) | Tasks only |

- New items go into the managed list "Action Items" ❗ (created on demand,
  found by name+emoji as today).  Moving the task to another list in Tasks
  sticks: Notes never writes `list_id` after creation.
- Status codes are `SHARED_DB_TASK_STATUS_NEW` 0 / `_IN_PROGRESS` 1 /
  `_DONE` 2 (shared_db.h); no app or tool writes the bare numbers.
  In Progress maps to "not done".  Notes striking a line sets status DONE
  (stamping `completed_at` on entry); un-striking uses
  `SHARED_DB_SQL_UNTICK_STATUS` (DONE → IN_PROGRESS, others unchanged), so
  New/In Progress are never pushed by Notes.
- "This link needs a pull" has ONE definition,
  `SHARED_DB_SQL_ACTION_PENDING` (aliases `nt` = note_task, `t` = tasks;
  2 = `SHARED_DB_TASK_STATUS_DONE`):
  `(nt.seen_deleted = 0 AND (t.deleted = 1 OR t.title <> nt.seen_title OR
  (t.status = 2) <> (nt.seen_done <> 0) OR t.due <> nt.seen_due))`.
  Notes, the module's tests and the migration tool use the macro; the
  skill (Python) mirrors it (`shared_db.SQL_ACTION_PENDING`, guarded by
  `skill/tests/test_constants.py`) and its references state exactly this.

### No lost updates (the core of the change)

- **Tasks writes only the columns the user changed.**  The editor keeps the
  row as loaded; `save_now` writes the diff (a column-list UPDATE), not the
  whole row.  Same for every other write path that today rewrites a row.
- **Notes writes only the fields that changed on its side**, using the
  `seen_*` baseline: on save, a field is pushed iff the line's value differs
  from `seen_*`; after a push or a pull, `seen_*` = the agreed value.  The
  note blob, `body_text` and the action-item sync are ONE `BEGIN IMMEDIATE`
  transaction.
- **Notes pulls outside changes eagerly.**  On `shared_db_changed` (and at
  launch) it selects `note_task` rows where the task differs from `seen_*`
  (or is tombstoned with `seen_deleted = 0`), then: a note open in an editor
  is reconciled live in the document (undo-able, autosaved); a closed note is
  reconciled and saved in the background.  So note text and search stay
  right without opening the note.
- **Delete semantics.**  `tasks.deleted = 1` with `seen_deleted = 0` means
  someone else deleted it → Notes removes the `!` from the line, deletes the
  `note_task` row and the uid from the blob.  When Notes itself removes the
  line it tombstones the task and sets `seen_deleted = 1`, so an undo in Notes
  can revive the task (`deleted = 0`, `seen_deleted = 0`).
- **Subtasks go with their Notes-born parent.**  Whoever tombstones a task
  that has a `note_task` row tombstones its subtasks in the same statement
  with the same `updated_at`: `UPDATE tasks SET deleted = 1, updated_at = ?
  WHERE (id = X OR parent_id = X) AND deleted = 0` — the WHERE part is
  `SHARED_DB_SQL_TOMBSTONE_WHERE(id)`, the one definition.  The
  `note_task_tombstone` trigger is built from it and does it when the link
  row is deleted; Notes (removing a line), Tasks, the migration tool and
  the skill use the fragment themselves.  Notes' undo revives the parent
  AND the subtasks tombstoned with it (still deleted, `updated_at` = the
  parent's tombstone stamp); a subtask deleted earlier keeps its own
  stamp and stays deleted.
  **Known edge case N1, accepted:** undo-revive matches subtasks by the
  parent's tombstone SECOND, so a subtask deleted elsewhere (Tasks, the
  skill) in that very same second is revived too.  Rare, harmless (the
  user sees the subtask again and can delete it), and not worth a schema
  column; revisit only if the owner decides otherwise.
- Tasks never hard-deletes (purge) a task that has a `note_task` row.

### Notes' CLI

Removed: `src/cli.[ch]`, `src/cli_main.c`, `Contents/Helpers/notes`, IPC
protocol B (`RUN`), `tests/cli_golden.sh` + `make golden` + `dev/gtk_ref`, the
`notes` skill.  Kept: IPC protocol A (`quicknote`, `open`) only if something
other than the CLI still sends it; otherwise removed too.  `tools/seed-dev.sh`
is rewritten to seed through the core library (`tools/dev_seed.c`).  Coverage
the golden suite gave (action list/show/done/due/text, note set/append,
folder/tag ops) is replaced by C tests on the core API.

### The skill: `hermit_db/skill/` (symlinked to `~/.claude/skills/hermit_data`)

`SKILL.md` (when to use, safety protocol), `reference/SCHEMA.md` (every table,
column, meaning, units, defaults, invariants), `reference/BNBF.md` (byte-level
spec of the note blob, from `notes/src/bnbf.[ch]` + `serialize.c` +
`document.c`), `reference/RECIPES.md` (SQL for common reads and writes),
`reference/FIRST_AID.md`; `scripts/` in Python 3 stdlib only (scripting glue
an agent runs without a build step): `bnbf.py` (decode/encode, verified
byte-for-byte against the C code on every block kind), `notes_lib.py`
(create/append/edit a note and its action items in one transaction, keeping
every invariant), `dbcheck.py` (the same checks as `shared_db_check`),
`import_apple_notes.py` (port of the importer).  Safety protocol: back up
first (`VACUUM INTO`), `BEGIN IMMEDIATE`, busy timeout, run `dbcheck.py`
after every write session; the running apps pick changes up through
`data_version`.

### Migration: `shared_data/migrate/`

A C tool `migrate_shared` (built from the shared module): inputs are COPIES of
the old `tasks.db` (v14) and `notes.db` (v5), opened read-only; output is a new
file (refuses to overwrite).  `--dry-run` builds its scratch copy in a
private `mkdtemp` directory next to `--out`, prints the full report and
removes it.  Input copies are made through a read-only URI
(`/opt/local/bin/sqlite3 "file:/abs/tasks.db?mode=ro" ".backup
'/abs/copy.db'"`), which never writes the original or its `-wal`.  Rules:
every Tasks id kept (tasks.ini orders reference them); Notes' tasks/lists
renumbered and `note_task.task_id` rewritten; renumbered Notes tasks get
`due_time` = `SHARED_DB_TASK_DUE_TIME_DEFAULT`; Notes' "Action Items" list
merged into Tasks' list of the same name+emoji if present; old plugin
leftovers in tasks.db (`notes_task`, `notes_rule`, `notes_deleted`,
`gtasks_*`) matched by uid → the existing Tasks row is kept (richer fields)
and linked; title/done/due are merged THREE ways against the plugin's
baseline `notes_task.text/done/due`: only Tasks changed a field → Tasks
wins; only Notes changed it → Notes wins; both changed, or an empty legacy
baseline text → Notes wins (reported as a conflict / no baseline); every
decision reported.  `seen_*` = the note line's values, so the fields Tasks
won are pending and Notes' first pull rewrites the lines.  Deletions merge
three ways too: deleted in Tasks only (the line live) → linked to the
tombstone with `seen_deleted = 0`, so Notes' first pull unmarks the line;
removed in Notes only (the mirror live) → the mirror is tombstoned with
its live subtasks (`SHARED_DB_SQL_TOMBSTONE_WHERE`) and linked with
`seen_deleted = 1`.  A Tasks-won title a note line cannot hold → Notes
wins that field.  Leftovers
dropped from the output; `action_uid_seq` carried over; `shared_db_check`
run at the end; counts reconciled in the report.  Tested on fixtures made by the CURRENT
(pre-change) builds' seeders plus hand-made legacy fixtures.

## Decisions of fix round A (2026-10-12, validator findings)

Recorded here because the apps and the skill must follow them:
status constants and the shared SQL fragments (`SHARED_DB_SQL_UNTICK_STATUS`,
`SHARED_DB_SQL_ACTION_PENDING`); constants the apps had duplicated now in
shared_db.h (`SHARED_DB_POLL_SECONDS`, `SHARED_BACKUP_POLL_MIN`,
`SHARED_BACKUP_INTERVAL_MIN_MAX` / `_STEP`); backup-policy and check helpers
(`shared_backup_policy_get`, `shared_db_set_backup_dir`,
`shared_db_check_summary`, `shared_db_check_file`); `change_rev` +
`shared_db_rev` so apps refresh only on their own data; subtasks
tombstoned with a Notes-born parent; atomic creation (0-byte / schema-less
files refused); the crash-safe backup scheme with UTC names, a lease and
the default directory beside the open file; the migration's three-way
merge, `due_time` reset and read-only copy command.  The schema stays
version 100 (no file existed yet, so it changed in place).

## Decisions of fix round C (2026-10-13)

- `shared_db_poll(db, &changed, &rev_tasks, &rev_notes, err)` replaces the
  separate `shared_db_changed` + `shared_db_rev` reads in the apps' poll
  and after-commit rebase (one read snapshot; see the header for use).
- `SHARED_DB_SQL_TOMBSTONE_WHERE(id)` and `SHARED_DB_NOTE_DEFAULT_TITLE`
  ("New Note", from Notes' `ON_DEFAULT_NOTE_TITLE`) live in shared_db.h;
  `SHARED_DB_NOTE_VISIBLE_SQL` is spelled `trashed = 0 AND …` like the
  references.  `SHARED_DB_BACKUP_STALE_SEC` became `SHARED_DB_TMP_STALE_SEC`
  (also used for stale `.<name>.new-XXXXXX` creation leftovers, swept at
  creation).  Creation and backup publishing share one link-or-
  `renamex_np(RENAME_EXCL)` helper.
- A verified backup whose pruning fails still records `backup_last_at`
  and releases the claim; the pruning error goes to `backup_last_error`.
- The migration merges deletions three ways (above) and refuses inputs
  (columns included) before creating any file.
- Known edge case N1 accepted (see "Subtasks go with their Notes-born
  parent").

## Work packages

| # | Package | Where | Depends |
|---|---|---|---|
| 0 | Shared module, schema, tests | `shared_data` main | — |
| 1 | Tasks on the shared module | `tasks` shared-db | 0 |
| 2 | Notes on the shared module | `notes` shared-db | 0 |
| 3 | Skill | `shared_data` worktree `wp3-skill` | 0 |
| 4 | Migration tool | `shared_data` worktree `wp4-migrate` | 0 |
| 5 | Remove Notes' CLI | `notes` shared-db | 2 |
| 6 | Independent validation | all | 1–5 |
| 7 | Live migration | owner-approved | 6 |

Each package commits as it goes; the lead commits/tags between packages
(`wpN-done`) for easy restoration.
