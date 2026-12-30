# First aid — symptom → diagnosis → fix

Ground rules for every fix below:

- **Diagnose read-only first**: `python3 scripts/dbcheck.py --json` (add
  `--full` for a full integrity_check).
- **Back up before repairing**: `python3 scripts/backup.py` (prints the
  copy's path; tell the user).
- **Show the user the plan and get a yes** before any repair that changes
  more than one row or touches note content.
- **Never** delete, move, rename or truncate the database's `-wal` / `-shm`
  files (the `-wal` holds committed data); never `VACUUM` in place; never
  run `.recover` into the live file; never hard-delete notes/tasks rows.
- After the fix: `dbcheck.py` again, and report the result.

Contents: database is locked · file refused · integrity failures ·
cross-table findings (orphans, uids, seen_*, stale columns) · large WAL ·
a note will not open · Notes and Tasks disagree · restoring a backup ·
undoing a deleted item

## "database is locked" / SQLITE_BUSY

**Diagnosis.**  Another connection held the write lock longer than the
5-second busy timeout: a long write, a stuck process, or an interactive
`sqlite3` shell left inside `BEGIN`.  `lsof "$DB" "$DB-wal"` lists the
processes with the file open.

**Fix.**  Find and end the long transaction (COMMIT/ROLLBACK the forgotten
shell, quit the stuck tool); then retry — the scripts wrote nothing (every
command is one transaction that either commits or rolls back).  Keep your
own transactions short: no user prompts or network calls inside `BEGIN
IMMEDIATE`.  Do not "fix" it by deleting `-wal`/`-shm` or by copying the
file.

## The file is refused

The scripts use the apps' own wording (the shared module's), so the same
file gets the same message everywhere.

| message | meaning | fix |
|---|---|---|
| `is not a shared database (no application_id, user_version N, M schema objects) — an old tasks.db or notes.db is never opened as a shared database` | an old `tasks.db` / `notes.db`, or the wrong path | `scripts/shared_db.py path` shows which file and why; never stamp a file by hand |
| `is a shared database at schema version N; this build opens only version 212` | N = 100, or 200 to 211: no app built for 212 has opened it yet — any of them (Hermit OS Database Manager, Notes, Tasks, Browser, Pomodoro) backs it up and migrates it; N > 212: written by a newer app build; N = 101 or 102: an unreleased development file | 100, 200 to 211: open one of the apps once; newer: use the matching scripts/app; 101/102: reseed that sandbox.  Never edit `user_version` |
| `belongs to another application (application_id 0x…)` | a different program's SQLite file | wrong path |
| `has no schema and no stamps; a shared database is always created complete` | an empty SQLite file another program made, or one that was emptied | Hermit OS Database Manager creates the file atomically, so this is never theirs: find out where it came from; never stamp it.  To start fresh, point the apps at a path where no file exists |
| `is an empty (0-byte) file` | truncated or pre-created by something | as above — leave it, report it; restore a backup if the data was there |
| `does not exist but …-wal does and is not empty` | the database was moved or deleted without its log | put the file back beside its `-wal`, or (apps quit) move the `-wal` and `-shm` aside TOGETHER; never delete them |
| `does not exist; only the apps create the shared database` | nothing there yet | start Hermit OS Database Manager, the one app that creates it (scripts never do) |
| `cannot be read as a database` | not an SQLite file (or encrypted / badly damaged) | wrong path, or see integrity failures below |
| `is on a network volume (…)` / `is inside ~/…, a cloud-synced folder` / `cannot examine the volume holding …` | WAL locking is unsafe there, or the volume could not be checked | with ALL the apps quit, copy the file to a local folder, then point the apps at it (write its absolute path, one line, to `location` in the Hermit OS folder) |
| `is in journal_mode "delete", not WAL` | e.g. a backup copy opened directly | let an app open it once (it switches to WAL) |

## integrity_check / quick_check failures, "database disk image is malformed"

**Diagnosis.**  dbcheck `integrity` findings, or SQLite errors
`SQLITE_CORRUPT` / `NOTADB`.  Stop writing.

**Fix.**
1. Ask the user to quit Notes, Tasks, Browser and Hermit OS Database
   Manager (the scripts cannot check this; ask).
2. Preserve the evidence: copy the damaged file AND its `-wal` and `-shm`
   (if present) together to a safe folder — copies, not moves.
3. Prefer restoring the newest backup that passes
   `dbcheck.py --db BACKUP --full` (an info-level `journal_mode` note
   is normal on a backup copy) — see Restoring a backup.
4. If the latest data matters more than the backup, salvage into a NEW
   file and inspect it before anything uses it:
   ```sh
   sqlite3 COPY_OF_DAMAGED.db ".recover" | sqlite3 RECOVERED.db
   sqlite3 RECOVERED.db "PRAGMA application_id; PRAGMA user_version;"
   python3 scripts/dbcheck.py --db RECOVERED.db --full
   ```
   `.recover` keeps the stamps when it can read page 1; if they are
   missing, stop and report — do not stamp a file by hand.  Then install
   it as a backup is restored (Restoring a backup safely).

## Cross-table findings (dbcheck kinds)

Back up first; each fix is one short write transaction.

| kind | what it means | fix |
|---|---|---|
| `note_task_task` / `foreign_key` on note_task | a task row was hard-deleted (purged) under a link | delete the link row: `DELETE FROM note_task WHERE uid = :uid` (the trigger finds nothing to tombstone); then `notes_lib.py resave NOTE` re-creates a task for the line |
| `note_task_note` | the note row is gone | `DELETE FROM note_task WHERE uid = :uid` (tombstones the task) |
| `uid_seq` | `action_uid_seq.next` is not above every uid | `UPDATE action_uid_seq SET next = MAX(next, (SELECT COALESCE(MAX(uid), 0) + 1 FROM note_task), :largest_blob_uid + 1) WHERE id = 1` (dbcheck's message gives the largest blob uid) |
| `uid_unlinked` / `uid_missing` | a line has a uid without a row / no uid yet | `notes_lib.py resave NOTE` (the save creates the task) |
| `uid_twice` | two notes carry the same uid (a blob copied between notes) | `notes_lib.py resave SECOND_NOTE --renumber UID…` gives that note's lines new uids and tasks; never resave without `--renumber` here (the two notes would steal the row from each other) |
| `uid_wrong_note` | the row says another note | `notes_lib.py resave NOTE` (re-links the row to the note whose line it is) |
| `line_missing` | a live linked task (that Notes knows as live) whose line is not in its note | do NOT tombstone it on sight.  First check: is the note open in the Notes editor with unsaved text (ask; the line may come back on its save)?  Is the line in ANOTHER note (search `body_text` for the title — then it is a `uid_wrong_note` / copy case, `resave` that note)?  Does the task carry Tasks-only work (notes, subtasks, priority, recurrence) the user would lose?  Then ask the user: the item is gone → tombstone it the way Notes does, subtasks included (`UPDATE tasks SET deleted = 1, updated_at = strftime('%s','now') WHERE (id = :task_id OR parent_id = :task_id) AND deleted = 0; UPDATE note_task SET seen_deleted = 1 WHERE uid = :uid`); the item should stay → put a line back with `notes_lib.py action-add NOTE TEXT` (a new task; move the old task's Tasks-only fields over if wanted, then tombstone it as above) |
| `seen_mismatch` | a line differs from its seen_* baseline (a write bypassed the save) | the LINE is right: `notes_lib.py resave NOTE` (pushes it to the task). The TASK is right: set seen_* to the line's current values (`UPDATE note_task SET seen_title = :line_text, seen_done = :line_done, seen_due = :line_due WHERE uid = :uid`), then `notes_lib.py sync --note NOTE` (pulls the task into the line) |
| `title` / `body_text` | stale derived columns (search sees old text) | `notes_lib.py resave NOTE` |
| `note_tags` (warning) | the note's tag links differ from the `#tags` in its text | `notes_lib.py resave NOTE --tags` |
| `blob` | the content cannot be decoded (or could not be checked) | see "A note will not open"; that note's lines are not checked (no `line_missing` for it) |
| `blob_normalized` (warning) | readable content the app would store as different bytes on its next save | nothing, or `resave` |
| `file_missing` | the content names a `note_file` row (a picture, an attached file) that does not exist or is another note's | the bytes are gone: restore the row from the newest backup that has it (`INSERT INTO note_file SELECT * FROM b.note_file WHERE id = :id`, the backup attached as `b`), or remove the picture / file from the note in Notes |
| `file_unnamed` (warning) | a `note_file` row of the note that nothing in its content names | nothing: Notes' launch sweep deletes it; a crash or an aborted save left it |
| `file_row_zero` | a stored blob's picture names row 0 | the save was bypassed: `notes_lib.py resave NOTE` cannot recover the bytes — restore the note's content from a backup |
| `image_not_png` (warning) / `file_size` | a picture's row does not hold a PNG / a row's `size` is not `length(data)` | written outside the apps: fix or restore the row; `UPDATE note_file SET size = length(data) WHERE id = :id` for the size alone |
| `line_of_tombstone` (warning) | a line is back whose task Notes tombstoned | the next save of that note revives it (`resave NOTE`) |
| `change_rev` | a `change_rev` row is missing | report it; the apps cannot tell what changed without it (do not invent revs) |
| `pending_pull` / `pending_delete` (info) | task changes Notes has not applied yet | normal; `notes_lib.py sync` applies them now |
| `subtask_parent` / `subtask_depth` | Tasks' own invariants | report to the user; Tasks owns these rows |
| `tag_unused` | a tag no note and no task carries (the schema deletes a tag with its last link, so a row was written without one) | report to the user |

## The `-wal` file is large

**Diagnosis.**  The WAL grows while readers keep old snapshots open and
shrinks back at checkpoints; a few MB to tens of MB is normal.  It holds
COMMITTED data that is not yet in the main file.

**Fix.**  Usually nothing.  If it is very large and the apps are idle:
`sqlite3 "$DB" "PRAGMA wal_checkpoint(PASSIVE);"` — PASSIVE only (it never
waits for or disturbs other connections).  Never delete the `-wal`.

## A note will not open / "cannot be read"

**Diagnosis.**  dbcheck `blob` finding: the content is malformed
(truncated, a record from a newer format).  The app refuses to edit it, so
nothing overwrites it.

**Fix.**  Restore that note's content from the newest backup that has it
readable (the backup's other rows stay untouched):
```sql
ATTACH '/path/to/backup.db' AS b;
BEGIN IMMEDIATE;
UPDATE notes SET content = (SELECT content FROM b.notes WHERE id = :note_id)
WHERE id = :note_id;
COMMIT;
DETACH b;
```
then `notes_lib.py resave NOTE` (titles, items and seen_* follow) and
dbcheck.  Check with `python3 scripts/bnbf.py doc FILE` on the backup's
blob first.

## Notes and Tasks disagree

- An item's line in the note shows an old title / done / due while the
  task is changed: Notes applies it within about a second when running,
  else at its next launch; `notes_lib.py sync` does it now.  The recipe
  `pending_sync` (RECIPES.md) lists what is waiting.
- A title Notes cannot show (blank; holding a line break — `\n`, `\r`,
  U+2029 —, a NUL or bytes that are not UTF-8; ending in `due <date>`) is
  refused by the line; the save then writes the line's text back to the
  task — rename it to a valid one.
- A task edited in Tasks while its note is OPEN in the Notes editor is
  merged live by Notes.  A CONTENT change made by `notes_lib.py` (`sync`
  included) to a note open in the editor is not overwritten silently:
  Notes sees the outside change and keeps it unless the user picks "Keep
  Mine" (which writes the editor's text over it).  Avoid putting the user
  in that spot: close that note (or quit Notes) before content changes
  or a `sync` of it.

## Restoring a backup safely

A restore replaces the database IN PLACE: the file keeps its path, so the
apps need no repointing, and the file it replaces is moved aside, never
overwritten or deleted.

1. Ask the user to quit Notes, Tasks and Browser.
2. Pick the backup: files `shared_data-YYYYMMDD-HHMMSSZ[_NN].db` in the
   backup folder (`backups/` beside the database file unless
   `shared_settings.backup_dir` says otherwise); the time in the name is
   UTC.  Ignore `.in-progress-XXXXXX` directories — unfinished copies, not
   backups.  Verify it: `python3 scripts/dbcheck.py --db BACKUP --full`
   (an info-level `journal_mode` note is normal for backup copies).
3. Preferred: the user presses **Restore from Backup…** in Hermit OS
   Database Manager's window (or its menu) and chooses that file.  The
   app backs the current file up, carries the backup settings over,
   refuses while any process has the file open, moves the current file
   with its `-wal` / `-shm` into a `pre-restore-YYYYMMDD-HHMMSSZ` folder
   beside it, and puts the copy in its place.  Health shows Restoring…
   and then the check of the restored file; a refusal or a failure comes
   up in a panel.
4. Only when the app cannot run, by hand — Hermit OS Database Manager
   quit too (it holds the file open), `scripts/backup.py` run first:
   ```sh
   DB="$(python3 scripts/shared_db.py path | cut -f1)"
   A="$(dirname "$DB")/pre-restore-$(date -u +%Y%m%d-%H%M%SZ)"
   lsof -- "$DB" "$DB-wal" "$DB-shm"    # must print nothing
   mkdir "$A" && for s in "" -wal -shm -journal; do
     [ -e "$DB$s" ] && mv "$DB$s" "$A/"
   done
   cp "BACKUP" "$DB"
   ```
   Move the `-wal` and `-shm` WITH the file, never leave them beside the
   new one.  A hand restore keeps the backup's own backup settings
   (folder, interval): check them in the app's Settings afterwards.
5. Start one app (it switches the copy to WAL and migrates an older
   one), then run `dbcheck.py`.  Changes made after the backup are not in
   it — say so, and say where the `pre-restore-…` folder is: restoring
   the file in it is the way back.

## Undoing a deleted item

A task deleted in Tasks unmarked its line in the note (the `!` dropped,
the text kept) and its `note_task` row is gone, so un-tombstoning the old
task does not relink it.  Make it an item again from the note side —
`notes_lib.py action-add NOTE TEXT [--due DATE]` — which creates a new
task (the old line can stay as plain text, or the user deletes it in
Notes); copy any Tasks-only fields (notes, priority) from the old row if
the user wants them.
