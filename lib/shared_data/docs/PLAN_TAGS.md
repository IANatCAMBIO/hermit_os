# Plan: one tag system for Notes and Tasks (schema 200)

**A historical record.**  The work it plans is done and the schema has moved
on (now 211): since 201 a task may have no tag, and a note's Tags field has
given way to the `#word` tags of its tag line.  Where this file and the code
differ, the code, `../README.md` and
`../../../apps/hermit_db/skill/reference/SCHEMA.md` are right.

Notes loses its folders and Tasks its lists for good: every note and every
task lives in one store per app, organised by ONE shared set of tags.  The
schema is rebuilt (version 200) without the old organising tables and
columns, and one migration takes a live version-100 file there.

## Decisions (agreed)

| Topic | Decision |
|---|---|
| Shared tags | One `tags` table for both apps: name (never renamed, compared case-insensitively), emoji (shared), a favorite flag PER APP. |
| A note's tags | Its Tags field (metadata) PLUS every `#word` tag in its text.  Typing `#word` adds it; a tag present as `#word` in the text cannot be taken off in the field while the text has it.  Notes may have no tags. |
| A task's tags | As today: at least one, enforced by the schema. |
| Folders → tags | Every folder on a note's path becomes a tag on it (`Sage/Deployments/Summit` → Sage, Deployments, Summit).  All tags are equal: no primary tag, no nesting. |
| Lists → tags | As the 102 step did: the list's name (with its emoji) and its group's name. |
| Context | Dropped everywhere.  The migration writes each live action item's folder into its title once (`Summit - rerun the reports`) unless the title already starts with it; from then on titles are the user's. |
| AI mode | Dropped (per-folder Project/Custom).  Summaries use the Normal prompt. |
| Favorites | Per app.  Notes gets the Tasks design: views + tags sidebar, full-width Favorites bar, Edit Tag (emoji, favorite). |
| Export | Flat: one file per note in one folder; Markdown starts with a `tags:` line, HTML lists the tags at the top. |
| Trash | Notes keep the trashed flag.  A note inside a trashed folder becomes a trashed note; Restore puts a note back with its tags.  Folder trash, folder restore and drag-out-of-Trash-to-folder go. |
| migrate_shared | Retired (deleted). |
| Migration path | ONE step, 100 → 200.  Versions 101 and 102 never left this branch: their steps are deleted, and a 101/102 file (a dev sandbox) is refused — reseed it. |

Consequence to note: a tag lives while a note (trashed or not) or a live
task carries it.  Each app's sidebar lists the tags ITS items carry (a tag
only Tasks uses does not clutter Notes' sidebar); completion in either app
offers every tag, so the vocabulary is shared.

## Schema 200

Changed or new (everything else — attachments, sync_state, gcal_*,
note_task, action_uid_seq, shared_settings, change_rev — is unchanged):

```sql
CREATE TABLE tags (
  id             INTEGER PRIMARY KEY AUTOINCREMENT,   -- never reused
  name           TEXT NOT NULL UNIQUE COLLATE NOCASE CHECK (trim(name) <> ''),
  emoji          TEXT NOT NULL DEFAULT '',
  favorite_tasks INTEGER NOT NULL DEFAULT 0,
  favorite_notes INTEGER NOT NULL DEFAULT 0);
CREATE TABLE note_tags (
  note_id  INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
  tag_id   INTEGER NOT NULL REFERENCES tags(id)  ON DELETE CASCADE,
  in_field INTEGER NOT NULL DEFAULT 0,   -- given in the Tags field
  in_text  INTEGER NOT NULL DEFAULT 0,   -- a #word in the note's text
  PRIMARY KEY (note_id, tag_id), CHECK (in_field <> 0 OR in_text <> 0))
  WITHOUT ROWID;
CREATE TABLE task_tags (
  task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  tag_id  INTEGER NOT NULL REFERENCES tags(id)  ON DELETE CASCADE,
  PRIMARY KEY (task_id, tag_id)) WITHOUT ROWID;
CREATE INDEX idx_note_tags_tag ON note_tags(tag_id, note_id);
CREATE INDEX idx_task_tags_tag ON task_tags(tag_id, task_id);
```

- `tasks` loses `list_id`, `pinned` and `idx_tasks_list` (the views
  sort on an expression no index serves, so none replaces it).  `notes`
  loses `folder_id` and `sort_order`; new
  `idx_notes_live(updated_at) WHERE trashed = 0`.
- Dropped: `lists`, `list_groups`, `folders`, the old `tags`/`note_tags`,
  `task_tag_names`, view `trash_folder_ids`.
- View `action_items_ctx` becomes `action_items` (note_id, ord, text,
  done, due, uid, updated_at, visible) — no folder, no context.
- `SHARED_DB_NOTE_VISIBLE_SQL` becomes `trashed = 0`.
- Triggers (every writer):
  - `tags_prune_note` / `tags_prune_task` — after a link row goes, the
    tag goes when neither table names it;
  - `task_tags_tombstone`, `task_tags_keep_one` — unchanged rules, on
    the new tables;
  - `note_task_action_tag` — a task Notes writes is tagged "Action
    Items" (❗);
  - change revisions: `note_tags` → notes, `task_tags` → tasks, `tags`
    → BOTH (an emoji edited in Tasks redraws Notes).
- Invariants (`shared_db_check`, mirrored by `dbcheck.py`): the two list
  invariants go; new: a live task without a tag; a tag no note or task
  carries.  (A `note_tags` row with neither flag cannot exist: a CHECK.)
- `task_tags_revive`: a task revived without a tag (Notes' undo brings an
  item back with its subtasks, whose tags the tombstone took) gets the
  action tag, so no writer leaves a live task untagged.

## The migration (100 → 200)

Runs in `shared_db.c` on the first read-write open, as one unit:

1. **Backup first.** A verified copy (`VACUUM INTO` + check, the module's
   backup scheme) into the backup folder, named for the migration.  No
   backup, no migration: the open fails with that message.
2. `PRAGMA foreign_keys = OFF` (it cannot change inside a transaction),
   then `BEGIN IMMEDIATE`; stamps read again.
3. **Tags**, by case-insensitive name, earlier source winning the
   spelling and emoji: list names (+ emoji), list-group names, folder
   names along every note's path (+ folder emoji), Notes' `#word` tags,
   "Action Items" when a live Notes item exists.
4. **Links**: `note_tags` — old `#word` links (`in_text`), every folder
   on the note's path (`in_field`); `task_tags` — list and group tags of
   live tasks, the action tag of live Notes items, "Untagged" for any
   live task left without one.
5. **Trash**: every note inside a trashed folder subtree gets
   `trashed = 1`.
6. **Action titles** (C, inside the transaction — SQLite cannot case-fold
   Unicode): each live Notes item whose note sits in a folder gets
   `title = <folder> - <title>` unless the title already starts with the
   folder name (case-folded) and `-`/`:`; `updated_at` stamped,
   `note_task.seen_title` left alone, so Notes' ordinary pull rewrites the
   `!` line in the note (the path every Tasks rename takes).
7. **Rebuild** `tasks` and `notes` without the dropped columns (create
   new, copy, drop, rename — ids kept, so `note_task`, `attachments`,
   `gcal_task` stay valid); top-level task positions renumbered into one
   order (lists by name, each list's order kept).
8. Drop the old tables and view; create the new triggers, indexes, view.
9. `PRAGMA foreign_key_check` and `integrity_check` must come back
   empty, else ROLLBACK; `user_version = 200`; COMMIT; foreign keys back
   on.
10. Report: the counts the migration moved, logged once.

Dev data only, ever.  Tested on fixtures built by both apps' seeds at
version 100 (folders nested and trashed, lists and groups, #tags, Notes
items with and without folders, prefixed titles, Unicode names, duplicate
names across branches) — never on the owner's file.

## Work packages, in order

Each lands as commits on the `tags` branch of its repo; the three branches
merge and install together (a 200 file is refused by an older app).

**WP1 — shared_data** (this repo)
- `shared_db.c/.h`: SCHEMA_SQL at 200, the migration (with the backup and
  the C step), triggers, view, constants, invariants; delete the 101/102
  steps and `shared_db_schema_sql`.
- `tests/test_shared_db.c`: schema, triggers, every migration rule on a
  synthetic 100 file, the backup-before-migrate, rollback on a bad file.
- Delete `migrate/` and its Makefile targets and docs.
- Skill: `notes_lib.py` (no folders: `new --tag`, `tag`/`untag` on the
  field; action items without a list; share-aware tags), `shared_db.py`,
  `dbcheck.py`, `import_apple_notes.py` (Apple folders → tags), SKILL.md,
  SCHEMA.md, RECIPES.md (by-tag recipes replace folder/context ones),
  FIRST_AID.md; skill tests.
- README, BUILD, PLAN.md.

**WP2 — Tasks**
- `db.c/.h`: the `tags` table and `favorite_tasks`; `task_create`
  without a list; tag lists only tags a live task carries; completion
  from all tags.
- Remove the note context: `Task.context`, `task_display_title`'s prefix,
  `TASK_CFG_NOTE_CONTEXT` and its Settings box, search matching, the
  rows' context.
- Tests, seed, ui-check, docs.

**WP3 — Notes core**
- Match the skill's notes_lib.py (written first, in WP1): a Tags-field
  change touches only `in_field` and does NOT stamp `updated_at`; a
  content save rewrites only `in_text`; a new task appends to the one
  top-level order; tag names from the text resolve to an existing tag's
  spelling.
- `db.c/.h`: delete the folder API (~20 functions); notes without
  folders; tags: field + text sources (`in_field`/`in_text`), the text
  save touching only `in_text`, the field touching only `in_field`; tag
  emoji and `favorite_notes`; tag counts; trash without folders.
- `serialize.c`, `export.c` (flat, tags in the file), `search_job`
  (scope = a tag), `action_sync.c` (refresh on the tasks revision too:
  tags are both apps'), `app_core`, drop AI mode.
- `tools/dev_seed.c` (tags instead of the folder tree), core_api_test,
  lifted_logic_test.

**WP4 — Notes UI**
- Sidebar as in Tasks: Pinned, All Notes, Action Items, then tags; Trash
  last.  Edit Tag (emoji, favorite).  Favorites bar.  The note editor's
  Tags field (shared with the `#word` rule).  Delete the folder
  commands, prompts, drags, Info dialog, Path column (→ Tags column),
  Context column, the AI-mode settings text.
- ui_smoke_test, INTERFACES.md, GTK_PORTING_MAP notes, README, BUILD.

**WP5 — Together**
- A version-100 fixture from both seeds, migrated, then Notes' and
  Tasks' full suites and ui-checks against it; timing of the migration on
  a large synthetic file (thousands of notes, hundreds of folders).
- A list of what to click by hand.
- Install: back up, install both apps from the merged branches, open
  either once.

## Risks and how they are covered

- **Data loss in the rebuild** — backup first, one transaction,
  foreign-key and integrity checks before COMMIT, ids preserved, the rule
  set tested piece by piece on fixtures.
- **The two apps disagreeing on tags** — every lifetime rule is a
  trigger, so neither app (nor the skill) can prune the other's tags.
- **Stale sidebars** — `tags` bumps both revisions; Notes also listens
  to the tasks revision for tag changes.
- **Tag names Notes cannot type inline** (spaces, "..", "2024") — they
  live in the Tags field; only `#word` tags need the inline rule.
- **Size** — ~1,500 lines in shared_data and the skill, ~2,000–2,600 in
  Notes (60 % deletion), a few hundred in Tasks; the packages build and
  test on their own before the next starts.

## Status (2026-10-15)

Done, each on its repository's `tags` branch, every suite green:
shared_data `dd0331e` (WP1), tasks `5c9f34c` (WP2), notes `eb38322`
(WP3 + WP4: the core and UI land together, so the app builds at every
commit).  Notes needed no extra refresh on the tasks revision: a change to
a `tags` row moves both revisions, and `task_tags` is Tasks' own.

WP5, on a generated version-100 file (3,000 notes with real blobs, 300
folders nested to depth 5 with ten trashed subtrees, 40 lists in 8 groups,
10,144 tasks, 3,544 action items; dev data only, never the owner's):

- backup + migration through `shared_db_open_existing`: 140 ms;
- `dbcheck.py --strict` and the C `shared_db_check`: clean; 2,552 retitled
  items waiting for Notes' pull, which one `notes_lib.py sync` applied to
  1,450 notes, leaving nothing pending;
- Tasks' core over it: 42 tags, every tag's pane (22,827 rows) in 543 ms,
  All Tasks (9,482) in 8 ms; Notes' core: 24 tags' notes in 6 ms, 3,271
  action items in 3 ms, the flat export of 2,772 notes in 0.5 s.

### What to click by hand

1. Notes: the sidebar shows Pinned, All Notes, Action Items, Tags (open,
   counts with the Settings box on), Trash; a tag lists its notes.
2. Right-click a tag ▸ Edit Tag…: set an emoji and Favorite — the button
   appears in the Favorites bar; its emoji also shows in Tasks.
3. In a note: type a tag in the Tags field (completion offers Tasks' tags
   too); type `#word` in the text — it shows beside the field and cannot
   be removed from the field.
4. Drag notes onto a tag (they get it) and onto the Trash; Restore one —
   it comes back with its tags.
5. New Note with a tag selected: the note has that tag.
6. Tasks: a tag only notes carry is not in the sidebar but is offered by
   Add Tag and the Tags field; an action item's title reads as migrated
   ("Folder - title"), with no prefix added on screen.
7. Export All as Markdown: one folder, each file starting `tags:`.

### Install

1. Quit Notes and Tasks.  Make a backup (Settings ▸ Database ▸ Back Up
   Now in either app, before quitting).
2. Merge the three `tags` branches; install Tasks and Notes built from the
   merged branches (both at once: an older app refuses a 200 file).
3. Open either app once: it makes a verified backup in the backup folder
   and migrates the file; the other app then opens it as it is.
