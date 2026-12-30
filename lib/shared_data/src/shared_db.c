/* ===========================================================================
 * shared_db.c — the one SQLite file Notes, Tasks and Browser share (implementation)
 *
 * See shared_db.h for the contract.  Every function here reports failure
 * through its return value and an optional malloc'd error string; nothing
 * aborts and nothing logs.
 * =========================================================================== */

/* realpath, statfs, getpwuid, strdup, gmtime_r, fsync, mkdtemp,
 * renamex_np under -std=c11.                                                */
#define _DARWIN_C_SOURCE

#include "shared_db.h"
#include "shared_db_internal.h"

#include <CoreFoundation/CoreFoundation.h>

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <unistd.h>

/* Folders, relative to the home directory, whose contents a sync daemon
 * may replace underneath an open SQLite connection.                         */
static const char *const cloud_folders[] = {
    "Library/Mobile Documents",
    "Library/CloudStorage",
    "Dropbox",
    "Google Drive",
};

/* ===========================================================================
 * The schema (version 212)
 *
 * Notes and Tasks organise their items by ONE shared set of tags; there
 * are no lists and no folders.  The tables whose shape the 100 → 200
 * migration rebuilds (tasks, notes, tags and the two link tables) are
 * written once, as macros taking the table's name, and serve both the new
 * file (SCHEMA_SQL) and the migration (which builds them under a
 * temporary name beside the old ones).  Everything created after the data
 * is in place — indexes on rebuilt tables, the view, every trigger — is
 * LATE_SQL, run last by both.  What a LATER version added (note_file,
 * cal_note, task_completion, task_pomodoro and the recurring-tag triggers) is its own
 * macro, run by SCHEMA_SQL and by the migration step that introduced it,
 * never by LATE_SQL: a file brought up from 100 reaches those steps too.
 * The Browser app's tables (BROWSER_SQL, since 208; BROWSER_AUTOFILL_SQL,
 * since 209) are such macros; the 209 → 210 step rebuilds browser_bookmark
 * from BROWSER_BOOKMARK_TABLE, which BROWSER_SQL also uses, and the
 * 210 → 211 step adds browser_site's permission columns, which BROWSER_SQL
 * already has.
 * =========================================================================== */

/* change_rev names as SQL string literals, for REV_TRIGGERS.               */
#define REV_TASKS   "'" SHARED_DB_REV_TASKS "'"
#define REV_NOTES   "'" SHARED_DB_REV_NOTES "'"
#define REV_BROWSER "'" SHARED_DB_REV_BROWSER "'"
#define REV_BOTH    REV_TASKS ", " REV_NOTES

#define TASKS_TABLE(name) \
    "CREATE TABLE " name " (" \
    "  id           INTEGER PRIMARY KEY," \
    "  parent_id    INTEGER REFERENCES tasks(id)," \
    "  title        TEXT    NOT NULL DEFAULT ''," \
    "  notes        TEXT    NOT NULL DEFAULT ''," \
    "  due          INTEGER NOT NULL DEFAULT 0," \
    "  status       INTEGER NOT NULL DEFAULT 0," \
    "  priority     INTEGER NOT NULL DEFAULT 0," \
    "  position     INTEGER NOT NULL DEFAULT 0," \
    "  updated_at   INTEGER NOT NULL DEFAULT 0," \
    "  deleted      INTEGER NOT NULL DEFAULT 0," \
    "  completed_at INTEGER NOT NULL DEFAULT 0," \
    "  recur_interval INTEGER NOT NULL DEFAULT 0," \
    "  recur_unit     INTEGER NOT NULL DEFAULT 0," \
    "  due_time            INTEGER NOT NULL DEFAULT " \
                          SHARED_DB_STR(SHARED_DB_TASK_DUE_TIME_DEFAULT) "," \
    "  scheduled_start    INTEGER NOT NULL DEFAULT 0," \
    "  scheduled_duration INTEGER NOT NULL DEFAULT " \
                          SHARED_DB_STR(SHARED_DB_TASK_SCHEDULED_DURATION_DEFAULT) "," \
    "  created_at         INTEGER NOT NULL DEFAULT 0" \
    ");"

/* The task columns in table order, for the migration's copy.               */
#define TASK_COLUMNS \
    "id, parent_id, title, notes, due, status, priority, position, updated_at," \
    " deleted, completed_at, recur_interval, recur_unit," \
    " due_time, scheduled_start, scheduled_duration"

#define NOTES_TABLE(name) \
    "CREATE TABLE " name " (" \
    "  id         INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  title      TEXT NOT NULL DEFAULT '" SHARED_DB_NOTE_DEFAULT_TITLE "'," \
    "  content    BLOB," \
    "  created_at INTEGER NOT NULL," \
    "  updated_at INTEGER NOT NULL," \
    "  pinned     INTEGER NOT NULL DEFAULT 0," \
    "  body_text  TEXT," \
    "  trashed    INTEGER NOT NULL DEFAULT 0" \
    ");"

/* The note columns in table order, for the migration's copy.               */
#define NOTE_COLUMNS \
    "id, title, content, created_at, updated_at, pinned, body_text, trashed"

/* A file attached to a note: the bytes live here, the note's content holds
 * only the row's id and the file's name.  The row belongs to ONE note and
 * goes with it (ON DELETE CASCADE, so deleting a note — or emptying the
 * Trash — frees its files in the same statement; a trashed note keeps
 * them).  Notes deletes the rows its content stops naming when it saves.
 * AUTOINCREMENT: an id is never reused, so a reference left in an undo
 * history or on a pasteboard can never come to mean another file.  No
 * change_rev triggers: only Notes reads the table, and every change to it
 * goes with a write to `notes`.  `size` is length(data), kept so a list of
 * attachments never reads the bytes.                                       */
#define NOTE_FILE_SQL \
    "CREATE TABLE note_file (" \
    "  id      INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  note_id INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE," \
    "  name    TEXT    NOT NULL CHECK (trim(name) <> '')," \
    "  size    INTEGER NOT NULL," \
    "  data    BLOB    NOT NULL);" \
    "CREATE INDEX idx_note_file_note ON note_file(note_id);"

/* A calendar event a note was taken for (Notes' day planner: a
 * double-click on the event opens its note, made the first time).  The
 * event is the macOS Calendar's (EventKit): its eventIdentifier, and the
 * start of the occurrence, since every occurrence of a recurring event
 * shares the identifier and each meeting gets its own note.  The row goes
 * with its note (ON DELETE CASCADE: emptying the Trash unbinds the event;
 * a trashed note keeps its row and Notes makes a new note over it).  No
 * change_rev triggers: only Notes reads the table.                        */
#define CAL_NOTE_SQL \
    "CREATE TABLE cal_note (" \
    "  event_id    TEXT    NOT NULL," \
    "  occurrence  INTEGER NOT NULL," \
    "  note_id     INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE," \
    "  PRIMARY KEY (event_id, occurrence));" \
    "CREATE INDEX idx_cal_note_note ON cal_note(note_id);"

/* One completed iteration of a recurring task (since 206).  A recurring
 * task is never Done: ticking it logs a row here — when, and the
 * occurrence it was for (the due moment, unix seconds; 0 when the task had
 * no due date) — and moves the task's due date to the next occurrence.
 * The rows go with the task (ON DELETE CASCADE); a tombstoned task keeps
 * its history until it is purged.  The change_rev triggers are Tasks',
 * like attachments': only Tasks reads the table.                          */
#define TASK_COMPLETION_SQL \
    "CREATE TABLE task_completion (" \
    "  id           INTEGER PRIMARY KEY," \
    "  task_id      INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE," \
    "  completed_at INTEGER NOT NULL," \
    "  occurrence   INTEGER NOT NULL DEFAULT 0);" \
    "CREATE INDEX idx_task_completion_task ON task_completion(task_id);" \
    REV_TRIGGERS("task_completion", REV_TASKS)

/* One pomodoro worked on a task (since 212): when it ended, and the
 * seconds of work in it.  Written by the Pomodoro app, read by Tasks
 * (shared_pomodoro.h).  The rows go with the task, like its completions.   */
#define TASK_POMODORO_SQL \
    "CREATE TABLE task_pomodoro (" \
    "  id       INTEGER PRIMARY KEY," \
    "  task_id  INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE," \
    "  ended_at INTEGER NOT NULL," \
    "  seconds  INTEGER NOT NULL CHECK (seconds > 0));" \
    "CREATE INDEX idx_task_pomodoro_task ON task_pomodoro(task_id);" \
    REV_TRIGGERS("task_pomodoro", REV_TASKS)

/* The Browser app's data (since 208), read and written by Browser alone,
 * under its own change_rev row so a second Browser process (or the skill)
 * writing is seen by the first.
 *   browser_bookmark — the bookmark tree (since 210; a flat list with a
 *     folder-name column before): one row per bookmark AND per folder.  A
 *     folder is a row whose url is '' ; every row names the folder it is
 *     in by parent_id (NULL = the top level) and sits at `position` among
 *     its siblings.  Deleting a folder takes its contents with it (ON
 *     DELETE CASCADE).  AUTOINCREMENT: an id is never reused, so a menu
 *     item or a row made for one bookmark never comes to mean another.
 *   browser_history — ONE row per URL visited, with how often and when it
 *     was first and last visited: what the address bar completes from and
 *     the History list shows.  Private windows never write here.
 *   browser_site — a choice made for one host: whether ads are blocked
 *     there (0 = the site is allowed to show them), the page zoom in
 *     percent, and (since 211) what it may use without asking
 *     (BROWSER_SITE_PERMISSION_COLUMNS).  A row exists only while a choice
 *     differs from the default. */
#define BROWSER_BOOKMARK_TABLE \
    "CREATE TABLE browser_bookmark (" \
    "  id         INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  title      TEXT    NOT NULL DEFAULT ''," \
    "  url        TEXT    NOT NULL DEFAULT ''," \
    "  position   INTEGER NOT NULL DEFAULT 0," \
    "  created_at INTEGER NOT NULL DEFAULT 0," \
    "  parent_id  INTEGER REFERENCES browser_bookmark(id) ON DELETE CASCADE);" \
    "CREATE INDEX idx_browser_bookmark_parent ON browser_bookmark(parent_id, position);"
/* browser_site's permission columns (since 211): what the site may do
 * without asking — 0 = the default Browser's Settings set for every site,
 * 1 = ask, 2 = allow, 3 = deny (SHARED_DB_SITE_*).  One macro for the new
 * table and the 210 → 211 step: SEP joins the column definitions ("," in
 * CREATE TABLE; the step adds them one ALTER at a time).                  */
#define BROWSER_SITE_PERMISSION(name) \
    "  " name " INTEGER NOT NULL DEFAULT 0 CHECK (" name " BETWEEN 0 AND 3)"
#define BROWSER_SITE_PERMISSION_COLUMNS(SEP) \
    BROWSER_SITE_PERMISSION("camera") SEP \
    BROWSER_SITE_PERMISSION("microphone") SEP \
    BROWSER_SITE_PERMISSION("screen") SEP \
    BROWSER_SITE_PERMISSION("popups")
#define BROWSER_SITE_ADD ";ALTER TABLE browser_site ADD COLUMN"

#define BROWSER_SQL \
    BROWSER_BOOKMARK_TABLE \
    "CREATE TABLE browser_history (" \
    "  id          INTEGER PRIMARY KEY," \
    "  url         TEXT    NOT NULL UNIQUE CHECK (trim(url) <> '')," \
    "  title       TEXT    NOT NULL DEFAULT ''," \
    "  visits      INTEGER NOT NULL DEFAULT 1," \
    "  first_visit INTEGER NOT NULL DEFAULT 0," \
    "  last_visit  INTEGER NOT NULL DEFAULT 0);" \
    "CREATE INDEX idx_browser_history_last ON browser_history(last_visit);" \
    "CREATE TABLE browser_site (" \
    "  host      TEXT    PRIMARY KEY CHECK (trim(host) <> '')," \
    "  block_ads INTEGER NOT NULL DEFAULT 1," \
    "  zoom      INTEGER NOT NULL DEFAULT 100," \
    BROWSER_SITE_PERMISSION_COLUMNS(",") ") WITHOUT ROWID;" \
    REV_TRIGGERS("browser_bookmark", REV_BROWSER) \
    REV_TRIGGERS("browser_history",  REV_BROWSER) \
    REV_TRIGGERS("browser_site",     REV_BROWSER)

/* Browser's form autofill (since 209).
 *   browser_address — one saved address, every part its own column in the
 *     names of the HTML autocomplete attribute's tokens it fills.
 *   browser_card — one payment card: who it is issued to, its last four
 *     digits and expiry.  The NUMBER IS NOT HERE: Browser keeps it in the
 *     macOS Keychain under the row's id, so the shared file (and its
 *     backups) never carry a card number.
 * AUTOINCREMENT on both: a Keychain item or a menu item made for one row
 * never comes to mean another.                                           */
#define BROWSER_AUTOFILL_SQL \
    "CREATE TABLE browser_address (" \
    "  id           INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  given_name   TEXT NOT NULL DEFAULT ''," \
    "  family_name  TEXT NOT NULL DEFAULT ''," \
    "  organization TEXT NOT NULL DEFAULT ''," \
    "  street       TEXT NOT NULL DEFAULT ''," \
    "  city         TEXT NOT NULL DEFAULT ''," \
    "  region       TEXT NOT NULL DEFAULT ''," \
    "  postal_code  TEXT NOT NULL DEFAULT ''," \
    "  country      TEXT NOT NULL DEFAULT ''," \
    "  email        TEXT NOT NULL DEFAULT ''," \
    "  phone        TEXT NOT NULL DEFAULT ''," \
    "  created_at   INTEGER NOT NULL DEFAULT 0);" \
    "CREATE TABLE browser_card (" \
    "  id         INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  holder     TEXT    NOT NULL DEFAULT ''," \
    "  last4      TEXT    NOT NULL CHECK (length(last4) = 4)," \
    "  exp_month  INTEGER NOT NULL CHECK (exp_month BETWEEN 1 AND 12)," \
    "  exp_year   INTEGER NOT NULL CHECK (exp_year BETWEEN 2000 AND 2199)," \
    "  created_at INTEGER NOT NULL DEFAULT 0);" \
    REV_TRIGGERS("browser_address", REV_BROWSER) \
    REV_TRIGGERS("browser_card",    REV_BROWSER)

/* One tag of both apps.  The name is never changed and compares
 * case-insensitively; the emoji is shared; each app has its own favorite
 * flag.  AUTOINCREMENT: an id is never reused, so state an app keeps
 * under a tag's id (a saved order) never applies to a later tag.           */
#define TAGS_TABLE(name) \
    "CREATE TABLE " name " (" \
    "  id             INTEGER PRIMARY KEY AUTOINCREMENT," \
    "  name           TEXT NOT NULL UNIQUE COLLATE NOCASE" \
    "                 CHECK (trim(name) <> '')," \
    "  emoji          TEXT NOT NULL DEFAULT ''," \
    "  favorite_tasks INTEGER NOT NULL DEFAULT 0," \
    "  favorite_notes INTEGER NOT NULL DEFAULT 0);"

/* A note's tags are the #word tags of its text (in_text).  in_field is the
 * Tags field the move from folders fills (every folder on a note's path);
 * Notes writes those into the text at launch and clears them.  A row with
 * neither has no reason to exist.                                          */
#define NOTE_TAGS_TABLE(name, tags) \
    "CREATE TABLE " name " (" \
    "  note_id  INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE," \
    "  tag_id   INTEGER NOT NULL REFERENCES " tags "(id) ON DELETE CASCADE," \
    "  in_field INTEGER NOT NULL DEFAULT 0," \
    "  in_text  INTEGER NOT NULL DEFAULT 0," \
    "  PRIMARY KEY (note_id, tag_id)," \
    "  CHECK (in_field <> 0 OR in_text <> 0)) WITHOUT ROWID;"

#define TASK_TAGS_TABLE(name, tags) \
    "CREATE TABLE " name " (" \
    "  task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE," \
    "  tag_id  INTEGER NOT NULL REFERENCES " tags "(id) ON DELETE CASCADE," \
    "  PRIMARY KEY (task_id, tag_id)) WITHOUT ROWID;"

/* The three triggers that raise the change_rev rows `revs` (REV_TASKS,
 * REV_NOTES or REV_BOTH) on every INSERT, UPDATE and DELETE of `table`.    */
#define REV_TRIGGERS(table, revs) \
    REV_TRIGGER(table, revs, "ins", "INSERT") \
    REV_TRIGGER(table, revs, "upd", "UPDATE") \
    REV_TRIGGER(table, revs, "del", "DELETE")
#define REV_TRIGGER(table, revs, tag, event) \
    "CREATE TRIGGER change_rev_" table "_" tag " AFTER " event " ON " table \
    " BEGIN UPDATE change_rev SET rev = rev + 1 WHERE name IN (" revs "); END;"

/* The tag no link row names any more goes: run after a note_tags or a
 * task_tags row is deleted (`tag` is OLD.tag_id).                          */
#define PRUNE_TAG(tag) \
    "  DELETE FROM tags WHERE id = " tag \
    "   AND NOT EXISTS (SELECT 1 FROM note_tags WHERE tag_id = " tag ")" \
    "   AND NOT EXISTS (SELECT 1 FROM task_tags WHERE tag_id = " tag ");"

/* Tag the task `task` with the action tag, made (with its emoji) when it
 * is new: the body of the two triggers that give a Notes item its tag.    */
#define ACTION_TAG(task) \
    "  INSERT OR IGNORE INTO tags (name, emoji)" \
    "   VALUES ('" SHARED_DB_ACTION_LIST_NAME "', '" SHARED_DB_ACTION_LIST_EMOJI "');" \
    "  INSERT OR IGNORE INTO task_tags (task_id, tag_id)" \
    "   SELECT " task ", id FROM tags WHERE name = '" SHARED_DB_ACTION_LIST_NAME "';"

/* Tag the task `task` with the recurring tag, made (with its emoji) when
 * it is new: the body of the triggers that give a recurring task its tag. */
#define RECUR_TAG(task) \
    "  INSERT OR IGNORE INTO tags (name, emoji)" \
    "   VALUES ('" SHARED_DB_RECUR_TAG_NAME "', '" SHARED_DB_RECUR_TAG_EMOJI "');" \
    "  INSERT OR IGNORE INTO task_tags (task_id, tag_id)" \
    "   SELECT " task ", id FROM tags WHERE name = '" SHARED_DB_RECUR_TAG_NAME "';"

/* The recurring tag, kept by the schema for every writer (since 206): a
 * live task whose recur_interval becomes nonzero carries it, one whose
 * recur_interval goes back to 0 loses it (tags_prune_task then drops the
 * tag itself when no other task carries it), and a recurring task revived
 * from a tombstone gets it back with the rest of its tags gone.           */
#define RECUR_TAG_TRIGGERS_SQL \
    "CREATE TRIGGER tasks_recur_tag_ins AFTER INSERT ON tasks" \
    " WHEN NEW.recur_interval <> 0 AND NEW.deleted = 0 BEGIN" \
    RECUR_TAG("NEW.id") \
    " END;" \
    "CREATE TRIGGER tasks_recur_tag_on AFTER UPDATE OF recur_interval ON tasks" \
    " WHEN NEW.recur_interval <> 0 AND NEW.deleted = 0 BEGIN" \
    RECUR_TAG("NEW.id") \
    " END;" \
    "CREATE TRIGGER tasks_recur_tag_off AFTER UPDATE OF recur_interval ON tasks" \
    " WHEN NEW.recur_interval = 0 AND OLD.recur_interval <> 0 BEGIN" \
    "  DELETE FROM task_tags WHERE task_id = NEW.id" \
    "   AND tag_id = (SELECT id FROM tags WHERE name = '" SHARED_DB_RECUR_TAG_NAME "');" \
    " END;" \
    "CREATE TRIGGER tasks_recur_tag_revive AFTER UPDATE OF deleted ON tasks" \
    " WHEN OLD.deleted <> 0 AND NEW.deleted = 0 AND NEW.recur_interval <> 0 BEGIN" \
    RECUR_TAG("NEW.id") \
    " END;"

/* ---------------------------------------------------------------------------
 * LATE_SQL — what both a new file and the migration create once the tables
 * hold their data: the indexes on the rebuilt tables, the view, and every
 * trigger (the migration drops all the old ones first).
 *
 * The tag rules, for every writer:
 *   - a tag exists while a note (trashed or not) or a LIVE task carries
 *     it: removing the last link row removes the tag (tags_prune_*), and
 *     tombstoning a task removes its links (task_tags_tombstone);
 *   - a task may carry no tag at all (since 201): Tasks lists it under
 *     All Tasks alone;
 *   - a task Notes writes is tagged SHARED_DB_ACTION_LIST_NAME (with
 *     SHARED_DB_ACTION_LIST_EMOJI when the tag is new);
 *   - a task revived without a tag (only Notes revives: an undo brings
 *     back an item's line, and the item's subtasks with it) gets the
 *     action tag, so a Notes-born task keeps it;
 *   - a recurring task carries SHARED_DB_RECUR_TAG_NAME while it recurs
 *     (RECUR_TAG_TRIGGERS_SQL, since 206).
 * ------------------------------------------------------------------------- */
#define LATE_SQL \
    "CREATE INDEX idx_tasks_parent ON tasks(parent_id) WHERE parent_id IS NOT NULL;" \
    "CREATE INDEX idx_tasks_due ON tasks(due);" \
    "CREATE INDEX idx_tasks_scheduled ON tasks(scheduled_start);" \
    "CREATE INDEX idx_notes_live ON notes(updated_at) WHERE trashed = 0;" \
    "CREATE INDEX idx_note_tags_tag ON note_tags(tag_id, note_id);" \
    "CREATE INDEX idx_task_tags_tag ON task_tags(tag_id, task_id);" \
    "CREATE VIEW action_items AS" \
    " SELECT nt.note_id, nt.ord, t.title AS text," \
    "  (t.status = " SHARED_DB_STR(SHARED_DB_TASK_STATUS_DONE) ") AS done," \
    "  t.due, nt.uid, n.updated_at," \
    "  (n." SHARED_DB_NOTE_VISIBLE_SQL ") AS visible" \
    " FROM note_task nt JOIN tasks t ON t.id = nt.task_id" \
    " JOIN notes n ON n.id = nt.note_id" \
    " WHERE t.deleted = 0;" \
    /* A Notes-born task tombstoned with its link takes its subtasks with \
     * it, all stamped with the same updated_at ('now' is fixed for the   \
     * statement).                                                        */ \
    "CREATE TRIGGER note_task_tombstone BEFORE DELETE ON note_task BEGIN" \
    "  UPDATE tasks SET deleted=1, updated_at=strftime('%s','now')" \
    "   WHERE " SHARED_DB_SQL_TOMBSTONE_WHERE("OLD.task_id") ";" \
    " END;" \
    "CREATE TRIGGER note_task_action_tag AFTER INSERT ON note_task" \
    " WHEN (SELECT deleted FROM tasks WHERE id = NEW.task_id) = 0 BEGIN" \
    ACTION_TAG("NEW.task_id") \
    " END;" \
    "CREATE TRIGGER task_tags_revive AFTER UPDATE OF deleted ON tasks" \
    " WHEN OLD.deleted <> 0 AND NEW.deleted = 0" \
    "  AND NOT EXISTS (SELECT 1 FROM task_tags WHERE task_id = NEW.id) BEGIN" \
    ACTION_TAG("NEW.id") \
    " END;" \
    "CREATE TRIGGER task_tags_tombstone AFTER UPDATE OF deleted ON tasks" \
    " WHEN NEW.deleted <> 0 BEGIN" \
    "  DELETE FROM task_tags WHERE task_id = NEW.id;" \
    " END;" \
    "CREATE TRIGGER tags_prune_note AFTER DELETE ON note_tags BEGIN" \
    PRUNE_TAG("OLD.tag_id") \
    " END;" \
    "CREATE TRIGGER tags_prune_task AFTER DELETE ON task_tags BEGIN" \
    PRUNE_TAG("OLD.tag_id") \
    " END;" \
    REV_TRIGGERS("tasks",       REV_TASKS) \
    REV_TRIGGERS("attachments", REV_TASKS) \
    REV_TRIGGERS("note_task",   REV_TASKS) \
    REV_TRIGGERS("task_tags",   REV_TASKS) \
    REV_TRIGGERS("notes",       REV_NOTES) \
    REV_TRIGGERS("note_tags",   REV_NOTES) \
    REV_TRIGGERS("tags",        REV_BOTH)

/* ---------------------------------------------------------------------------
 * SCHEMA_SQL — the current schema (SHARED_DB_SCHEMA_VERSION), run once, on
 * a new file, inside the BEGIN IMMEDIATE that stamps it.  An existing file
 * at an older version gets there through `migrations` instead.  The plain
 * CREATE (no IF NOT EXISTS) is what sqlite_master stores either way, and a
 * half-made file fails loudly instead of being completed.
 * ------------------------------------------------------------------------- */
static const char SCHEMA_SQL[] =
    TASKS_TABLE("tasks")
    "CREATE TABLE attachments ("
    "  id         INTEGER PRIMARY KEY,"
    "  task_id    INTEGER NOT NULL REFERENCES tasks(id)"
    "                     ON DELETE CASCADE,"
    "  path       TEXT    NOT NULL,"
    "  added_at   INTEGER NOT NULL DEFAULT 0);"
    "CREATE TABLE sync_state ("
    "  key   TEXT PRIMARY KEY,"
    "  value TEXT);"
    /* ---- Tasks' calendar binding (tasks/src/cal_store.c) ---- */
    "CREATE TABLE cal_task ("
    "  task_id         INTEGER PRIMARY KEY,"
    "  calendar_id     TEXT    NOT NULL,"
    "  event_id        TEXT    NOT NULL,"
    "  pushed_start    INTEGER NOT NULL,"
    "  pushed_duration INTEGER NOT NULL,"
    "  pushed_title    TEXT    NOT NULL DEFAULT '');"
    NOTES_TABLE("notes")
    "CREATE TABLE action_uid_seq ("
    "  id   INTEGER PRIMARY KEY CHECK (id = 1),"
    "  next INTEGER NOT NULL"
    ");"
    "INSERT INTO action_uid_seq (id, next) VALUES (1, 1);"
    TAGS_TABLE("tags")
    NOTE_TAGS_TABLE("note_tags", "tags")
    TASK_TAGS_TABLE("task_tags", "tags")
    /* ---- The link between them (docs/PLAN.md "Schema") ---- */
    "CREATE TABLE note_task ("
    "  uid          INTEGER PRIMARY KEY,"
    "  task_id      INTEGER NOT NULL UNIQUE REFERENCES tasks(id)"
    " ON DELETE CASCADE,"
    "  note_id      INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,"
    "  ord          INTEGER NOT NULL,"
    "  seen_title   TEXT    NOT NULL DEFAULT '',"
    "  seen_done    INTEGER NOT NULL DEFAULT 0,"
    "  seen_due     INTEGER NOT NULL DEFAULT 0,"
    "  seen_deleted INTEGER NOT NULL DEFAULT 0);"
    "CREATE INDEX idx_note_task_note ON note_task(note_id);"
    "CREATE TABLE shared_settings ("
    "  key   TEXT PRIMARY KEY,"
    "  value TEXT NOT NULL);"
    /* ---- Change revisions (shared_db_rev) ---- */
    "CREATE TABLE change_rev ("
    "  name TEXT PRIMARY KEY,"
    "  rev  INTEGER NOT NULL);"
    "INSERT INTO change_rev (name, rev) VALUES"
    " (" REV_TASKS ", 0), (" REV_NOTES ", 0), (" REV_BROWSER ", 0);"
    LATE_SQL
    NOTE_FILE_SQL
    CAL_NOTE_SQL
    TASK_COMPLETION_SQL
    RECUR_TAG_TRIGGERS_SQL
    BROWSER_SQL
    BROWSER_AUTOFILL_SQL
    TASK_POMODORO_SQL;

/* ===========================================================================
 * The migration from version 100
 *
 * Version 100 organised tasks in lists (in list groups) and notes in a tree
 * of folders, with Notes' #word tags in their own table.  To version 200:
 * every list, group and folder becomes a tag, as do the #word tags, merged
 * by case-insensitive name; tasks, notes and the tags are rebuilt without
 * the old organising columns and tables.  migrate() runs it in one
 * transaction with foreign keys off, after a verified backup, and checks
 * the result before committing.
 * =========================================================================== */

/* The new tables, built beside the old ones under a temporary name, and
 * filled.  The precedence of a tag's spelling and emoji is the order of
 * the INSERTs (INSERT OR IGNORE keeps the first): lists, list groups,
 * folders, Notes' #word tags, the action tag.  A folder's emoji is taken
 * when the name's earlier source had none.  A note gets every folder on
 * its path as a field tag (mig_note_folders: depth 0 is its own folder),
 * and keeps its #word tags as text tags; a live task gets its list's and
 * its list group's tag, a live Notes item the action tag, and a live task
 * still without a tag "Untagged".                                          */
static const char MIGRATE_100_TAGS_SQL[] =
    TAGS_TABLE("mig_tags")
    NOTE_TAGS_TABLE("mig_note_tags", "mig_tags")
    TASK_TAGS_TABLE("mig_task_tags", "mig_tags")
    "CREATE TEMP TABLE mig_note_folders AS"
    " WITH RECURSIVE up(note_id, folder_id, depth) AS ("
    "  SELECT id, folder_id, 0 FROM notes WHERE folder_id IS NOT NULL"
    "  UNION ALL"
    "  SELECT up.note_id, f.parent_id, up.depth + 1 FROM up"
    "   JOIN folders f ON f.id = up.folder_id"
    "   WHERE f.parent_id IS NOT NULL AND up.depth < 64)"
    " SELECT up.note_id, up.depth, trim(f.name) AS name, f.emoji"
    " FROM up JOIN folders f ON f.id = up.folder_id;"
    "INSERT OR IGNORE INTO mig_tags (name, emoji)"
    " SELECT trim(name), emoji FROM lists WHERE deleted = 0 AND trim(name) <> ''"
    " ORDER BY position, id;"
    "INSERT OR IGNORE INTO mig_tags (name)"
    " SELECT trim(name) FROM list_groups WHERE trim(name) <> ''"
    " ORDER BY position, id;"
    "INSERT OR IGNORE INTO mig_tags (name, emoji)"
    " SELECT name, emoji FROM mig_note_folders WHERE name <> ''"
    " ORDER BY depth DESC, note_id;"
    "UPDATE mig_tags SET emoji = (SELECT f.emoji FROM folders f"
    "  WHERE trim(f.name) = mig_tags.name AND f.emoji <> '' ORDER BY f.id LIMIT 1)"
    " WHERE emoji = '' AND EXISTS (SELECT 1 FROM folders f"
    "  WHERE trim(f.name) = mig_tags.name AND f.emoji <> '');"
    "INSERT OR IGNORE INTO mig_tags (name)"
    " SELECT trim(name) FROM tags WHERE trim(name) <> '' ORDER BY id;"
    "INSERT OR IGNORE INTO mig_tags (name, emoji)"
    " SELECT '" SHARED_DB_ACTION_LIST_NAME "', '" SHARED_DB_ACTION_LIST_EMOJI "'"
    " WHERE EXISTS (SELECT 1 FROM note_task nt JOIN tasks t ON t.id = nt.task_id"
    "               WHERE t.deleted = 0);"
    "INSERT OR IGNORE INTO mig_note_tags (note_id, tag_id, in_text)"
    " SELECT nt.note_id, m.id, 1 FROM note_tags nt JOIN tags o ON o.id = nt.tag_id"
    " JOIN mig_tags m ON m.name = trim(o.name);"
    "INSERT INTO mig_note_tags (note_id, tag_id, in_field)"
    " SELECT DISTINCT f.note_id, m.id, 1 FROM mig_note_folders f"
    " JOIN mig_tags m ON m.name = f.name WHERE f.name <> ''"
    " ON CONFLICT (note_id, tag_id) DO UPDATE SET in_field = 1;"
    "INSERT OR IGNORE INTO mig_task_tags (task_id, tag_id)"
    " SELECT t.id, m.id FROM tasks t JOIN lists l ON l.id = t.list_id"
    " JOIN mig_tags m ON m.name = trim(l.name) WHERE t.deleted = 0;"
    "INSERT OR IGNORE INTO mig_task_tags (task_id, tag_id)"
    " SELECT t.id, m.id FROM tasks t JOIN lists l ON l.id = t.list_id"
    " JOIN list_groups g ON g.id = l.group_id"
    " JOIN mig_tags m ON m.name = trim(g.name) WHERE t.deleted = 0;"
    "INSERT OR IGNORE INTO mig_task_tags (task_id, tag_id)"
    " SELECT t.id, m.id FROM note_task nt JOIN tasks t ON t.id = nt.task_id,"
    " mig_tags m WHERE t.deleted = 0 AND m.name = '" SHARED_DB_ACTION_LIST_NAME "';"
    "INSERT OR IGNORE INTO mig_tags (name) SELECT 'Untagged'"
    " WHERE EXISTS (SELECT 1 FROM tasks t WHERE t.deleted = 0"
    "  AND NOT EXISTS (SELECT 1 FROM mig_task_tags WHERE task_id = t.id));"
    "INSERT INTO mig_task_tags (task_id, tag_id)"
    " SELECT t.id, m.id FROM tasks t, mig_tags m"
    " WHERE m.name = 'Untagged' AND t.deleted = 0"
    " AND NOT EXISTS (SELECT 1 FROM mig_task_tags WHERE task_id = t.id);"
    "DELETE FROM mig_tags WHERE id NOT IN (SELECT tag_id FROM mig_note_tags)"
    " AND id NOT IN (SELECT tag_id FROM mig_task_tags);"
    /* A note inside a trashed folder subtree is a trashed note now.      */
    "UPDATE notes SET trashed = 1 WHERE trashed = 0 AND folder_id IN ("
    " WITH RECURSIVE tf(id) AS (SELECT id FROM folders WHERE trashed = 1"
    "  UNION SELECT f.id FROM folders f JOIN tf ON f.parent_id = tf.id)"
    " SELECT id FROM tf);";

/* The live Notes items whose note sits in a folder, with that folder's
 * name: the titles migrate_titles prefixes.                                */
static const char MIGRATE_100_TITLES_SQL[] =
    "SELECT t.id, t.title, trim(f.name) FROM note_task nt"
    " JOIN tasks t ON t.id = nt.task_id JOIN notes n ON n.id = nt.note_id"
    " JOIN folders f ON f.id = n.folder_id"
    " WHERE t.deleted = 0 AND trim(f.name) <> '' ORDER BY t.id";

/* The rebuild: tasks without list_id and pinned, the top-level positions
 * renumbered into one order (the lists by name, each list's own order
 * kept); notes without folder_id and sort_order, their AUTOINCREMENT
 * high-water mark carried over so no deleted note's id is handed out
 * again; the old tables dropped and the new ones given their names.       */
static const char MIGRATE_100_REBUILD_SQL[] =
    TASKS_TABLE("mig_tasks")
    "INSERT INTO mig_tasks (" TASK_COLUMNS ")"
    " SELECT t.id, t.parent_id, t.title, t.notes, t.due, t.status, t.priority,"
    "  COALESCE(r.n, t.position), t.updated_at, t.deleted, t.completed_at,"
    "  t.recur_interval, t.recur_unit,"
    "  t.due_time, t.scheduled_start, t.scheduled_duration"
    " FROM tasks t LEFT JOIN (SELECT t2.id AS id,"
    "  ROW_NUMBER() OVER (ORDER BY lower(l.name), l.id, t2.position, t2.id) AS n"
    "  FROM tasks t2 JOIN lists l ON l.id = t2.list_id"
    "  WHERE t2.parent_id IS NULL) r ON r.id = t.id;"
    NOTES_TABLE("mig_notes")
    "INSERT INTO mig_notes (" NOTE_COLUMNS ") SELECT " NOTE_COLUMNS " FROM notes;"
    "UPDATE sqlite_sequence SET seq = MAX(seq,"
    " COALESCE((SELECT seq FROM sqlite_sequence WHERE name = 'notes'), 0))"
    " WHERE name = 'mig_notes';"
    "DROP TABLE note_tags; DROP TABLE tags; DROP TABLE folders;"
    "DROP TABLE tasks; DROP TABLE lists; DROP TABLE list_groups;"
    "DROP TABLE notes;"
    "ALTER TABLE mig_tasks RENAME TO tasks;"
    "ALTER TABLE mig_notes RENAME TO notes;"
    "ALTER TABLE mig_tags RENAME TO tags;"
    "ALTER TABLE mig_note_tags RENAME TO note_tags;"
    "ALTER TABLE mig_task_tags RENAME TO task_tags;"
    "DROP TABLE temp.mig_note_folders;"
    LATE_SQL
    "UPDATE change_rev SET rev = rev + 1;";

/* One open connection (shared_db.h).                                        */
struct shared_db {
    sqlite3 *sq;            /* the SQLite handle, opened NOMUTEX            */
    char    *path;          /* the path it was opened with                  */
    int64_t  data_version;  /* PRAGMA data_version last seen                */
    int64_t  schema;        /* the file's user_version when it was opened   */
    int      readonly;      /* opened by shared_db_open_readonly            */
};

/* A file's identity, read before anything is written.                      */
struct stamps {
    int64_t application_id;
    int64_t user_version;
    int64_t objects;        /* rows in sqlite_master                        */
};

/* ===========================================================================
 * Small helpers
 * =========================================================================== */

/*
 * vstr_printf — vsprintf into a new malloc'd string.
 *
 * Inputs:
 *   fmt — printf format.
 *   ap  — its arguments.
 *
 * Output:
 *   malloc'd string, or NULL when out of memory or the format failed.
 */
static char *
vstr_printf(const char *fmt, va_list ap)
{
    va_list ap2;                        /* second pass over the arguments   */
    va_copy(ap2, ap);
    int len = vsnprintf(NULL, 0, fmt, ap);
    char *out = NULL;                   /* the formatted string             */
    if (len >= 0) {
        out = malloc((size_t)len + 1);
        if (out != NULL) {
            vsnprintf(out, (size_t)len + 1, fmt, ap2);
        }
    }
    va_end(ap2);
    return out;
}

/*
 * str_printf — sprintf into a new malloc'd string.
 *
 * Inputs:
 *   fmt, ... — printf format and arguments.
 *
 * Output:
 *   malloc'd string, or NULL when out of memory.
 */
static char * __attribute__((format(printf, 1, 2)))
str_printf(const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    char *out = vstr_printf(fmt, ap);
    va_end(ap);
    return out;
}

/* shared_db_set_err — documented in shared_db_internal.h.                  */
int
shared_db_set_err(char **err, const char *fmt, ...)
{
    if (err != NULL) {
        va_list ap;
        va_start(ap, fmt);
        *err = vstr_printf(fmt, ap);
        va_end(ap);
    }
    return -1;
}

/* shared_db_exec_sql — documented in shared_db_internal.h.                 */
int
shared_db_exec_sql(sqlite3 *sq, const char *sql, char **err)
{
    char *msg = NULL;                   /* SQLite's error message           */
    if (sqlite3_exec(sq, sql, NULL, NULL, &msg) != SQLITE_OK) {
        shared_db_set_err(err, "%s (in: %.60s)",
                          msg != NULL ? msg : "unknown error", sql);
        sqlite3_free(msg);
        return -1;
    }
    return 0;
}

/* shared_db_query_i64 — documented in shared_db_internal.h.               */
int
shared_db_query_i64(sqlite3 *sq, int64_t *value, char **err,
                    const char *fmt, ...)
{
    va_list ap;
    va_start(ap, fmt);
    char *sql = sqlite3_vmprintf(fmt, ap);
    va_end(ap);
    *value = 0;
    if (sql == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    sqlite3_stmt *st = NULL;
    int rc = sqlite3_prepare_v2(sq, sql, -1, &st, NULL);
    if (rc == SQLITE_OK) {
        rc = sqlite3_step(st);
        if (rc == SQLITE_ROW) {
            *value = sqlite3_column_int64(st, 0);
        }
    }
    int out = 0;
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) {
        out = shared_db_set_err(err, "%s (in: %.200s)", sqlite3_errmsg(sq),
                                sql);
    }
    sqlite3_finalize(st);
    sqlite3_free(sql);
    return out;
}

/*
 * query_text — the first column of the first row of a query, as text.
 *
 * Inputs:
 *   sq  — open handle.
 *   sql — one SELECT or PRAGMA without parameters.
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd text ("" when no row or NULL); NULL on failure.
 */
static char *
query_text(sqlite3 *sq, const char *sql, char **err)
{
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(sq, sql, -1, &st, NULL) != SQLITE_OK) {
        shared_db_set_err(err, "%s (in: %s)", sqlite3_errmsg(sq), sql);
        return NULL;
    }
    int rc = sqlite3_step(st);
    char *out = NULL;                   /* the result                       */
    if (rc == SQLITE_ROW || rc == SQLITE_DONE) {
        const unsigned char *t = rc == SQLITE_ROW
                                 ? sqlite3_column_text(st, 0) : NULL;
        out = strdup(t != NULL ? (const char *)t : "");
    } else {
        shared_db_set_err(err, "%s (in: %s)", sqlite3_errmsg(sq), sql);
    }
    sqlite3_finalize(st);
    return out;
}

/*
 * read_stamps — read application_id, user_version and the number of schema
 * objects.  Reads only.
 *
 * Inputs:
 *   sq  — open handle.
 *   out — out: the three values.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 when any read failed (e.g. not a database).
 */
static int
read_stamps(sqlite3 *sq, struct stamps *out, char **err)
{
    if (shared_db_query_i64(sq, &out->application_id, err,
                            "PRAGMA application_id") != 0
        || shared_db_query_i64(sq, &out->user_version, err,
                               "PRAGMA user_version") != 0
        || shared_db_query_i64(sq, &out->objects, err,
                               "SELECT COUNT(*) FROM sqlite_master") != 0) {
        return -1;
    }
    return 0;
}

/*
 * is_current — do the stamps say "a shared database at this build's
 * schema version"?  Every other file is refused untouched.
 *
 * Inputs:
 *   s — stamps read by read_stamps.
 *
 * Output:
 *   1 when current, 0 when not.
 */
static int
is_current(const struct stamps *s)
{
    return s->application_id == SHARED_DB_APPLICATION_ID
           && s->user_version == SHARED_DB_SCHEMA_VERSION;
}

/*
 * drop_triggers_and_views — drop every trigger and view of the file, so a
 * migration can rebuild tables (ALTER TABLE ... RENAME re-reads the whole
 * schema, and a trigger or view naming a dropped table would fail it);
 * LATE_SQL creates the current set again.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
drop_triggers_and_views(sqlite3 *sq, char **err)
{
    sqlite3_stmt *st = NULL;
    char         *sql = NULL;            /* the DROP statements, joined   */
    size_t        len = 0;
    int           rc  = 0;
    int           failed = 0;            /* the list could not be read    */

    if (sqlite3_prepare_v2(sq, "SELECT type, name FROM sqlite_master"
                               " WHERE type IN ('trigger', 'view')", -1, &st,
                           NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "listing triggers: %s", sqlite3_errmsg(sq));
    }
    while (rc == 0 && shared_db_next_row(st, &failed)) {
        char *one = sqlite3_mprintf("DROP %s \"%w\";",
                                    strcmp((const char *)sqlite3_column_text(st, 0),
                                           "view") == 0 ? "VIEW" : "TRIGGER",
                                    (const char *)sqlite3_column_text(st, 1));
        size_t add = one != NULL ? strlen(one) : 0;
        char  *grown = one != NULL ? realloc(sql, len + add + 1) : NULL;
        if (grown == NULL) {
            rc = shared_db_set_err(err, "out of memory");
        } else {
            memcpy(grown + len, one, add + 1);
            sql = grown;
            len += add;
        }
        sqlite3_free(one);
    }
    if (failed) {
        rc = shared_db_set_err(err, "listing triggers: %s", sqlite3_errmsg(sq));
    }
    sqlite3_finalize(st);
    if (rc == 0 && sql != NULL) {
        rc = shared_db_exec_sql(sq, sql, err);
    }
    free(sql);
    return rc;
}

/*
 * cf_folded — a UTF-8 string, case-folded (Unicode, locale-independent).
 *
 * Inputs:
 *   text — UTF-8, not NULL.
 *
 * Output:
 *   a new CFMutableStringRef (CFRelease it), or NULL when the text is not
 *   valid UTF-8 or memory ran out.
 */
static CFMutableStringRef
cf_folded(const char *text)
{
    CFStringRef plain = CFStringCreateWithCString(kCFAllocatorDefault, text,
                                                  kCFStringEncodingUTF8);
    if (plain == NULL) {
        return NULL;
    }
    CFMutableStringRef folded = CFStringCreateMutableCopy(kCFAllocatorDefault, 0, plain);
    CFRelease(plain);
    if (folded != NULL) {
        CFStringFold(folded, kCFCompareCaseInsensitive, NULL);
    }
    return folded;
}

/*
 * title_has_folder — does a title already begin with its folder's name?
 * That is: the name, compared with Unicode case folding, then optional
 * spaces, then a '-' or ':' — the rule Tasks used to show a Notes item's
 * folder before its title.
 *
 * Inputs:
 *   title  — the task's title (UTF-8), not NULL.
 *   folder — the folder's name (UTF-8), not NULL and not empty.
 *
 * Output:
 *   1 when it does, 0 when not (or when either is not valid UTF-8).
 */
static int
title_has_folder(const char *title, const char *folder)
{
    CFMutableStringRef ft = cf_folded(title);
    CFMutableStringRef ff = cf_folded(folder);
    int                has = 0;

    if (ft != NULL && ff != NULL && CFStringHasPrefix(ft, ff)) {
        CFIndex i   = CFStringGetLength(ff);
        CFIndex end = CFStringGetLength(ft);
        while (i < end && CFStringGetCharacterAtIndex(ft, i) == ' ') {
            i++;
        }
        has = i < end && (CFStringGetCharacterAtIndex(ft, i) == '-'
                          || CFStringGetCharacterAtIndex(ft, i) == ':');
    }
    if (ft != NULL) {
        CFRelease(ft);
    }
    if (ff != NULL) {
        CFRelease(ff);
    }
    return has;
}

/*
 * migrate_titles — the one-time end of the action-item "context": each live
 * Notes item whose note sits in a folder gets the folder's name before its
 * title ("Summit - rerun the reports"), unless the title already starts
 * with it (title_has_folder).  updated_at is stamped; note_task.seen_title
 * is left as it was, so Notes' ordinary pull writes the new title into the
 * note's line, as it does for any title changed in Tasks.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction (folders still there).
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
migrate_titles(sqlite3 *sq, char **err)
{
    sqlite3_stmt *rows = NULL;
    sqlite3_stmt *set  = NULL;
    int           rc   = 0;
    int           failed = 0;            /* the titles could not be read  */

    if (sqlite3_prepare_v2(sq, MIGRATE_100_TITLES_SQL, -1, &rows, NULL) != SQLITE_OK
        || sqlite3_prepare_v2(sq, "UPDATE tasks SET title = ?1 || ' - ' || title,"
                                  " updated_at = CAST(strftime('%s', 'now') AS INTEGER)"
                                  " WHERE id = ?2", -1, &set, NULL) != SQLITE_OK) {
        rc = shared_db_set_err(err, "preparing the title step: %s", sqlite3_errmsg(sq));
    }
    while (rc == 0 && shared_db_next_row(rows, &failed)) {
        const char *title  = (const char *)sqlite3_column_text(rows, 1);
        const char *folder = (const char *)sqlite3_column_text(rows, 2);
        if (title_has_folder(title != NULL ? title : "", folder)) {
            continue;
        }
        sqlite3_bind_text(set, 1, folder, -1, SQLITE_TRANSIENT);
        sqlite3_bind_int64(set, 2, sqlite3_column_int64(rows, 0));
        if (sqlite3_step(set) != SQLITE_DONE) {
            rc = shared_db_set_err(err, "prefixing a title: %s", sqlite3_errmsg(sq));
        }
        sqlite3_reset(set);
    }
    if (failed) {
        rc = shared_db_set_err(err, "reading the titles: %s", sqlite3_errmsg(sq));
    }
    sqlite3_finalize(rows);
    sqlite3_finalize(set);
    return rc;
}

/*
 * migrate_from_100 — the step from version 100 to 200 (see "The migration
 * from version 100"): drop the triggers and views, build and fill the new
 * tag tables, prefix the action titles, rebuild tasks and notes and put
 * everything in its place.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction, foreign keys off.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_100(sqlite3 *sq, char **err)
{
    if (drop_triggers_and_views(sq, err) != 0
        || shared_db_exec_sql(sq, MIGRATE_100_TAGS_SQL, err) != 0
        || migrate_titles(sq, err) != 0
        || shared_db_exec_sql(sq, MIGRATE_100_REBUILD_SQL, err) != 0) {
        return -1;
    }
    return 0;
}

/*
 * migrate_from_200 — the step from version 200 to 201: a task may carry
 * no tag, so the trigger that kept a live task's last tag goes.  Nothing
 * else changes; the rows stay as they are.  IF EXISTS: a file brought up
 * from 100 in the same run was built by the current LATE_SQL, which never
 * had the trigger.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_200(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq, "DROP TRIGGER IF EXISTS task_tags_keep_one;", err);
}

/*
 * migrate_from_201 — the step from version 201 to 202: a task records when
 * it was created.  The column is added unless the file was brought up from
 * 100 in the same run (built by the current TASKS_TABLE, which has it).
 * A task already stored has no creation time, so it gets the earliest of
 * its completed_at and updated_at that is set (0 when neither is).
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_201(sqlite3 *sq, char **err)
{
    int64_t has_column = 0;

    if (shared_db_query_i64(sq, &has_column, err,
                            "SELECT COUNT(*) FROM pragma_table_info('tasks')"
                            " WHERE name = 'created_at'") != 0) {
        return -1;
    }
    if (!has_column
        && shared_db_exec_sql(sq, "ALTER TABLE tasks ADD COLUMN created_at"
                                  " INTEGER NOT NULL DEFAULT 0;", err) != 0) {
        return -1;
    }
    return shared_db_exec_sql(sq,
        "UPDATE tasks SET created_at = CASE"
        " WHEN completed_at > 0 AND (updated_at = 0 OR completed_at < updated_at)"
        " THEN completed_at ELSE updated_at END WHERE created_at = 0;", err);
}

/*
 * migrate_from_202 — the step from version 202 to 203: a note may own
 * attached files.  The table is new in every file that reaches here (a file
 * brought up from 100 in the same run was built without it), so it is
 * simply created.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_202(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq, NOTE_FILE_SQL, err);
}

/*
 * migrate_from_203 — the step from version 203 to 204: a cached calendar
 * event carries its attendees (gcal_event.attendees, empty until Tasks'
 * next sync pass fills it), and a note may be bound to the event it was
 * taken for (gcal_note).  No step before this one creates either: the
 * gcal tables came through every older version as they were.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_203(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq,
        "ALTER TABLE gcal_event ADD COLUMN attendees TEXT NOT NULL DEFAULT '';"
        "CREATE TABLE gcal_note ("
        "  calendar_id TEXT    NOT NULL,"
        "  event_id    TEXT    NOT NULL,"
        "  note_id     INTEGER NOT NULL REFERENCES notes(id) ON DELETE CASCADE,"
        "  PRIMARY KEY (calendar_id, event_id));"
        "CREATE INDEX idx_gcal_note_note ON gcal_note(note_id);", err);
}

/*
 * migrate_from_204 — the step from version 204 to 205: the apps read the
 * macOS Calendar (EventKit) instead of syncing with Google themselves.
 * The Google event cache goes (gcal_calendar, gcal_event: each app reads
 * the day from EventKit), and so does the account Tasks' bindings were
 * made in (sync_state 'gcal_account').  Tasks' bindings stay, renamed
 * cal_task: the first pass finds each one's event in EventKit by its
 * Google id, so no task is pushed twice.  Notes' gcal_note goes: its ids
 * were Google's, which EventKit does not look events up by, so it becomes
 * cal_note, empty (the notes stay; a double-click makes a new one).
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_204(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq,
        "DROP TABLE gcal_calendar;"
        "DROP TABLE gcal_event;"
        "DROP TABLE gcal_note;"
        "ALTER TABLE gcal_task RENAME TO cal_task;"
        "DELETE FROM sync_state WHERE key = 'gcal_account';"
        CAL_NOTE_SQL, err);
}

/*
 * drop_task_columns — drop the `tasks` columns a step retires, each only
 * when the file still has it: a file built from 100 in the same run by the
 * current TASKS_TABLE never had the columns a later step drops.
 *
 * Inputs:
 *   sq    — handle inside the migration's transaction.
 *   names — the column names.
 *   count — how many.
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
drop_task_columns(sqlite3 *sq, const char *const *names, size_t count, char **err)
{
    for (size_t i = 0; i < count; i++) {
        int64_t has_column = 0;
        char    sql[160];

        snprintf(sql, sizeof sql, "SELECT COUNT(*) FROM pragma_table_info('tasks')"
                                  " WHERE name = '%s'", names[i]);
        if (shared_db_query_i64(sq, &has_column, err, sql) != 0) {
            return -1;
        }
        snprintf(sql, sizeof sql, "ALTER TABLE tasks DROP COLUMN %s;", names[i]);
        if (has_column && shared_db_exec_sql(sq, sql, err) != 0) {
            return -1;
        }
    }
    return 0;
}

/*
 * migrate_from_205 — the step from version 205 to 206: a recurring task is
 * never Done.  Completing it logs the iteration in task_completion (new,
 * with its index and change_rev triggers) and moves its due date on, so
 * the reset lead and the next-occurrence stamp have nothing left to say
 * and go (tasks.recur_lead, tasks.recur_next); and every recurring task
 * carries the tag SHARED_DB_RECUR_TAG_NAME,
 * which the new triggers keep from here on and this step gives the tasks
 * already recurring.  A recurring task sitting Done is left as it is: the
 * Tasks app completes that iteration at its next launch
 * (tasks/src/recur.h), the one place that knows the calendar arithmetic.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_205(sqlite3 *sq, char **err)
{
    static const char *const gone[] = { "recur_lead", "recur_next" };

    if (shared_db_exec_sql(sq, TASK_COMPLETION_SQL RECUR_TAG_TRIGGERS_SQL, err) != 0
        || drop_task_columns(sq, gone, sizeof gone / sizeof gone[0], err) != 0) {
        return -1;
    }
    return shared_db_exec_sql(sq,
        "INSERT OR IGNORE INTO tags (name, emoji)"
        " SELECT '" SHARED_DB_RECUR_TAG_NAME "', '" SHARED_DB_RECUR_TAG_EMOJI "'"
        " WHERE EXISTS (SELECT 1 FROM tasks WHERE recur_interval <> 0 AND deleted = 0);"
        "INSERT OR IGNORE INTO task_tags (task_id, tag_id)"
        " SELECT t.id, g.id FROM tasks t, tags g"
        " WHERE t.recur_interval <> 0 AND t.deleted = 0"
        "   AND g.name = '" SHARED_DB_RECUR_TAG_NAME "';", err);
}

/*
 * migrate_from_206 — the step from version 206 to 207: a schedule is a
 * count of days, weeks, months or years and nothing else.  The minute and
 * hour units are gone (a task on either becomes daily), recur_unit is
 * renumbered without them (day 0, week 1, month 2, year 3), and the
 * schedule's own start date and time of day go with the columns that held
 * them (tasks.recur_start, tasks.recur_time): a schedule is anchored on
 * the task's due date, which is always the next iteration, and every
 * occurrence is due at SHARED_DB_TASK_RECUR_DUE_TIME, which this step
 * gives the tasks already recurring.  The SET reads the row as it was, so
 * due_time is decided by the old interval, which is nonzero exactly when
 * the new one is.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_206(sqlite3 *sq, char **err)
{
    static const char *const gone[] = { "recur_time", "recur_start" };

    if (shared_db_exec_sql(sq,
            "UPDATE tasks SET"
            " recur_interval = CASE WHEN recur_interval <> 0 AND recur_unit < 2"
            "  THEN 1 ELSE recur_interval END,"
            " recur_unit = CASE WHEN recur_unit >= 2 THEN recur_unit - 2 ELSE 0 END,"
            " due_time = CASE WHEN recur_interval <> 0"
            "  THEN " SHARED_DB_STR(SHARED_DB_TASK_RECUR_DUE_TIME) " ELSE due_time END;",
            err) != 0) {
        return -1;
    }
    return drop_task_columns(sq, gone, sizeof gone / sizeof gone[0], err);
}

/*
 * migrate_from_207 — the step from version 207 to 208: the Browser app's
 * tables (BROWSER_SQL) and the change_rev row their triggers raise.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_207(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq,
        "INSERT INTO change_rev (name, rev) VALUES (" REV_BROWSER ", 0);"
        BROWSER_SQL, err);
}

/*
 * migrate_from_208 — the step from version 208 to 209: Browser's autofill
 * tables (BROWSER_AUTOFILL_SQL).
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_208(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq, BROWSER_AUTOFILL_SQL, err);
}

/*
 * migrate_from_210 — the step from version 210 to 211: browser_site gains
 * its permission columns (BROWSER_SITE_PERMISSION_COLUMNS), every site at
 * 0, the default.  A file that reached 208 through this version's
 * BROWSER_SQL has them already and is left alone.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_210(sqlite3 *sq, char **err)
{
    int64_t has_camera = 0;
    if (shared_db_query_i64(sq, &has_camera, err,
                            "SELECT COUNT(*) FROM pragma_table_info('browser_site') WHERE name = 'camera'") != 0) {
        return -1;
    }
    if (has_camera) {
        return 0;
    }
    return shared_db_exec_sql(sq,
        "ALTER TABLE browser_site ADD COLUMN" BROWSER_SITE_PERMISSION_COLUMNS(BROWSER_SITE_ADD) ";", err);
}

/*
 * migrate_from_211 — the step from version 211 to 212: the pomodoros worked
 * on a task (TASK_POMODORO_SQL), none so far.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_211(sqlite3 *sq, char **err)
{
    return shared_db_exec_sql(sq, TASK_POMODORO_SQL, err);
}

/*
 * bind_parent — bind a parent id, NULL for the top level, so "parent_id IS
 * ?n" matches either way.
 *
 * Inputs:
 *   st     — the statement
 *   index  — the parameter
 *   parent — the id, 0 for the top level
 */
static void
bind_parent(sqlite3_stmt *st, int index, int64_t parent)
{
    if (parent > 0) {
        sqlite3_bind_int64(st, index, parent);
    } else {
        sqlite3_bind_null(st, index);
    }
}

/*
 * folder_row — the folder of a name directly inside a parent, made if it
 * is not there, during the 209 → 210 step.
 *
 * Inputs:
 *   sq     — handle inside the migration's transaction.
 *   name   — the folder's title.
 *   parent — the folder it is in, 0 for the top level.
 *   id     — out: the folder's row id.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
folder_row(sqlite3 *sq, const char *name, int64_t parent, int64_t *id, char **err)
{
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(sq, "SELECT id FROM browser_bookmark WHERE url = '' AND title = ?1 AND parent_id IS ?2",
                           -1, &st, NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
    }
    sqlite3_bind_text(st, 1, name, -1, SQLITE_TRANSIENT);
    bind_parent(st, 2, parent);
    int rc = sqlite3_step(st);
    *id = rc == SQLITE_ROW ? sqlite3_column_int64(st, 0) : 0;
    sqlite3_finalize(st);
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) {
        return shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
    }
    if (*id > 0) {
        return 0;
    }
    if (sqlite3_prepare_v2(sq, "INSERT INTO browser_bookmark (title, url, position, created_at, parent_id)"
                               " VALUES (?1, '', COALESCE((SELECT MAX(position) + 1 FROM browser_bookmark"
                               "  WHERE parent_id IS ?2), 0), 0, ?2)", -1, &st, NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
    }
    sqlite3_bind_text(st, 1, name, -1, SQLITE_TRANSIENT);
    bind_parent(st, 2, parent);
    rc = sqlite3_step(st);
    sqlite3_finalize(st);
    if (rc != SQLITE_DONE) {
        return shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
    }
    *id = sqlite3_last_insert_rowid(sq);
    return 0;
}

/*
 * migrate_from_209 — the step from version 209 to 210: the bookmark table
 * becomes a tree.  The old rows are kept aside, the table is rebuilt from
 * BROWSER_BOOKMARK_TABLE (no folder column; a parent_id; url may be '' for
 * a folder), the rows go back with their ids, and each distinct folder
 * path ("Work / Clients") becomes a chain of folder rows its bookmarks are
 * filed under.  A file that reached 208 through this version's BROWSER_SQL
 * is the tree already and is left alone.
 *
 * Inputs:
 *   sq  — handle inside the migration's transaction.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (the caller rolls back).
 */
static int
migrate_from_209(sqlite3 *sq, char **err)
{
    int64_t has_folder = 0;
    if (shared_db_query_i64(sq, &has_folder, err,
                            "SELECT COUNT(*) FROM pragma_table_info('browser_bookmark') WHERE name = 'folder'") != 0) {
        return -1;
    }
    if (!has_folder) {
        return 0;
    }
    if (shared_db_exec_sql(sq,
            "CREATE TEMP TABLE old_bookmark AS SELECT id, title, url, folder, position, created_at FROM browser_bookmark;"
            "DROP TABLE browser_bookmark;"
            BROWSER_BOOKMARK_TABLE
            "INSERT INTO browser_bookmark (id, title, url, position, created_at, parent_id)"
            "  SELECT id, title, url, position, created_at, NULL FROM old_bookmark;", err) != 0) {
        return -1;
    }
    sqlite3_stmt *paths = NULL, *file = NULL;
    if (sqlite3_prepare_v2(sq, "SELECT DISTINCT folder FROM old_bookmark WHERE folder <> ''", -1, &paths, NULL) != SQLITE_OK
        || sqlite3_prepare_v2(sq, "UPDATE browser_bookmark SET parent_id = ?1"
                                  " WHERE id IN (SELECT id FROM old_bookmark WHERE folder = ?2)", -1, &file, NULL) != SQLITE_OK) {
        sqlite3_finalize(paths);
        return shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
    }
    int rc     = 0;
    int failed = 0;
    while (rc == 0 && shared_db_next_row(paths, &failed)) {
        const char *path = (const char *)sqlite3_column_text(paths, 0);
        char *copy = strdup(path != NULL ? path : "");
        if (copy == NULL) {
            rc = shared_db_set_err(err, "out of memory");
            break;
        }
        /* The path's levels, " / " apart, each a folder inside the last. */
        int64_t parent = 0;
        char   *level  = copy;
        while (rc == 0 && level != NULL) {
            char *sep = strstr(level, " / ");
            if (sep != NULL) {
                *sep = '\0';
            }
            rc = folder_row(sq, level, parent, &parent, err);
            level = sep != NULL ? sep + 3 : NULL;
        }
        if (rc == 0) {
            sqlite3_reset(file);
            sqlite3_bind_int64(file, 1, parent);
            sqlite3_bind_text(file, 2, path, -1, SQLITE_TRANSIENT);   /* the whole path: copy was cut up */
            if (sqlite3_step(file) != SQLITE_DONE) {
                rc = shared_db_set_err(err, "%s", sqlite3_errmsg(sq));
            }
        }
        free(copy);
    }
    if (failed) {
        rc = shared_db_set_err(err, "reading the bookmark folders: %s", sqlite3_errmsg(sq));
    }
    sqlite3_finalize(paths);
    sqlite3_finalize(file);
    if (rc != 0) {
        return -1;
    }
    return shared_db_exec_sql(sq, "DROP TABLE old_bookmark;" REV_TRIGGERS("browser_bookmark", REV_BROWSER), err);
}

/* ---------------------------------------------------------------------------
 * migrations — how an existing file reaches the current schema: each step
 * takes a file at `from` to the next step's `from`, the last one to
 * SHARED_DB_SCHEMA_VERSION.  A file at any other older version is
 * refused.  A step creates exactly the schema SCHEMA_SQL creates (the
 * tables shared through the *_TABLE macros, then LATE_SQL), so a migrated
 * file and a new one agree.  Versions 101 and 102 were never released:
 * a file at either is refused (rebuild it from a seed).
 * ------------------------------------------------------------------------- */
static const struct {
    int64_t from;
    int   (*step)(sqlite3 *sq, char **err);
} migrations[] = {
    { 100, migrate_from_100 },
    { 200, migrate_from_200 },
    { 201, migrate_from_201 },
    { 202, migrate_from_202 },
    { 203, migrate_from_203 },
    { 204, migrate_from_204 },
    { 205, migrate_from_205 },
    { 206, migrate_from_206 },
    { 207, migrate_from_207 },
    { 208, migrate_from_208 },
    { 209, migrate_from_209 },
    { 210, migrate_from_210 },
    { 211, migrate_from_211 },
};

#define MIGRATION_COUNT (sizeof migrations / sizeof migrations[0])

/*
 * is_migratable — do the stamps say "a shared database at an older schema
 * version that `migrations` can bring up to date"?
 *
 * Inputs:
 *   s — stamps read by read_stamps.
 *
 * Output:
 *   1 when a step starts at its version, 0 when not.
 */
static int
is_migratable(const struct stamps *s)
{
    if (s->application_id != SHARED_DB_APPLICATION_ID) {
        return 0;
    }
    for (size_t i = 0; i < MIGRATION_COUNT; i++) {
        if (migrations[i].from == s->user_version) {
            return 1;
        }
    }
    return 0;
}

/*
 * refuse_stamps — the error for a file whose stamps are not ours.
 *
 * Inputs:
 *   path — the file.
 *   s    — its stamps.
 *   err  — optional error out-param.
 *
 * Output:
 *   always -1.
 */
static int
refuse_stamps(const char *path, const struct stamps *s, char **err)
{
    if (s->application_id == SHARED_DB_APPLICATION_ID) {
        return shared_db_set_err(err, "%s is a shared database at schema "
                                 "version %lld; this build opens only "
                                 "version %d", path,
                                 (long long)s->user_version,
                                 SHARED_DB_SCHEMA_VERSION);
    }
    if (s->application_id != 0) {
        return shared_db_set_err(err, "%s belongs to another application "
                                 "(application_id 0x%08llX); refused, left "
                                 "untouched", path,
                                 (unsigned long long)s->application_id);
    }
    if (s->user_version == 0 && s->objects == 0) {
        return shared_db_set_err(err, "%s has no schema and no stamps; a "
                                 "shared database is always created "
                                 "complete, so this file is not one (another "
                                 "program made it, or it was emptied); "
                                 "refused, left untouched", path);
    }
    return shared_db_set_err(err, "%s is not a shared database (no "
                             "application_id, user_version %lld, %lld schema "
                             "objects) — an old tasks.db or notes.db is "
                             "never opened as a shared database; refused, "
                             "left untouched", path,
                             (long long)s->user_version,
                             (long long)s->objects);
}

/*
 * migrate — bring a shared database at an older schema version up to
 * SHARED_DB_SCHEMA_VERSION.  Foreign keys are switched off around it (a
 * table rebuild needs that, and it cannot change inside a transaction);
 * every step runs in ONE BEGIN IMMEDIATE transaction with the new
 * user_version, and commits only once foreign_key_check finds nothing and
 * integrity_check says ok, so the file is at its old version or the new
 * one, never between.  The stamps are read again inside the transaction:
 * when another process migrated the file first nothing runs twice.  The
 * caller has made a verified backup first.
 *
 * Inputs:
 *   sq   — read-write handle, in WAL mode, outside any transaction.
 *   path — the file, for messages.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when the file is current afterwards; -1 on failure (rolled back,
 *   the file unchanged).  Foreign keys are on again either way.
 */
static int
migrate(sqlite3 *sq, const char *path, char **err)
{
    if (shared_db_exec_sql(sq, "PRAGMA foreign_keys = OFF", err) != 0) {
        return -1;
    }
    int rc = shared_db_exec_sql(sq, "BEGIN IMMEDIATE", err);
    struct stamps s;
    if (rc == 0 && read_stamps(sq, &s, err) != 0) {
        rc = -1;
    }
    while (rc == 0 && !is_current(&s)) {
        size_t i = 0;
        while (i < MIGRATION_COUNT && migrations[i].from != s.user_version) {
            i++;
        }
        if (i == MIGRATION_COUNT) {
            rc = refuse_stamps(path, &s, err);
            break;
        }
        char *msg = NULL;
        if (migrations[i].step(sq, &msg) != 0) {
            rc = shared_db_set_err(err, "%s: migrating schema version %lld "
                                   "failed: %s", path, (long long)s.user_version,
                                   msg != NULL ? msg : "unknown error");
        }
        free(msg);
        s.user_version = i + 1 < MIGRATION_COUNT ? migrations[i + 1].from
                                                  : SHARED_DB_SCHEMA_VERSION;
    }
    int64_t bad = 0;
    if (rc == 0
        && (shared_db_query_i64(sq, &bad, err, "SELECT COUNT(*) FROM"
                                " pragma_foreign_key_check") != 0
            || (bad != 0 && shared_db_set_err(err, "%s: the migrated file "
                                              "breaks %lld foreign key(s); "
                                              "rolled back", path,
                                              (long long)bad) != 0))) {
        rc = -1;
    }
    char *integrity = rc == 0 ? query_text(sq, "PRAGMA integrity_check(1)", err) : NULL;
    if (rc == 0 && (integrity == NULL || strcmp(integrity, "ok") != 0)) {
        rc = integrity == NULL ? -1
           : shared_db_set_err(err, "%s: the migrated file fails its "
                               "integrity check (%s); rolled back", path, integrity);
    }
    free(integrity);
    char stamp_sql[64];
    snprintf(stamp_sql, sizeof stamp_sql, "PRAGMA user_version = %d",
             SHARED_DB_SCHEMA_VERSION);
    if (rc == 0
        && (shared_db_exec_sql(sq, stamp_sql, err) != 0
            || shared_db_exec_sql(sq, "COMMIT", err) != 0)) {
        rc = -1;
    }
    if (rc != 0) {
        shared_db_exec_sql(sq, "ROLLBACK", NULL);
    }
    shared_db_exec_sql(sq, "PRAGMA foreign_keys = ON", NULL);
    return rc;
}

/* shared_db_home_dir — documented in shared_db_internal.h.                */
char *
shared_db_home_dir(char **err)
{
    struct passwd *pw = getpwuid(getuid());
    if (pw == NULL || pw->pw_dir == NULL || pw->pw_dir[0] != '/') {
        shared_db_set_err(err, "cannot determine the home directory of uid %d",
                          (int)getuid());
        return NULL;
    }
    char *home = strdup(pw->pw_dir);
    if (home == NULL) {
        shared_db_set_err(err, "out of memory");
    }
    return home;
}

/*
 * hermit_dir — ~/Library/Application Support/Hermit OS.
 *
 * Inputs:
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd path; NULL on failure.
 */
static char *
hermit_dir(char **err)
{
    char *home = shared_db_home_dir(err);
    if (home == NULL) {
        return NULL;
    }
    char *dir = str_printf("%s/%s", home, SHARED_DB_DIR_RELATIVE);
    free(home);
    if (dir == NULL) {
        shared_db_set_err(err, "out of memory");
    }
    return dir;
}

/*
 * mkdir_p — create `dir` and any missing parents with `mode`.  Existing
 * directories are left as they are.
 *
 * Inputs:
 *   dir  — absolute directory path.
 *   mode — permission bits for directories created.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when the directory exists afterwards, -1 on failure.
 */
static int
mkdir_p(const char *dir, mode_t mode, char **err)
{
    char *buf = strdup(dir);            /* writable copy, cut at each '/'   */
    if (buf == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    for (char *p = buf + 1; ; p++) {
        if (*p == '/' || *p == '\0') {
            char saved = *p;
            *p = '\0';
            if (mkdir(buf, mode) != 0 && errno != EEXIST) {
                int e = errno;
                shared_db_set_err(err, "cannot create directory %s: %s", buf,
                                  strerror(e));
                free(buf);
                return -1;
            }
            *p = saved;
            if (saved == '\0') {
                break;
            }
        }
    }
    struct stat st;
    int ok = stat(dir, &st) == 0 && S_ISDIR(st.st_mode);
    free(buf);
    return ok ? 0 : shared_db_set_err(err, "%s is not a directory", dir);
}

/* shared_db_path_has_prefix — documented in shared_db_internal.h.         */
int
shared_db_path_has_prefix(const char *path, const char *prefix)
{
    size_t n = strlen(prefix);
    return strncmp(path, prefix, n) == 0
           && (path[n] == '\0' || path[n] == '/');
}

/* shared_db_path_in_home_dirs — documented in shared_db_internal.h.        */
int
shared_db_path_in_home_dirs(const char *path, const char *home,
                            const char *const *dirs, size_t n_dirs)
{
    /* The home directory both as given and as resolved, so a symlinked
     * home cannot hide one of the folders.                               */
    char home_real[PATH_MAX];
    const char *homes[2] = { home, realpath(home, home_real) };
    for (size_t h = 0; h < 2; h++) {
        if (homes[h] == NULL) {
            continue;
        }
        for (size_t i = 0; i < n_dirs; i++) {
            char *dir = str_printf("%s/%s", homes[h], dirs[i]);
            if (dir == NULL) {
                return -2;
            }
            int inside = shared_db_path_has_prefix(path, dir);
            free(dir);
            if (inside) {
                return (int)i;
            }
        }
    }
    return -1;
}

/* ===========================================================================
 * Path resolution
 * =========================================================================== */

/* shared_db_path_in — documented in shared_db_internal.h.                   */
char *
shared_db_path_in(const char *base_dir, char **err)
{
    char *pointer = str_printf("%s/%s", base_dir, SHARED_DB_POINTER_NAME);
    if (pointer == NULL) {
        shared_db_set_err(err, "out of memory");
        return NULL;
    }
    FILE *f = fopen(pointer, "r");
    if (f == NULL) {
        int e = errno;
        if (e != ENOENT) {
            shared_db_set_err(err, "cannot read %s: %s", pointer, strerror(e));
            free(pointer);
            return NULL;
        }
        free(pointer);
        if (mkdir_p(base_dir, 0700, err) != 0) {
            return NULL;
        }
        char *path = str_printf("%s/%s", base_dir, SHARED_DB_FILE_NAME);
        if (path == NULL) {
            shared_db_set_err(err, "out of memory");
        }
        return path;
    }
    char line[PATH_MAX + 2];            /* the one line, newline included   */
    char *got = fgets(line, sizeof line, f);
    fclose(f);
    if (got == NULL) {
        shared_db_set_err(err, "%s is empty; it must hold one absolute path",
                          pointer);
        free(pointer);
        return NULL;
    }
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) {
        line[--len] = '\0';
    }
    if (line[0] != '/') {
        shared_db_set_err(err, "%s does not hold an absolute path (\"%s\")",
                          pointer, line);
        free(pointer);
        return NULL;
    }
    free(pointer);
    return strdup(line);
}

/* shared_db_path — documented in shared_db.h.                               */
char *
shared_db_path(char **err)
{
    const char *env = getenv(SHARED_DB_ENV_VAR);
    if (env != NULL && env[0] != '\0') {
        if (env[0] != '/') {
            shared_db_set_err(err, "$%s must be an absolute path (\"%s\")",
                              SHARED_DB_ENV_VAR, env);
            return NULL;
        }
        return strdup(env);
    }
    char *base = hermit_dir(err);
    if (base == NULL) {
        return NULL;
    }
    char *path = shared_db_path_in(base, err);
    free(base);
    return path;
}

/* shared_db_set_default_path_in — documented in shared_db_internal.h.       */
int
shared_db_set_default_path_in(const char *base_dir, const char *path,
                              char **err)
{
    if (path != NULL && path[0] != '/') {
        return shared_db_set_err(err, "the default database must be an "
                                 "absolute path (\"%s\")", path);
    }
    char *pointer = str_printf("%s/%s", base_dir, SHARED_DB_POINTER_NAME);
    if (pointer == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    if (path == NULL) {
        int rc = 0;
        if (unlink(pointer) != 0 && errno != ENOENT) {
            int e = errno;
            rc = shared_db_set_err(err, "cannot remove %s: %s", pointer,
                                   strerror(e));
        }
        free(pointer);
        return rc;
    }
    if (mkdir_p(base_dir, 0700, err) != 0) {
        free(pointer);
        return -1;
    }
    char *tmp = str_printf("%s.tmp.%d", pointer, (int)getpid());
    if (tmp == NULL) {
        free(pointer);
        return shared_db_set_err(err, "out of memory");
    }
    int rc = -1;
    int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) {
        int e = errno;
        shared_db_set_err(err, "cannot create %s: %s", tmp, strerror(e));
    } else {
        size_t len = strlen(path);
        int ok = write(fd, path, len) == (ssize_t)len
                 && write(fd, "\n", 1) == 1
                 && fsync(fd) == 0;
        int e = errno;
        if (close(fd) != 0 && ok) {
            ok = 0;
            e = errno;
        }
        if (!ok) {
            shared_db_set_err(err, "cannot write %s: %s", tmp, strerror(e));
        } else if (rename(tmp, pointer) != 0) {
            e = errno;
            shared_db_set_err(err, "cannot replace %s: %s", pointer,
                              strerror(e));
        } else {
            rc = 0;
        }
        if (rc != 0) {
            unlink(tmp);
        }
    }
    free(tmp);
    free(pointer);
    return rc;
}

/* shared_db_set_default_path — documented in shared_db.h.                   */
int
shared_db_set_default_path(const char *path, char **err)
{
    const char *env = getenv(SHARED_DB_ENV_VAR);
    if (env != NULL && env[0] != '\0') {
        return shared_db_set_err(err, "$%s is set: the per-user default is "
                                 "not changed from a sandboxed run",
                                 SHARED_DB_ENV_VAR);
    }
    char *base = hermit_dir(err);
    if (base == NULL) {
        return -1;
    }
    int rc = shared_db_set_default_path_in(base, path, err);
    free(base);
    return rc;
}

/* ===========================================================================
 * Location check
 * =========================================================================== */

/* shared_db_absolute_path — documented in shared_db_internal.h.           */
char *
shared_db_absolute_path(const char *path, char **err)
{
    char resolved[PATH_MAX];
    if (realpath(path, resolved) != NULL) {
        char *out = strdup(resolved);
        if (out == NULL) {
            shared_db_set_err(err, "out of memory");
        }
        return out;
    }
    const char *slash = strrchr(path, '/');
    char *dir = slash == NULL ? strdup(".")
                : slash == path ? strdup("/")
                : strndup(path, (size_t)(slash - path));
    const char *name = slash == NULL ? path : slash + 1;
    if (dir == NULL) {
        shared_db_set_err(err, "out of memory");
        return NULL;
    }
    char *out = NULL;
    if (realpath(dir, resolved) == NULL) {
        int e = errno;
        shared_db_set_err(err, "the directory of %s does not exist: %s", path,
                          strerror(e));
    } else {
        out = str_printf("%s/%s", strcmp(resolved, "/") == 0 ? "" : resolved,
                         name);
        if (out == NULL) {
            shared_db_set_err(err, "out of memory");
        }
    }
    free(dir);
    return out;
}

/* shared_db_location_check — documented in shared_db_internal.h.            */
int
shared_db_location_check(const char *path, const char *home, char **err)
{
    if (path == NULL || path[0] != '/') {
        return shared_db_set_err(err, "the database path must be absolute "
                                 "(\"%s\")", path != NULL ? path : "(null)");
    }
    char *real = shared_db_absolute_path(path, err);
    if (real == NULL) {
        return -1;
    }
    char *dir = strndup(real, (size_t)(strrchr(real, '/') - real));
    struct statfs fs;
    if (dir == NULL || statfs(dir[0] != '\0' ? dir : "/", &fs) != 0) {
        int e = errno;
        shared_db_set_err(err, "cannot examine the volume holding %s: %s",
                          path, strerror(e));
        free(dir);
        free(real);
        return -1;
    }
    free(dir);
    int rc = 0;
    int cloud = (fs.f_flags & MNT_LOCAL) == 0 ? -1
              : shared_db_path_in_home_dirs(real, home, cloud_folders,
                                            sizeof cloud_folders
                                            / sizeof *cloud_folders);
    if ((fs.f_flags & MNT_LOCAL) == 0) {
        rc = shared_db_set_err(err, "%s is on a network volume (%s); the "
                               "shared database must be on a local disk, "
                               "where SQLite's WAL locking works", path,
                               fs.f_mntonname);
    } else if (cloud == -2) {
        rc = shared_db_set_err(err, "out of memory");
    } else if (cloud >= 0) {
        rc = shared_db_set_err(err, "%s is inside ~/%s, a cloud-synced "
                               "folder; a sync daemon can replace the file "
                               "under an open database, so the shared "
                               "database may not live there", path,
                               cloud_folders[cloud]);
    }
    free(real);
    return rc;
}

/* ===========================================================================
 * Opening
 * =========================================================================== */

/*
 * open_handle — sqlite3_open_v2 with the busy timeout set.
 *
 * Inputs:
 *   path  — file path.
 *   flags — SQLITE_OPEN_* flags (NOMUTEX is added).
 *   out   — out: the handle (NULL on failure).
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
open_handle(const char *path, int flags, sqlite3 **out, char **err)
{
    *out = NULL;
    sqlite3 *sq = NULL;
    if (sqlite3_open_v2(path, &sq, flags | SQLITE_OPEN_NOMUTEX, NULL)
        != SQLITE_OK) {
        shared_db_set_err(err, "cannot open %s: %s", path,
                          sq != NULL ? sqlite3_errmsg(sq) : "out of memory");
        sqlite3_close(sq);
        return -1;
    }
    sqlite3_busy_timeout(sq, SHARED_DB_BUSY_TIMEOUT_MS);
    *out = sq;
    return 0;
}

/* shared_db_file_uri — documented in shared_db_internal.h.                 */
char *
shared_db_file_uri(const char *path, const char *query)
{
    size_t len = strlen(path);
    char *uri = malloc(5 + 3 * len + 1 + strlen(query) + 1);
    if (uri == NULL) {
        return NULL;
    }
    char *o = uri + sprintf(uri, "file:");
    for (const unsigned char *p = (const unsigned char *)path; *p; p++) {
        if ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z')
            || (*p >= '0' && *p <= '9') || strchr("/._~-", *p) != NULL) {
            *o++ = (char)*p;
        } else {
            o += sprintf(o, "%%%02X", *p);
        }
    }
    sprintf(o, "?%s", query);
    return uri;
}

/*
 * inspect_file — read an existing file's stamps on a temporary read-only
 * connection, so a file that is refused is never opened for writing (a
 * read-write connection to a WAL file checkpoints it on close).  When the
 * file has no write-ahead log content (no -wal, or an empty one) the main
 * file is the whole truth, and it is read with immutable=1, which takes no
 * locks and creates no -wal / -shm beside a file that may not be ours.
 *
 * Inputs:
 *   path — existing, non-empty file.
 *   out  — out: its stamps.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 on success, -1 when the file cannot be read as a database.
 */
static int
inspect_file(const char *path, struct stamps *out, char **err)
{
    char *wal = str_printf("%s-wal", path);
    struct stat st;
    int has_log = wal == NULL || (stat(wal, &st) == 0 && st.st_size > 0);
    free(wal);
    char *uri = has_log ? NULL : shared_db_file_uri(path, "immutable=1");
    if (!has_log && uri == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    sqlite3 *sq = NULL;
    int rc = open_handle(uri != NULL ? uri : path,
                         SQLITE_OPEN_READONLY
                         | (uri != NULL ? SQLITE_OPEN_URI : 0), &sq, err);
    free(uri);
    if (rc != 0) {
        return -1;
    }
    char *msg = NULL;
    rc = read_stamps(sq, out, &msg);
    if (rc != 0) {
        shared_db_set_err(err, "%s cannot be read as a database: %s", path,
                          msg != NULL ? msg : "unknown error");
        free(msg);
    }
    sqlite3_close(sq);
    return rc;
}

/*
 * build_new_file — give the empty file at `tmp` the whole schema and both
 * stamps in one transaction, then switch it to WAL, and close it (which
 * folds the log back into the file and removes it).
 *
 * Inputs:
 *   tmp — path of a new, empty file only this call knows about.
 *   err — optional error out-param.
 *
 * Output:
 *   0 when `tmp` is a complete, closed shared database; -1 on failure.
 */
static int
build_new_file(const char *tmp, char **err)
{
    sqlite3 *sq = NULL;
    if (open_handle(tmp, SQLITE_OPEN_READWRITE, &sq, err) != 0) {
        return -1;
    }
    char stamp_sql[128];
    snprintf(stamp_sql, sizeof stamp_sql,
             "PRAGMA application_id = %d; PRAGMA user_version = %d",
             SHARED_DB_APPLICATION_ID, SHARED_DB_SCHEMA_VERSION);
    struct stamps s;
    int rc = shared_db_exec_sql(sq, "BEGIN IMMEDIATE", err);
    if (rc == 0
        && (shared_db_exec_sql(sq, SCHEMA_SQL, err) != 0
            || shared_db_exec_sql(sq, stamp_sql, err) != 0
            || shared_db_exec_sql(sq, "COMMIT", err) != 0)) {
        shared_db_exec_sql(sq, "ROLLBACK", NULL);
        rc = -1;
    }
    char *mode = rc == 0 ? query_text(sq, "PRAGMA journal_mode = WAL", err)
                         : NULL;
    if (rc == 0 && (mode == NULL || strcmp(mode, "wal") != 0)) {
        rc = mode == NULL ? -1
           : shared_db_set_err(err, "%s: SQLite would not switch to WAL "
                               "(journal_mode is \"%s\")", tmp, mode);
    }
    free(mode);
    if (rc == 0 && read_stamps(sq, &s, err) != 0) {
        rc = -1;
    } else if (rc == 0 && !is_current(&s)) {
        rc = shared_db_set_err(err, "%s: the version stamps did not stick",
                               tmp);
    }
    if (sqlite3_close(sq) != SQLITE_OK && rc == 0) {
        rc = shared_db_set_err(err, "%s: cannot close the new file", tmp);
    }
    return rc;
}

/*
 * link_exclusive — give the file at `from` the new name `to` without ever
 * replacing an existing file: link() (the source name stays, the caller
 * removes it), or, on a volume without hard links (ENOTSUP, EOPNOTSUPP,
 * EPERM, EXDEV), renamex_np with RENAME_EXCL (the source name is gone).
 * Either way an existing `to` fails with EEXIST.
 *
 * Inputs:
 *   from — existing file, in the same directory or volume as `to`.
 *   to   — the new name.
 *
 * Output:
 *   0 on success; -1 with errno set (EEXIST when `to` exists).
 */
static int
link_exclusive(const char *from, const char *to)
{
    if (link(from, to) == 0) {
        return 0;
    }
    if (errno != ENOTSUP && errno != EOPNOTSUPP && errno != EPERM
        && errno != EXDEV) {
        return -1;
    }
    return renamex_np(from, to, RENAME_EXCL);
}

/*
 * has_tmp_shape — is `name` exactly `prefix`, six letters or digits (what
 * mkstemp / mkdtemp put in place of "XXXXXX"), then one of `suffixes`?
 *
 * Inputs:
 *   name       — directory entry name.
 *   prefix     — the fixed start.
 *   suffixes   — accepted endings ("" for none).
 *   n_suffixes — how many.
 *
 * Output:
 *   1 when it has that shape, 0 when not.
 */
static int
has_tmp_shape(const char *name, const char *prefix,
              const char *const *suffixes, size_t n_suffixes)
{
    size_t plen = strlen(prefix);
    if (strncmp(name, prefix, plen) != 0) {
        return 0;
    }
    const char *p = name + plen;
    for (int i = 0; i < 6; i++) {
        if (!((p[i] >= 'a' && p[i] <= 'z') || (p[i] >= 'A' && p[i] <= 'Z')
              || (p[i] >= '0' && p[i] <= '9'))) {
            return 0;
        }
    }
    for (size_t i = 0; i < n_suffixes; i++) {
        if (strcmp(p + 6, suffixes[i]) == 0) {
            return 1;
        }
    }
    return 0;
}

/* A database file's sidecars, "" being the file itself.                    */
static const char *const db_sides[] = { "", "-wal", "-shm", "-journal" };

/*
 * sweep_stale_creations — remove crashed creations' leftovers beside
 * `path`: regular files (not links) in its directory named exactly
 * "." <file name> SHARED_DB_CREATE_TMP_INFIX + six mkstemp characters,
 * optionally followed by -wal / -shm / -journal, whose mtime is older than
 * SHARED_DB_TMP_STALE_SEC by the real clock (a creation in progress
 * elsewhere is never disturbed).  Best effort: what cannot be removed now
 * is tried again by the next creation.
 *
 * Inputs:
 *   path — absolute path of the database file about to be created.
 *
 * Output:
 *   none.
 */
static void
sweep_stale_creations(const char *path)
{
    const char *slash = strrchr(path, '/');
    char *dir = str_printf("%.*s", (int)(slash - path), path);
    char *prefix = str_printf(".%s" SHARED_DB_CREATE_TMP_INFIX, slash + 1);
    DIR *d = dir != NULL && prefix != NULL ? opendir(dir) : NULL;
    time_t now = time(NULL);
    struct dirent *ent;
    while (d != NULL && (ent = readdir(d)) != NULL) {
        if (!has_tmp_shape(ent->d_name, prefix, db_sides,
                           sizeof db_sides / sizeof *db_sides)) {
            continue;
        }
        char *p = str_printf("%s/%s", dir, ent->d_name);
        struct stat st;
        if (p != NULL && lstat(p, &st) == 0 && S_ISREG(st.st_mode)
            && now - st.st_mtime > SHARED_DB_TMP_STALE_SEC) {
            unlink(p);
        }
        free(p);
    }
    if (d != NULL) {
        closedir(d);
    }
    free(prefix);
    free(dir);
}

/*
 * remove_sides — unlink a temporary file and its -wal / -shm / -journal.
 * Only ever called on a name this module made with mkstemp.
 *
 * Inputs:
 *   tmp — the temporary file.
 *
 * Output:
 *   none.
 */
static void
remove_sides(const char *tmp)
{
    for (size_t i = 0; i < sizeof db_sides / sizeof *db_sides; i++) {
        char *p = str_printf("%s%s", tmp, db_sides[i]);
        if (p != NULL) {
            unlink(p);
            free(p);
        }
    }
}

/*
 * create_file — create the shared database at `path`, which does not
 * exist, atomically: build it complete under a hidden temporary name in
 * the same directory, then link_exclusive() it to `path`.  When `path`
 * appeared in the meantime (another process won the race) that file is
 * left for the caller to open and check.  The temporary name is always
 * removed; stale ones of crashed creations are swept first.
 *
 * Inputs:
 *   path — absolute path of the database file (its directory exists).
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when a file exists at `path` afterwards (ours or the winner's), -1
 *   on failure (nothing is left at `path` by this call).
 */
static int
create_file(const char *path, char **err)
{
    /* A log beside a missing database belongs to a file that was moved or
     * deleted: a new file must never inherit (or be read through) it.   */
    char *wal = str_printf("%s-wal", path);
    struct stat st;
    if (wal == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    int orphan_log = stat(wal, &st) == 0 && st.st_size > 0;
    free(wal);
    if (orphan_log) {
        return shared_db_set_err(err, "%s does not exist but %s-wal does "
                                 "and is not empty: the database was moved "
                                 "or deleted without its log; refused (put "
                                 "the file back, or move the -wal and -shm "
                                 "aside together)", path, path);
    }
    sweep_stale_creations(path);
    const char *slash = strrchr(path, '/');
    char *tmp = str_printf("%.*s/.%s" SHARED_DB_CREATE_TMP_INFIX "XXXXXX",
                           (int)(slash - path), path, slash + 1);
    if (tmp == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    int fd = mkstemp(tmp);
    if (fd < 0) {
        int e = errno;
        shared_db_set_err(err, "cannot create a temporary file beside %s: %s",
                          path, strerror(e));
        free(tmp);
        return -1;
    }
    close(fd);
    int rc = build_new_file(tmp, err);
    if (rc == 0) {
        char *tmp_wal = str_printf("%s-wal", tmp);
        int left = tmp_wal == NULL || stat(tmp_wal, &st) == 0;
        free(tmp_wal);
        if (left) {
            rc = shared_db_set_err(err, "%s: SQLite left a -wal behind after "
                                   "closing the new file", tmp);
        }
    }
    if (rc == 0 && link_exclusive(tmp, path) != 0 && errno != EEXIST) {
        int e = errno;
        rc = shared_db_set_err(err, "cannot create %s: %s", path, strerror(e));
    }
    /* Only our private temporary name and its sidecars: never `path`'s.  */
    remove_sides(tmp);
    free(tmp);
    return rc;
}

/* Defined with the backups below; open_connection backs a file up before
 * it migrates it.                                                          */
static int backup_run(shared_db *db, const char *name_prefix,
                      const char *spare_path, time_t now, char **out_path,
                      char **err);

/* How open_connection treats the file: the three public open calls.      */
enum open_mode {
    OPEN_CREATE,        /* shared_db_open: read-write, creates a missing file */
    OPEN_EXISTING,      /* shared_db_open_existing: read-write, never creates */
    OPEN_READONLY       /* shared_db_open_readonly: read-only, never creates  */
};

/*
 * open_connection — the body of shared_db_open, shared_db_open_existing and
 * shared_db_open_readonly.
 *
 * Inputs:
 *   path — absolute file path.
 *   mode — OPEN_CREATE creates a missing file; OPEN_EXISTING and
 *          OPEN_READONLY refuse it (OPEN_READONLY also opens read-only).
 *   err  — optional error out-param.
 *
 * Output:
 *   a new connection; NULL on refusal or error.
 */
static shared_db *
open_connection(const char *path, enum open_mode mode, char **err)
{
    int readonly = mode == OPEN_READONLY;
    char *home = shared_db_home_dir(err);
    if (home == NULL) {
        return NULL;
    }
    int loc = shared_db_location_check(path, home, err);
    free(home);
    if (loc != 0) {
        return NULL;
    }

    struct stat st;
    if (stat(path, &st) != 0) {
        if (mode != OPEN_CREATE) {
            shared_db_set_err(err, "%s does not exist; this connection only "
                              "opens an existing database and never creates "
                              "one (it may have been moved aside for a "
                              "restore)", path);
            return NULL;
        }
        if (create_file(path, err) != 0) {
            return NULL;
        }
        if (stat(path, &st) != 0) {
            shared_db_set_err(err, "%s vanished right after it was created",
                              path);
            return NULL;
        }
    }
    if (st.st_size == 0) {
        shared_db_set_err(err, "%s is an empty (0-byte) file; a shared "
                          "database is never empty (it is created complete), "
                          "so something truncated or pre-created it; "
                          "refused, left untouched", path);
        return NULL;
    }
    /* A read-write connection brings an older shared file up to date
     * (migrate, below); a read-only one only opens a current file.        */
    struct stamps s;
    if (inspect_file(path, &s, err) != 0) {
        return NULL;
    }
    if (!is_current(&s) && (readonly || !is_migratable(&s))) {
        refuse_stamps(path, &s, err);
        return NULL;
    }

    sqlite3 *sq = NULL;
    int flags = readonly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE;
    if (open_handle(path, flags, &sq, err) != 0) {
        return NULL;
    }
    /* Read again on this handle: the file may have changed since.         */
    if (read_stamps(sq, &s, err) != 0) {
        sqlite3_close(sq);
        return NULL;
    }
    if (!is_current(&s) && (readonly || !is_migratable(&s))) {
        refuse_stamps(path, &s, err);
        sqlite3_close(sq);
        return NULL;
    }

    if (!readonly) {
        char *mode = query_text(sq, "PRAGMA journal_mode = WAL", err);
        int wal = mode != NULL && strcmp(mode, "wal") == 0;
        if (mode != NULL && !wal) {
            shared_db_set_err(err, "%s: SQLite would not switch to WAL "
                              "(journal_mode is \"%s\"); refused", path, mode);
        }
        free(mode);
        if (!wal
            || shared_db_exec_sql(sq, "PRAGMA synchronous = NORMAL;"
                                      "PRAGMA foreign_keys = ON", err) != 0) {
            sqlite3_close(sq);
            return NULL;
        }
    }

    shared_db *db = calloc(1, sizeof *db);
    char *copy = strdup(path);
    if (db == NULL || copy == NULL) {
        shared_db_set_err(err, "out of memory");
    }
    if (db == NULL || copy == NULL
        || shared_db_query_i64(sq, &db->data_version, err,
                               "PRAGMA data_version") != 0) {
        free(db);
        free(copy);
        sqlite3_close(sq);
        return NULL;
    }
    db->sq = sq;
    db->path = copy;
    db->readonly = readonly;
    db->schema = s.user_version;

    /* An older file: a verified backup first (the module's own scheme, in
     * the backup folder), then the migration.  No backup, no migration.   */
    if (!is_current(&s)) {
        char *backup = NULL;
        char *why    = NULL;
        if (backup_run(db, SHARED_DB_MIGRATION_BACKUP_PREFIX, NULL, time(NULL),
                       &backup, &why) != 0) {
            shared_db_set_err(err, "%s: not migrated to schema version %d: "
                              "the backup that must come first failed: %s",
                              path, SHARED_DB_SCHEMA_VERSION,
                              why != NULL ? why : "unknown error");
            free(why);
            shared_db_close(db);
            return NULL;
        }
        free(backup);
        if (migrate(db->sq, path, err) != 0
            || shared_db_query_i64(db->sq, &db->data_version, err,
                                   "PRAGMA data_version") != 0) {
            shared_db_close(db);
            return NULL;
        }
        db->schema = SHARED_DB_SCHEMA_VERSION;
    }
    return db;
}

/* shared_db_open — documented in shared_db.h.                               */
shared_db *
shared_db_open(const char *path, char **err)
{
    return open_connection(path, OPEN_CREATE, err);
}

/* shared_db_open_existing — documented in shared_db.h.                      */
shared_db *
shared_db_open_existing(const char *path, char **err)
{
    return open_connection(path, OPEN_EXISTING, err);
}

/* shared_db_open_readonly — documented in shared_db.h.                      */
shared_db *
shared_db_open_readonly(const char *path, char **err)
{
    return open_connection(path, OPEN_READONLY, err);
}

/* shared_db_close — documented in shared_db.h.                              */
void
shared_db_close(shared_db *db)
{
    if (db == NULL) {
        return;
    }
    sqlite3_close(db->sq);
    free(db->path);
    free(db);
}

/* shared_db_handle — documented in shared_db.h.                             */
sqlite3 *
shared_db_handle(shared_db *db)
{
    return db->sq;
}

/* shared_db_file — documented in shared_db.h.                               */
const char *
shared_db_file(shared_db *db)
{
    return db->path;
}

/* shared_db_next_row — documented in shared_db.h.                           */
int
shared_db_next_row(sqlite3_stmt *st, int *failed)
{
    int rc = sqlite3_step(st);
    if (rc != SQLITE_ROW && rc != SQLITE_DONE) {
        fprintf(stderr, "shared_db: reading rows: %s (%s)\n",
                sqlite3_errmsg(sqlite3_db_handle(st)), sqlite3_sql(st));
        if (failed != NULL) {
            *failed = 1;
        }
    }
    return rc == SQLITE_ROW;
}

/*
 * check_schema — is the file still at the schema it was opened at?  When
 * another program has migrated it since, the connection
 * stops writing for good (PRAGMA query_only); reading goes on.
 *
 * Inputs:
 *   db  — open connection.
 *   err — optional error out-param.
 *
 * Output:
 *   0 when it is, -1 when it is not or cannot be told.
 */
static int
check_schema(shared_db *db, char **err)
{
    int64_t version = 0;
    if (shared_db_query_i64(db->sq, &version, err, "PRAGMA user_version") != 0) {
        return -1;
    }
    if (version == db->schema) {
        return 0;
    }
    shared_db_exec_sql(db->sq, "PRAGMA query_only = ON", NULL);
    return shared_db_set_err(err, "%s: updated to schema %lld by a newer app; "
                             "quit and reopen this one to go on", db->path,
                             (long long)version);
}

/*
 * take_data_version — read PRAGMA data_version and compare it with the
 * value this connection last saw, remembering the new one (the one place
 * shared_db_changed and shared_db_poll decide "changed").  What changed may
 * be the schema: check_schema then stops this connection's writes.
 *
 * Inputs:
 *   db  — open connection.
 *   err — optional error out-param.
 *
 * Output:
 *   1 when it moved (another connection committed), 0 when not, -1 when
 *   the PRAGMA failed (the remembered value is then unchanged).
 */
static int
take_data_version(shared_db *db, char **err)
{
    int64_t now = 0;
    if (shared_db_query_i64(db->sq, &now, err, "PRAGMA data_version") != 0) {
        return -1;
    }
    if (now == db->data_version) {
        return 0;
    }
    db->data_version = now;
    char *why = NULL;
    if (check_schema(db, &why) != 0) {
        fprintf(stderr, "shared_db: %s\n", why != NULL ? why : "?");
        free(why);
    }
    return 1;
}

/* shared_db_changed — documented in shared_db.h.                            */
int
shared_db_changed(shared_db *db)
{
    return take_data_version(db, NULL);
}

/* shared_db_poll — documented in shared_db.h.                               */
int
shared_db_poll(shared_db *db, int *changed, int64_t *rev_tasks,
               int64_t *rev_notes, char **err)
{
    *changed = 0;
    *rev_tasks = 0;
    *rev_notes = 0;
    if (shared_db_exec_sql(db->sq, "SAVEPOINT shared_db_poll", err) != 0) {
        return -1;
    }
    /* The SELECT opens the read snapshot (a SAVEPOINT alone does not);
     * data_version is then read inside that same snapshot.               */
    int64_t old_version = db->data_version;
    int rc = shared_db_rev(db, SHARED_DB_REV_TASKS, rev_tasks, err);
    if (rc == 0) {
        rc = shared_db_rev(db, SHARED_DB_REV_NOTES, rev_notes, err);
    }
    int moved = rc == 0 ? take_data_version(db, err) : -1;
    if (shared_db_exec_sql(db->sq, "RELEASE shared_db_poll",
                           moved < 0 ? NULL : err) != 0) {
        moved = -1;
    }
    if (moved < 0) {
        db->data_version = old_version;
        *rev_tasks = 0;
        *rev_notes = 0;
        return -1;
    }
    *changed = moved;
    return 0;
}

/* shared_db_rev — documented in shared_db.h.                                */
int
shared_db_rev(shared_db *db, const char *name, int64_t *rev, char **err)
{
    *rev = 0;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db->sq, "SELECT rev FROM change_rev WHERE name = ?",
                           -1, &st, NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "change_rev: %s",
                                 sqlite3_errmsg(db->sq));
    }
    sqlite3_bind_text(st, 1, name, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    int out = 0;
    if (rc == SQLITE_ROW) {
        *rev = sqlite3_column_int64(st, 0);
    } else if (rc == SQLITE_DONE) {
        out = shared_db_set_err(err, "change_rev has no row \"%s\"", name);
    } else {
        out = shared_db_set_err(err, "change_rev: %s", sqlite3_errmsg(db->sq));
    }
    sqlite3_finalize(st);
    return out;
}

/* ===========================================================================
 * Transactions
 * =========================================================================== */

/* shared_db_begin — documented in shared_db.h.                              */
int
shared_db_begin(shared_db *db, char **err)
{
    if (db->readonly) {
        return shared_db_set_err(err, "%s: read-only connection", db->path);
    }
    if (!sqlite3_get_autocommit(db->sq)) {
        return shared_db_set_err(err, "%s: a transaction is already open",
                                 db->path);
    }
    /* Under the write lock, so no migration can come in between.          */
    if (shared_db_exec_sql(db->sq, "BEGIN IMMEDIATE", err) != 0) {
        return -1;
    }
    if (check_schema(db, err) != 0) {
        shared_db_rollback(db);
        return -1;
    }
    return 0;
}

/* shared_db_commit — documented in shared_db.h.                             */
int
shared_db_commit(shared_db *db, char **err)
{
    if (shared_db_exec_sql(db->sq, "COMMIT", err) == 0) {
        return 0;
    }
    shared_db_rollback(db);
    return -1;
}

/* shared_db_rollback — documented in shared_db.h.                           */
int
shared_db_rollback(shared_db *db)
{
    if (sqlite3_get_autocommit(db->sq)) {
        return 0;
    }
    return shared_db_exec_sql(db->sq, "ROLLBACK", NULL);
}

/* ===========================================================================
 * shared_settings
 * =========================================================================== */

/* shared_settings_get — documented in shared_db.h.                          */
int
shared_settings_get(shared_db *db, const char *key, char **value, char **err)
{
    *value = NULL;
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db->sq,
                           "SELECT value FROM shared_settings WHERE key = ?",
                           -1, &st, NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "shared_settings: %s",
                                 sqlite3_errmsg(db->sq));
    }
    sqlite3_bind_text(st, 1, key, -1, SQLITE_TRANSIENT);
    int rc = sqlite3_step(st);
    int out = 0;
    if (rc == SQLITE_ROW) {
        const unsigned char *t = sqlite3_column_text(st, 0);
        *value = strdup(t != NULL ? (const char *)t : "");
        out = *value != NULL ? 1 : shared_db_set_err(err, "out of memory");
    } else if (rc != SQLITE_DONE) {
        out = shared_db_set_err(err, "shared_settings: %s",
                                sqlite3_errmsg(db->sq));
    }
    sqlite3_finalize(st);
    return out;
}

/* shared_settings_get_int — documented in shared_db.h.                      */
int
shared_settings_get_int(shared_db *db, const char *key, int64_t def,
                        int64_t *value, char **err)
{
    char *text = NULL;
    int rc = shared_settings_get(db, key, &text, err);
    *value = def;
    if (rc < 0) {
        return -1;
    }
    if (rc == 1 && text[0] != '\0') {
        char *end = NULL;
        errno = 0;
        long long v = strtoll(text, &end, 10);
        if (errno == 0 && *end == '\0') {
            *value = v;
        }
    }
    free(text);
    return 0;
}

/* shared_settings_set — documented in shared_db.h.                          */
int
shared_settings_set(shared_db *db, const char *key, const char *value,
                    char **err)
{
    sqlite3_stmt *st = NULL;
    const char *sql = value != NULL
        ? "INSERT OR REPLACE INTO shared_settings (key, value) VALUES (?, ?)"
        : "DELETE FROM shared_settings WHERE key = ?";
    if (sqlite3_prepare_v2(db->sq, sql, -1, &st, NULL) != SQLITE_OK) {
        return shared_db_set_err(err, "shared_settings: %s",
                                 sqlite3_errmsg(db->sq));
    }
    sqlite3_bind_text(st, 1, key, -1, SQLITE_TRANSIENT);
    if (value != NULL) {
        sqlite3_bind_text(st, 2, value, -1, SQLITE_TRANSIENT);
    }
    int rc = sqlite3_step(st) == SQLITE_DONE
             ? 0 : shared_db_set_err(err, "shared_settings: %s",
                                     sqlite3_errmsg(db->sq));
    sqlite3_finalize(st);
    return rc;
}

/* ===========================================================================
 * Integrity check
 * =========================================================================== */

/*
 * add_finding — append one finding.
 *
 * Inputs:
 *   out      — the list.
 *   kind     — what it is about.
 *   fmt, ... — printf format and arguments of its message.
 *
 * Output:
 *   0 on success, -1 when out of memory.
 */
static int __attribute__((format(printf, 3, 4)))
add_finding(shared_db_findings *out, enum shared_db_finding_kind kind,
            const char *fmt, ...)
{
    shared_db_finding *items = realloc(out->items,
                                       (out->count + 1) * sizeof *items);
    if (items == NULL) {
        return -1;
    }
    out->items = items;
    va_list ap;
    va_start(ap, fmt);
    char *msg = vstr_printf(fmt, ap);
    va_end(ap);
    if (msg == NULL) {
        return -1;
    }
    items[out->count].kind = kind;
    items[out->count].message = msg;
    out->count++;
    return 0;
}

/*
 * collect_rows — run a query whose rows are findings: each row's first
 * column (text) becomes one finding of `kind`, prefixed with `prefix`,
 * except a row equal to `skip_text` (NULL to skip nothing).  A query that
 * fails because the file is damaged (SQLITE_CORRUPT, SQLITE_NOTADB) is
 * itself an integrity finding, not a failure to check.
 *
 * Inputs:
 *   sq        — open handle.
 *   sql       — the query.
 *   kind      — finding kind for every row.
 *   prefix    — message prefix ("" for none).
 *   skip_text — row text that means "no finding" (e.g. "ok"), or NULL.
 *   out       — the list to append to.
 *   err       — optional error out-param.
 *
 * Output:
 *   0 on success, -1 when the query failed or memory ran out.
 */
static int
collect_rows(sqlite3 *sq, const char *sql, enum shared_db_finding_kind kind,
             const char *prefix, const char *skip_text,
             shared_db_findings *out, char **err)
{
    sqlite3_stmt *st = NULL;
    int rc = sqlite3_prepare_v2(sq, sql, -1, &st, NULL);
    while (rc == SQLITE_OK && (rc = sqlite3_step(st)) == SQLITE_ROW) {
        const unsigned char *t = sqlite3_column_text(st, 0);
        const char *text = t != NULL ? (const char *)t : "";
        if ((skip_text == NULL || strcmp(text, skip_text) != 0)
            && add_finding(out, kind, "%s%s", prefix, text) != 0) {
            sqlite3_finalize(st);
            return shared_db_set_err(err, "out of memory");
        }
        rc = SQLITE_OK;
    }
    sqlite3_finalize(st);
    if (rc == SQLITE_DONE) {
        return 0;
    }
    if ((rc & 0xff) != SQLITE_CORRUPT && (rc & 0xff) != SQLITE_NOTADB) {
        return shared_db_set_err(err, "%s (in: %.60s)", sqlite3_errmsg(sq),
                                 sql);
    }
    if (add_finding(out, SHARED_DB_FINDING_INTEGRITY,
                    "the file is damaged: %s (while running: %.60s)",
                    sqlite3_errmsg(sq), sql) != 0) {
        return shared_db_set_err(err, "out of memory");
    }
    return 0;
}

/*
 * collect_integrity — quick_check or integrity_check; every row other than
 * "ok" is a finding.  Shared by shared_db_check and backup verification.
 *
 * Inputs:
 *   sq   — open handle.
 *   full — nonzero for integrity_check.
 *   out  — the list to append to.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when the check ran, -1 when it could not.
 */
static int
collect_integrity(sqlite3 *sq, int full, shared_db_findings *out, char **err)
{
    return collect_rows(sq, full ? "PRAGMA integrity_check"
                                 : "PRAGMA quick_check",
                        SHARED_DB_FINDING_INTEGRITY,
                        full ? "integrity_check: " : "quick_check: ", "ok",
                        out, err);
}

/* The cross-table invariants: each query yields one message per violation. */
static const struct {
    enum shared_db_finding_kind kind;
    const char                 *sql;
} invariants[] = {
    { SHARED_DB_FINDING_NOTE_TASK_TASK,
      "SELECT printf('note_task uid %d: task %d does not exist',"
      " nt.uid, nt.task_id) FROM note_task nt"
      " WHERE NOT EXISTS (SELECT 1 FROM tasks t WHERE t.id = nt.task_id)"
      " ORDER BY nt.uid" },
    { SHARED_DB_FINDING_NOTE_TASK_NOTE,
      "SELECT printf('note_task uid %d: note %d does not exist',"
      " nt.uid, nt.note_id) FROM note_task nt"
      " WHERE NOT EXISTS (SELECT 1 FROM notes n WHERE n.id = nt.note_id)"
      " ORDER BY nt.uid" },
    { SHARED_DB_FINDING_UID_SEQ,
      "SELECT 'action_uid_seq has no row (id = 1)'"
      " WHERE NOT EXISTS (SELECT 1 FROM action_uid_seq WHERE id = 1)"
      " UNION ALL "
      "SELECT printf('action_uid_seq.next is %d but the largest note_task"
      " uid is %d', s.next, m.u)"
      " FROM action_uid_seq s, (SELECT MAX(uid) AS u FROM note_task) m"
      " WHERE s.id = 1 AND m.u IS NOT NULL AND s.next <= m.u" },
    { SHARED_DB_FINDING_SUBTASK_PARENT,
      "SELECT printf('task %d: parent task %d does not exist',"
      " c.id, c.parent_id) FROM tasks c WHERE c.parent_id IS NOT NULL"
      " AND NOT EXISTS (SELECT 1 FROM tasks p WHERE p.id = c.parent_id)"
      " ORDER BY c.id" },
    { SHARED_DB_FINDING_SUBTASK_DEPTH,
      "SELECT printf('task %d: its parent %d is itself a subtask of %d',"
      " c.id, p.id, p.parent_id)"
      " FROM tasks c JOIN tasks p ON p.id = c.parent_id"
      " WHERE p.parent_id IS NOT NULL ORDER BY c.id" },
    { SHARED_DB_FINDING_TAG_UNUSED,
      "SELECT printf('tag %d (%s): no note or task carries it', g.id, g.name)"
      " FROM tags g"
      " WHERE NOT EXISTS (SELECT 1 FROM note_tags WHERE tag_id = g.id)"
      " AND NOT EXISTS (SELECT 1 FROM task_tags WHERE tag_id = g.id)"
      " ORDER BY g.id" },
    { SHARED_DB_FINDING_CHANGE_REV,
      "SELECT printf('change_rev has no row \"%s\"', v.name)"
      " FROM (SELECT '" SHARED_DB_REV_TASKS "' AS name"
      " UNION ALL SELECT '" SHARED_DB_REV_NOTES "'"
      " UNION ALL SELECT '" SHARED_DB_REV_BROWSER "') v"
      " WHERE NOT EXISTS (SELECT 1 FROM change_rev c WHERE c.name = v.name)" },
};

/*
 * check_body — every check of shared_db_check, inside its transaction.
 *
 * Inputs:
 *   sq   — open handle.
 *   full — nonzero for integrity_check.
 *   out  — the list to append to.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when every check ran, -1 when one could not.
 */
static int
check_body(sqlite3 *sq, int full, shared_db_findings *out, char **err)
{
    if (collect_integrity(sq, full, out, err) != 0
        || collect_rows(sq,
               "SELECT printf('%s rowid %d: no row in %s for foreign key %d',"
               " \"table\", rowid, parent, fkid)"
               " FROM pragma_foreign_key_check",
               SHARED_DB_FINDING_FOREIGN_KEY, "", NULL, out, err) != 0) {
        return -1;
    }
    struct stamps s;
    if (read_stamps(sq, &s, err) != 0) {
        return -1;
    }
    if (s.application_id != SHARED_DB_APPLICATION_ID
        && add_finding(out, SHARED_DB_FINDING_STAMP,
                       "application_id is 0x%08llX, expected 0x%08X",
                       (unsigned long long)s.application_id,
                       SHARED_DB_APPLICATION_ID) != 0) {
        return shared_db_set_err(err, "out of memory");
    }
    if (s.user_version != SHARED_DB_SCHEMA_VERSION
        && add_finding(out, SHARED_DB_FINDING_STAMP,
                       "user_version is %lld, expected %d",
                       (long long)s.user_version,
                       SHARED_DB_SCHEMA_VERSION) != 0) {
        return shared_db_set_err(err, "out of memory");
    }
    /* Only a connection that can write must find WAL: a read-only look at
     * a backup (rollback-journal by design) is not a finding.             */
    char *mode = query_text(sq, "PRAGMA journal_mode", err);
    if (mode == NULL) {
        return -1;
    }
    int bad_mode = strcmp(mode, "wal") != 0
                   && sqlite3_db_readonly(sq, "main") == 0;
    int rc = bad_mode
             ? add_finding(out, SHARED_DB_FINDING_JOURNAL_MODE,
                           "journal_mode is \"%s\", expected \"wal\"", mode)
             : 0;
    free(mode);
    if (rc != 0) {
        return shared_db_set_err(err, "out of memory");
    }
    for (size_t i = 0; i < sizeof invariants / sizeof *invariants; i++) {
        if (collect_rows(sq, invariants[i].sql, invariants[i].kind, "", NULL,
                         out, err) != 0) {
            return -1;
        }
    }
    return 0;
}

/* shared_db_check — documented in shared_db.h.                              */
int
shared_db_check(shared_db *db, int full, shared_db_findings *out, char **err)
{
    out->items = NULL;
    out->count = 0;
    int own_txn = sqlite3_get_autocommit(db->sq);
    if (own_txn && shared_db_exec_sql(db->sq, "BEGIN", err) != 0) {
        return -1;
    }
    int rc = check_body(db->sq, full, out, err);
    if (own_txn && shared_db_exec_sql(db->sq, "COMMIT", NULL) != 0) {
        shared_db_rollback(db);
    }
    if (rc != 0) {
        shared_db_findings_free(out);
    }
    return rc;
}

/* shared_db_findings_free — documented in shared_db.h.                      */
void
shared_db_findings_free(shared_db_findings *findings)
{
    if (findings == NULL) {
        return;
    }
    for (size_t i = 0; i < findings->count; i++) {
        free(findings->items[i].message);
    }
    free(findings->items);
    findings->items = NULL;
    findings->count = 0;
}

/* shared_db_check_summary — documented in shared_db.h.                      */
int
shared_db_check_summary(shared_db *db, int full, char **detail, char **err)
{
    *detail = NULL;
    shared_db_findings found;
    if (shared_db_check(db, full, &found, err) != 0) {
        return -1;
    }
    if (found.count == 0) {
        return 0;
    }
    size_t len = 0;
    for (size_t i = 0; i < found.count; i++) {
        len += strlen(found.items[i].message) + 1;
    }
    char *text = malloc(len);
    int rc = 1;
    if (text == NULL) {
        rc = shared_db_set_err(err, "out of memory");
    } else {
        char *o = text;
        for (size_t i = 0; i < found.count; i++) {
            size_t n = strlen(found.items[i].message);
            memcpy(o, found.items[i].message, n);
            o += n;
            *o++ = i + 1 < found.count ? '\n' : '\0';
        }
        *detail = text;
    }
    shared_db_findings_free(&found);
    return rc;
}

/* shared_db_check_file — documented in shared_db.h.                         */
int
shared_db_check_file(const char *path, int full, int *ran, char **detail,
                     char **err)
{
    *detail = NULL;
    if (ran != NULL) {
        *ran = 0;
    }
    shared_db *db = shared_db_open_readonly(path, err);
    if (db == NULL) {
        return -1;
    }
    int rc = shared_db_check_summary(db, full, detail, err);
    shared_db_close(db);
    if (ran != NULL) {
        *ran = rc >= 0;
    }
    return rc;
}

/* ===========================================================================
 * Backups
 * =========================================================================== */

/* The integer backup-policy keys: default and range.  `flag`: any nonzero
 * value means 1.                                                            */
static const struct {
    const char *key;
    int64_t     def;
    int64_t     min;
    int64_t     max;
    int         flag;
} backup_policy[] = {
    { SHARED_SETTING_BACKUP_ENABLED, SHARED_BACKUP_ENABLED_DEFAULT, 0, 1, 1 },
    { SHARED_SETTING_BACKUP_INTERVAL_MIN, SHARED_BACKUP_INTERVAL_MIN_DEFAULT,
      0, SHARED_BACKUP_INTERVAL_MIN_MAX, 0 },
    { SHARED_SETTING_BACKUP_KEEP, SHARED_BACKUP_KEEP_DEFAULT,
      SHARED_BACKUP_KEEP_MIN, SHARED_BACKUP_KEEP_MAX, 0 },
    { SHARED_SETTING_BACKUP_LAST_AT, 0, INT64_MIN, INT64_MAX, 0 },
    { SHARED_SETTING_BACKUP_CLAIM_AT, 0, INT64_MIN, INT64_MAX, 0 },
};

/* shared_backup_policy_get — documented in shared_db.h.                     */
int
shared_backup_policy_get(shared_db *db, const char *key, int64_t *value,
                         char **err)
{
    for (size_t i = 0; i < sizeof backup_policy / sizeof *backup_policy;
         i++) {
        if (strcmp(key, backup_policy[i].key) != 0) {
            continue;
        }
        int64_t v = backup_policy[i].def;
        int rc = shared_settings_get_int(db, key, backup_policy[i].def, &v,
                                         err);
        if (rc != 0) {
            v = backup_policy[i].def;
        } else if (backup_policy[i].flag) {
            v = v != 0;
        } else {
            v = v < backup_policy[i].min ? backup_policy[i].min
              : v > backup_policy[i].max ? backup_policy[i].max : v;
        }
        *value = v;
        return rc;
    }
    *value = 0;
    return shared_db_set_err(err, "\"%s\" is not a backup-policy setting",
                             key);
}

/* Bytes enough for a series' key prefix and any SHARED_SETTING_BACKUP_*.   */
#define SERIES_KEY_MAX 64

/*
 * series_key — the key under which one series records its passes.
 *
 * Inputs:
 *   series — the series.
 *   key    — SHARED_SETTING_BACKUP_LAST_AT, _SAME_AT, _CLAIM_AT or
 *            _LAST_ERROR.
 *   buf    — SERIES_KEY_MAX bytes for the answer.
 *
 * Output:
 *   buf, holding the series' key prefix and `key`.
 */
static const char *
series_key(const shared_backup_series *series, const char *key, char *buf)
{
    snprintf(buf, SERIES_KEY_MAX, "%s%s", series->key_prefix, key);
    return buf;
}

/* shared_db_set_backup_dir — documented in shared_db.h.                     */
int
shared_db_set_backup_dir(shared_db *db, const char *path, char **err)
{
    const char *key = SHARED_SETTING_BACKUP_DIR;
    if (path == NULL || path[0] == '\0') {
        return shared_settings_set(db, key, NULL, err);
    }
    struct stat st;
    if (path[0] != '/') {
        return shared_db_set_err(err, "the backup folder must be an absolute "
                                 "path (\"%s\")", path);
    }
    if (stat(path, &st) != 0 || !S_ISDIR(st.st_mode)) {
        return shared_db_set_err(err, "%s is not a folder", path);
    }
    if (access(path, W_OK | X_OK) != 0) {
        return shared_db_set_err(err, "%s is not writable", path);
    }
    return shared_settings_set(db, key, path, err);
}

/* shared_db_backup_dir — documented in shared_db.h.                         */
char *
shared_db_backup_dir(shared_db *db, char **err)
{
    char *dir = NULL;
    if (shared_settings_get(db, SHARED_SETTING_BACKUP_DIR, &dir, err) < 0) {
        return NULL;
    }
    if (dir != NULL && dir[0] == '\0') {
        free(dir);
        dir = NULL;
    }
    if (dir != NULL && dir[0] != '/') {
        shared_db_set_err(err, "the backup directory must be an absolute path "
                          "(\"%s\")", dir);
        free(dir);
        return NULL;
    }
    if (dir == NULL) {
        /* The default folder in the open database's own directory
         * (db->path is absolute, so it has a '/').                        */
        const char *slash = strrchr(db->path, '/');
        dir = str_printf("%.*s/%s", (int)(slash - db->path), db->path,
                         SHARED_DB_BACKUP_DIR_NAME);
        if (dir == NULL) {
            shared_db_set_err(err, "out of memory");
            return NULL;
        }
    }
    if (mkdir_p(dir, 0700, err) != 0) {
        free(dir);
        return NULL;
    }
    return dir;
}

/*
 * is_backup_name — does a directory entry name a backup of this series:
 * its name prefix, 8 digits, '-', 6 digits, 'Z', optional "_" + 2 digits,
 * its name suffix?
 *
 * Inputs:
 *   series — the series.
 *   name   — directory entry name.
 *
 * Output:
 *   1 when it does, 0 when not.
 */
static int
is_backup_name(const shared_backup_series *series, const char *name)
{
    size_t plen = strlen(series->name_prefix);
    if (strncmp(name, series->name_prefix, plen) != 0) {
        return 0;
    }
    const char *p = name + plen;
    for (int i = 0; i < 16; i++) {
        int ok = i == 8 ? p[i] == '-'
               : i == 15 ? p[i] == 'Z'
               : p[i] >= '0' && p[i] <= '9';
        if (!ok) {
            return 0;
        }
    }
    p += 16;
    if (p[0] == '_') {
        if (p[1] < '0' || p[1] > '9' || p[2] < '0' || p[2] > '9') {
            return 0;
        }
        p += 3;
    }
    return strcmp(p, series->name_suffix) == 0;
}

/*
 * is_tmp_dir_name — does a directory entry name a backup's private
 * temporary directory: SHARED_DB_BACKUP_TMP_PREFIX and exactly the six
 * letters or digits mkdtemp puts in place of "XXXXXX"?
 *
 * Inputs:
 *   name — directory entry name.
 *
 * Output:
 *   1 when it does, 0 when not.
 */
static int
is_tmp_dir_name(const char *name)
{
    static const char *const none[] = { "" };
    return has_tmp_shape(name, SHARED_DB_BACKUP_TMP_PREFIX, none, 1);
}

/*
 * for_each_tmp_file — call `fn` on every regular file directly inside a
 * backup's temporary directory (subdirectories and links are skipped).
 *
 * Inputs:
 *   dir — the directory.
 *   fn  — called with the file's path and its stat.
 *   ctx — passed to fn.
 *
 * Output:
 *   0 when the directory was read, -1 when it could not be opened.
 */
static int
for_each_tmp_file(const char *dir,
                  void (*fn)(const char *path, const struct stat *st,
                             void *ctx),
                  void *ctx)
{
    DIR *d = opendir(dir);
    if (d == NULL) {
        return -1;
    }
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        char *path = str_printf("%s/%s", dir, ent->d_name);
        struct stat st;
        if (path != NULL && lstat(path, &st) == 0 && S_ISREG(st.st_mode)) {
            fn(path, &st, ctx);
        }
        free(path);
    }
    closedir(d);
    return 0;
}

/*
 * note_newest — for_each_tmp_file callback: raise *(time_t *)ctx to the
 * file's mtime.
 *
 * Inputs:
 *   path — unused.
 *   st   — the file's stat.
 *   ctx  — the time_t to raise.
 *
 * Output:
 *   none.
 */
static void
note_newest(const char *path, const struct stat *st, void *ctx)
{
    (void)path;
    time_t *newest = ctx;
    if (st->st_mtime > *newest) {
        *newest = st->st_mtime;
    }
}

/*
 * unlink_file — for_each_tmp_file callback: remove the file.
 *
 * Inputs:
 *   path — the file.
 *   st   — unused.
 *   ctx  — unused.
 *
 * Output:
 *   none.
 */
static void
unlink_file(const char *path, const struct stat *st, void *ctx)
{
    (void)st;
    (void)ctx;
    unlink(path);
}

/*
 * remove_tmp_dir — delete a backup's private temporary directory: every
 * regular file directly inside it, then the directory (which stays when
 * anything else is in it).
 *
 * Inputs:
 *   dir — a directory made by mkdtemp, or a leftover of exactly that name
 *         shape (is_tmp_dir_name).
 *
 * Output:
 *   none.
 */
static void
remove_tmp_dir(const char *dir)
{
    if (for_each_tmp_file(dir, unlink_file, NULL) == 0) {
        rmdir(dir);
    }
}

/*
 * clean_stale — remove crashed runs' leftovers from the backup directory:
 * directories (not links) named exactly like a backup's temporary
 * directory whose newest mtime — of the directory and of the files in it —
 * is older than SHARED_DB_TMP_STALE_SEC by the real clock, so a run
 * still in progress elsewhere is never disturbed.  Best effort: one that
 * cannot be removed now is tried again next run.
 *
 * Inputs:
 *   dir — the backup directory.
 *
 * Output:
 *   none.
 */
static void
clean_stale(const char *dir)
{
    DIR *d = opendir(dir);
    if (d == NULL) {
        return;
    }
    time_t now = time(NULL);
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (!is_tmp_dir_name(ent->d_name)) {
            continue;
        }
        char *path = str_printf("%s/%s", dir, ent->d_name);
        struct stat st;
        if (path != NULL && lstat(path, &st) == 0 && S_ISDIR(st.st_mode)) {
            time_t newest = st.st_mtime;
            if (for_each_tmp_file(path, note_newest, &newest) == 0
                && now - newest > SHARED_DB_TMP_STALE_SEC) {
                remove_tmp_dir(path);
            }
        }
        free(path);
    }
    closedir(d);
}

/*
 * utc_stamp — a time as the names of backups and set-aside folders carry
 * it: "YYYYMMDD-HHMMSSZ", UTC.
 *
 * Inputs:
 *   now   — the time.
 *   stamp — receives it.
 *   size  — size of stamp.
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
utc_stamp(time_t now, char *stamp, size_t size, char **err)
{
    struct tm tm;
    if (gmtime_r(&now, &tm) == NULL
        || strftime(stamp, size, "%Y%m%d-%H%M%SZ", &tm) == 0) {
        return shared_db_set_err(err, "cannot format the time for a name");
    }
    return 0;
}

/*
 * publish_backup — give the verified copy its final name in `dir`: the
 * UTC time `now` as "YYYYMMDD-HHMMSSZ" between the series' name prefix and
 * suffix, or the first free "_NN" variant.  link_exclusive fails with EEXIST instead of
 * replacing a file, so no existing file is ever overwritten.
 *
 * Inputs:
 *   series — the series.
 *   copy   — the verified copy (in the private temporary directory).
 *   dir    — backup directory.
 *   now    — the time the name records.
 *   err    — optional error out-param.
 *
 * Output:
 *   malloc'd final path; NULL on failure.
 */
static char *
publish_backup(const shared_backup_series *series, const char *copy,
               const char *dir, time_t now, char **err)
{
    char stamp[32];
    if (utc_stamp(now, stamp, sizeof stamp, err) != 0) {
        return NULL;
    }
    for (int seq = 0; seq < 100; seq++) {
        char *path = seq == 0
            ? str_printf("%s/%s%s%s", dir, series->name_prefix, stamp,
                         series->name_suffix)
            : str_printf("%s/%s%s_%02d%s", dir, series->name_prefix, stamp,
                         seq, series->name_suffix);
        if (path == NULL) {
            shared_db_set_err(err, "out of memory");
            return NULL;
        }
        if (link_exclusive(copy, path) == 0) {
            return path;
        }
        int e = errno;
        if (e != EEXIST) {
            shared_db_set_err(err, "cannot create %s: %s", path, strerror(e));
            free(path);
            return NULL;
        }
        free(path);
    }
    shared_db_set_err(err, "every backup name for %s in %s is taken", stamp,
                      dir);
    return NULL;
}

/*
 * verify_backup — open a backup read-only and require integrity_check
 * "ok", our application_id and the schema version of the file it was made
 * from (the current one, or an older one for the backup a migration makes
 * first).
 *
 * Inputs:
 *   path    — the backup file.
 *   version — the user_version the copy must carry.
 *   err     — optional error out-param.
 *
 * Output:
 *   0 when the copy is good, -1 when not.
 */
static int
verify_backup(const char *path, int64_t version, char **err)
{
    sqlite3 *sq = NULL;
    if (open_handle(path, SQLITE_OPEN_READONLY, &sq, err) != 0) {
        return -1;
    }
    shared_db_findings found = { NULL, 0 };
    struct stamps s;
    int rc = collect_integrity(sq, 1, &found, err);
    if (rc == 0 && found.count > 0) {
        rc = shared_db_set_err(err, "backup %s failed verification: %s", path,
                               found.items[0].message);
    }
    if (rc == 0 && read_stamps(sq, &s, err) != 0) {
        rc = -1;
    } else if (rc == 0 && (s.application_id != SHARED_DB_APPLICATION_ID
                           || s.user_version != version)) {
        rc = refuse_stamps(path, &s, err);
    }
    shared_db_findings_free(&found);
    sqlite3_close(sq);
    return rc;
}

/*
 * compare_names — qsort comparator over char * entries (strcmp order).
 *
 * Inputs:
 *   a, b — pointers to char * elements.
 *
 * Output:
 *   <0, 0, >0 as strcmp.
 */
static int
compare_names(const void *a, const void *b)
{
    return strcmp(*(char *const *)a, *(char *const *)b);
}

/*
 * free_names — free a list list_backups made.
 *
 * Inputs:
 *   names — the list, or NULL.
 *   count — how many.
 *
 * Output:
 *   none.
 */
static void
free_names(char **names, size_t count)
{
    for (size_t i = 0; i < count; i++) {
        free(names[i]);
    }
    free(names);
}

/*
 * list_backups — the names of a series' backups in `dir`, oldest first
 * (by name, which is chronological).
 *
 * Inputs:
 *   series — the series.
 *   dir    — backup directory.
 *   names  — out: the malloc'd list (free_names it; NULL when empty or on
 *            failure).
 *   count  — out: how many.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 when the directory could not be read.
 */
static int
list_backups(const shared_backup_series *series, const char *dir,
             char ***names, size_t *count, char **err)
{
    *names = NULL;
    *count = 0;
    DIR *d = opendir(dir);
    if (d == NULL) {
        int e = errno;
        return shared_db_set_err(err, "cannot read %s: %s", dir, strerror(e));
    }
    int rc = 0;
    struct dirent *ent;
    while (rc == 0 && (ent = readdir(d)) != NULL) {
        if (!is_backup_name(series, ent->d_name)) {
            continue;
        }
        char **grown = realloc(*names, (*count + 1) * sizeof **names);
        char *name = grown != NULL ? strdup(ent->d_name) : NULL;
        if (grown != NULL) {
            *names = grown;
        }
        if (name == NULL) {
            rc = shared_db_set_err(err, "out of memory");
        } else {
            (*names)[(*count)++] = name;
        }
    }
    closedir(d);
    if (rc != 0) {
        free_names(*names, *count);
        *names = NULL;
        *count = 0;
    } else if (*count > 1) {
        qsort(*names, *count, sizeof **names, compare_names);
    }
    return rc;
}

/*
 * newest_good — the newest backup the series knows to be good.
 *
 * Inputs:
 *   series — the series.
 *   dir    — backup directory.
 *   names  — list_backups' answer, oldest first.
 *   count  — how many.
 *
 * Output:
 *   its index; `count` when none is known to be.
 */
static size_t
newest_good(const shared_backup_series *series, const char *dir,
            char **names, size_t count)
{
    for (size_t i = series->good != NULL ? count : 0; i > 0; i--) {
        char *path = str_printf("%s/%s", dir, names[i - 1]);
        int good = path != NULL && series->good(path, series->ctx);
        free(path);
        if (good) {
            return i - 1;
        }
    }
    return count;
}

/*
 * is_file — whether a stat result is that of the file at a path, compared by
 * device and inode.
 *
 * Inputs:
 *   st   — the stat result.
 *   path — the path; NULL for none.
 *
 * Output:
 *   1 when it is, 0 when not or there is no such file.
 */
static int
is_file(const struct stat *st, const char *path)
{
    struct stat other;
    return path != NULL && stat(path, &other) == 0
           && st->st_dev == other.st_dev && st->st_ino == other.st_ino;
}

/*
 * prune_backups — delete the oldest backups of a series in `dir` beyond
 * `keep`.  Only names of the series' shape are considered, and never the
 * live file, the series' spare_path (is_file) or the newest backup the
 * series knows to be good (newest_good).
 *
 * Inputs:
 *   series — the series.
 *   dir    — backup directory.
 *   keep   — how many to retain (>= 1).
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 when the directory could not be read or a delete
 *   failed.
 */
static int
prune_backups(const shared_backup_series *series, const char *dir,
              int64_t keep, char **err)
{
    char **names = NULL;
    size_t count = 0;
    int rc = list_backups(series, dir, &names, &count, err);
    if (rc == 0 && (int64_t)count > keep) {
        size_t good = newest_good(series, dir, names, count);
        for (size_t i = 0; i < count - (size_t)keep; i++) {
            if (i == good) {
                continue;
            }
            char *path = str_printf("%s/%s", dir, names[i]);
            struct stat st;
            if (path == NULL) {
                rc = shared_db_set_err(err, "out of memory");
            } else if (stat(path, &st) == 0
                       && (is_file(&st, series->live_path)
                           || is_file(&st, series->spare_path))) {
                /* The live file, or the one to spare: never touched.      */
            } else if (unlink(path) != 0 && errno != ENOENT && rc == 0) {
                int e = errno;
                rc = shared_db_set_err(err, "cannot delete old backup %s: %s",
                                       path, strerror(e));
            }
            free(path);
        }
    }
    free_names(names, count);
    return rc;
}

/*
 * newest_backup — the newest backup of a series in `dir`.
 *
 * Inputs:
 *   series — the series.
 *   dir    — backup directory.
 *
 * Output:
 *   malloc'd path; NULL when there is none or the folder cannot be read
 *   (the pass then simply makes a copy).
 */
static char *
newest_backup(const shared_backup_series *series, const char *dir)
{
    char **names = NULL;
    size_t count = 0;
    char *path = NULL;
    if (list_backups(series, dir, &names, &count, NULL) == 0 && count > 0) {
        path = str_printf("%s/%s", dir, names[count - 1]);
    }
    free_names(names, count);
    return path;
}

/*
 * same_rows — whether a query gives the same rows, value for value and in
 * the same order, on two connections.
 *
 * Inputs:
 *   a, b — the connections.
 *   sql  — the query; NULL (out of memory making it) is no match.
 *
 * Output:
 *   1 when it does, 0 when not or when either fails.
 */
static int
same_rows(sqlite3 *a, sqlite3 *b, const char *sql)
{
    sqlite3_stmt *sa = NULL, *sb = NULL;
    int same = sql != NULL
               && sqlite3_prepare_v2(a, sql, -1, &sa, NULL) == SQLITE_OK
               && sqlite3_prepare_v2(b, sql, -1, &sb, NULL) == SQLITE_OK
               && sqlite3_column_count(sa) == sqlite3_column_count(sb);
    int columns = same ? sqlite3_column_count(sa) : 0;
    int ra = SQLITE_ROW;
    while (same && ra == SQLITE_ROW) {
        ra = sqlite3_step(sa);
        same = (ra == SQLITE_ROW || ra == SQLITE_DONE)
               && sqlite3_step(sb) == ra;
        for (int i = 0; same && ra == SQLITE_ROW && i < columns; i++) {
            int type = sqlite3_column_type(sa, i);
            if (type != sqlite3_column_type(sb, i)) {
                same = 0;
            } else if (type == SQLITE_INTEGER) {
                same = sqlite3_column_int64(sa, i)
                       == sqlite3_column_int64(sb, i);
            } else if (type == SQLITE_FLOAT) {
                same = sqlite3_column_double(sa, i)
                       == sqlite3_column_double(sb, i);
            } else if (type != SQLITE_NULL) {
                const void *va = sqlite3_column_blob(sa, i);
                const void *vb = sqlite3_column_blob(sb, i);
                int size = sqlite3_column_bytes(sa, i);
                same = size == sqlite3_column_bytes(sb, i)
                       && (size == 0
                           || (va != NULL && vb != NULL
                               && memcmp(va, vb, (size_t)size) == 0));
            }
        }
    }
    sqlite3_finalize(sa);
    sqlite3_finalize(sb);
    return same;
}

/*
 * same_content — whether two backups hold the same database: version,
 * schema and every row but those in which backup passes record themselves
 * (which each pass changes).  Both are VACUUM INTO copies, so equal tables
 * are stored, and read here, in the same order.
 *
 * Inputs:
 *   path_a, path_b — the backups.
 *
 * Output:
 *   1 when they do, 0 when not or when either cannot be read to its end.
 */
static int
same_content(const char *path_a, const char *path_b)
{
    sqlite3 *a = NULL, *b = NULL;
    sqlite3_stmt *tables = NULL;
    int same = open_handle(path_a, SQLITE_OPEN_READONLY, &a, NULL) == 0
               && open_handle(path_b, SQLITE_OPEN_READONLY, &b, NULL) == 0
               && same_rows(a, b, "PRAGMA user_version")
               && same_rows(a, b, "SELECT type, name, sql FROM sqlite_schema"
                                  " ORDER BY type, name")
               && sqlite3_prepare_v2(a, "SELECT name FROM sqlite_schema"
                                        " WHERE type = 'table'"
                                        " AND substr(name, 1, 7) <> 'sqlite_'",
                                     -1, &tables, NULL)
                  == SQLITE_OK;
    int rc = SQLITE_ROW;
    while (same && (rc = sqlite3_step(tables)) == SQLITE_ROW) {
        const char *name = (const char *)sqlite3_column_text(tables, 0);
        char *sql = sqlite3_mprintf(
            "SELECT * FROM \"%w\" NOT INDEXED%s", name,
            strcmp(name, "shared_settings") != 0 ? ""
                : " WHERE key NOT LIKE '%" SHARED_SETTING_BACKUP_LAST_AT "'"
                  " AND key NOT LIKE '%" SHARED_SETTING_BACKUP_SAME_AT "'"
                  " AND key NOT LIKE '%" SHARED_SETTING_BACKUP_CLAIM_AT "'"
                  " AND key NOT LIKE '%" SHARED_SETTING_BACKUP_LAST_ERROR "'");
        same = same_rows(a, b, sql);
        sqlite3_free(sql);
    }
    sqlite3_finalize(tables);
    sqlite3_close(a);
    sqlite3_close(b);
    return same && rc == SQLITE_DONE;
}

/*
 * vacuum_into — write a compact copy of an open database to a file.
 *
 * Inputs:
 *   sq   — the open handle, no transaction open.
 *   dest — the file to write, absent or empty.
 *   err  — optional error out-param.
 *
 * Output:
 *   0 when `dest` holds the copy, -1 on failure.
 */
static int
vacuum_into(sqlite3 *sq, const char *dest, char **err)
{
    sqlite3_stmt *stmt = NULL;
    int rc = 0;
    if (sqlite3_prepare_v2(sq, "VACUUM INTO ?", -1, &stmt, NULL) != SQLITE_OK
        || sqlite3_bind_text(stmt, 1, dest, -1, SQLITE_TRANSIENT) != SQLITE_OK
        || sqlite3_step(stmt) != SQLITE_DONE) {
        rc = shared_db_set_err(err, "cannot copy %s to %s: %s",
                               sqlite3_db_filename(sq, "main"), dest, sqlite3_errmsg(sq));
    }
    sqlite3_finalize(stmt);
    return rc;
}

/*
 * copy_database — the shared database's own copy (shared_backup_series'
 * copy): VACUUM INTO, then verify_backup.  The copy stays in
 * rollback-journal mode, a single self-contained file.
 *
 * Inputs:
 *   dest   — the file to write.
 *   newest — a backup to decline the copy for when it holds the same
 *            (same_content), or NULL.
 *   ctx    — the open read-write connection, no transaction open.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 when `dest` is a verified copy, 1 when declined, -1 on failure.
 */
static int
copy_database(const char *dest, const char *newest, void *ctx, char **err)
{
    shared_db *db = ctx;
    struct stamps source;
    int rc = read_stamps(db->sq, &source, err) == 0 ? vacuum_into(db->sq, dest, err) : -1;
    if (rc == 0 && newest != NULL && same_content(dest, newest)) {
        return 1;
    }
    return rc == 0 ? verify_backup(dest, source.user_version, err) : -1;
}

/*
 * own_series — the shared database's own backups as a series.
 *
 * Inputs:
 *   db — open connection.
 *
 * Output:
 *   the series (it borrows db).
 */
static shared_backup_series
own_series(shared_db *db)
{
    return (shared_backup_series){
        .key_prefix  = "",
        .name_prefix = SHARED_DB_BACKUP_PREFIX,
        .name_suffix = ".db",
        .live_path   = db->path,
        .copy        = copy_database,
        .ctx         = db,
    };
}

/*
 * make_copy — the copy itself: a fresh private temporary directory in
 * `dir`, the series' copy written and verified inside it, publish_backup,
 * and the temporary directory removed again whatever happened.
 *
 * Inputs:
 *   series — the series.
 *   dir    — backup directory.
 *   newest — the backup an unchanged file may be left at, or NULL to copy
 *            regardless.
 *   now    — the time the name records.
 *   path   — out: malloc'd path of the new, verified backup, else NULL.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 when a backup was made, 1 when the file is the same as `newest` and
 *   none was, -1 on failure.
 */
static int
make_copy(const shared_backup_series *series, const char *dir,
          const char *newest, time_t now, char **path, char **err)
{
    *path = NULL;
    char *tmp = str_printf("%s/%sXXXXXX", dir, SHARED_DB_BACKUP_TMP_PREFIX);
    if (tmp == NULL) {
        return shared_db_set_err(err, "out of memory");
    }
    if (mkdtemp(tmp) == NULL) {
        int e = errno;
        shared_db_set_err(err, "cannot create a temporary directory in %s: %s",
                          dir, strerror(e));
        free(tmp);
        return -1;
    }
    char *copy = str_printf("%s/copy%s", tmp, series->name_suffix);
    int rc = copy != NULL ? series->copy(copy, newest, series->ctx, err)
                          : shared_db_set_err(err, "out of memory");
    if (rc == 0) {
        *path = publish_backup(series, copy, dir, now, err);
        rc = *path != NULL ? 0 : -1;
    }
    remove_tmp_dir(tmp);
    free(copy);
    free(tmp);
    return rc;
}

/*
 * record_outcome — write a pass's outcome into shared_settings in one
 * transaction.  When the pass did its work: `done_key` = now and CLAIM_AT
 * removed (the copy exists, whatever came after it).  LAST_ERROR = `msg`
 * when something failed (the copy, or only the pruning after it), else
 * removed.  A failed copy leaves the times and the claim as they were.
 *
 * Inputs:
 *   db       — open read-write connection, no transaction open.
 *   series   — the series the keys belong to.
 *   now      — the time recorded.
 *   done_key — SHARED_SETTING_BACKUP_LAST_AT when a verified copy was made,
 *              _SAME_AT when none was needed, NULL when the copy failed.
 *   msg      — the failure, or NULL when the pass fully succeeded.
 *   err      — optional error out-param.
 *
 * Output:
 *   0 when recorded, -1 when the write failed.
 */
static int
record_outcome(shared_db *db, const shared_backup_series *series, time_t now,
               const char *done_key, const char *msg, char **err)
{
    char stamp[32], buf[SERIES_KEY_MAX];
    snprintf(stamp, sizeof stamp, "%lld", (long long)now);
    if (shared_db_begin(db, err) != 0) {
        return -1;
    }
    int rc = 0;
    if (done_key != NULL
        && (shared_settings_set(db, series_key(series, done_key, buf), stamp,
                                err) != 0
            || shared_settings_set(db, series_key(series,
                                       SHARED_SETTING_BACKUP_CLAIM_AT, buf),
                                   NULL, err) != 0)) {
        rc = -1;
    }
    if (rc == 0
        && shared_settings_set(db, series_key(series,
                                   SHARED_SETTING_BACKUP_LAST_ERROR, buf),
                               msg, err) != 0) {
        rc = -1;
    }
    if (rc != 0) {
        shared_db_rollback(db);
        return -1;
    }
    return shared_db_commit(db, err);
}

/*
 * series_run — one backup pass of a series (shared_series_backup's
 * contract).
 *
 * Inputs:
 *   db        — open read-write connection, no transaction open.
 *   series    — the series.
 *   now       — the time recorded and used in the file name.
 *   skip_same — nonzero to let the series' copy decline a file its newest
 *               backup already holds.
 *   out_path  — optional out: the new backup's path (set whenever a
 *               verified copy was made).
 *   err       — optional error out-param.
 *
 * Output:
 *   1 when a backup was made, 0 when none was needed, -1 on failure
 *   (recorded in BACKUP_LAST_ERROR; a copy whose pruning failed still
 *   records BACKUP_LAST_AT).
 */
static int
series_run(shared_db *db, const shared_backup_series *series, time_t now,
           int skip_same, char **out_path, char **err)
{
    if (out_path != NULL) {
        *out_path = NULL;
    }
    if (db->readonly) {
        return shared_db_set_err(err, "%s: backups need a read-write "
                                 "connection", db->path);
    }
    if (!sqlite3_get_autocommit(db->sq)) {
        return shared_db_set_err(err, "%s: cannot back up inside a "
                                 "transaction", db->path);
    }
    char *msg = NULL;                   /* the failure, when there is one   */
    int64_t keep = SHARED_BACKUP_KEEP_DEFAULT;
    char *dir = shared_db_backup_dir(db, &msg);
    char *path = NULL;
    int copied = -1;                    /* make_copy's answer               */
    if (dir != NULL
        && shared_backup_policy_get(db, SHARED_SETTING_BACKUP_KEEP, &keep,
                                    &msg) == 0) {
        clean_stale(dir);
        char *newest = skip_same ? newest_backup(series, dir) : NULL;
        copied = make_copy(series, dir, newest, now, &path, &msg);
        free(newest);
    }
    int rc = copied == 0 ? 1 : copied == 1 ? 0 : -1;
    if (copied == 0) {
        char *prune_msg = NULL;
        if (prune_backups(series, dir, keep, &prune_msg) != 0) {
            rc = -1;
            msg = str_printf("backup %s made, but removing old backups "
                             "failed: %s", path,
                             prune_msg != NULL ? prune_msg : "unknown error");
            free(prune_msg);
        }
        if (out_path != NULL) {
            *out_path = path;
            path = NULL;
        }
    }
    free(dir);
    free(path);
    if (record_outcome(db, series, now,
                       copied == 0 ? SHARED_SETTING_BACKUP_LAST_AT
                       : copied == 1 ? SHARED_SETTING_BACKUP_SAME_AT : NULL,
                       rc >= 0 ? NULL : msg != NULL ? msg : "backup failed",
                       rc >= 0 ? &msg : NULL) != 0) {
        rc = -1;
    }
    if (rc >= 0) {
        return rc;
    }
    if (err != NULL) {
        *err = msg != NULL ? msg : strdup("backup failed");
    } else {
        free(msg);
    }
    return rc;
}

/*
 * backup_run — one backup pass of the shared database itself
 * (shared_db_backup's contract).
 *
 * Inputs:
 *   db          — open read-write connection, no transaction open.
 *   name_prefix — SHARED_DB_BACKUP_PREFIX, or
 *                 SHARED_DB_MIGRATION_BACKUP_PREFIX before a migration.
 *   spare_path  — a backup its pruning leaves alone, or NULL.
 *   now         — the time recorded and used in the file name.
 *   out_path    — optional out: the new backup's path (set whenever a
 *                 verified copy was made).
 *   err         — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure (series_run).
 */
static int
backup_run(shared_db *db, const char *name_prefix, const char *spare_path,
           time_t now, char **out_path, char **err)
{
    shared_backup_series series = own_series(db);
    series.name_prefix = name_prefix;
    series.spare_path  = spare_path;
    return series_run(db, &series, now, 0, out_path, err) < 0 ? -1 : 0;
}

/* shared_db_backup — documented in shared_db.h.                             */
int
shared_db_backup(shared_db *db, char **out_path, char **err)
{
    return backup_run(db, SHARED_DB_BACKUP_PREFIX, NULL, time(NULL), out_path,
                      err);
}

/* shared_series_backup — documented in shared_db.h.                         */
int
shared_series_backup(shared_db *db, const shared_backup_series *series,
                     char **out_path, char **err)
{
    return series_run(db, series, time(NULL), 0, out_path, err) < 0 ? -1 : 0;
}

/* shared_series_backup_if_due — documented in shared_db.h.                  */
int
shared_series_backup_if_due(shared_db *db, const shared_backup_series *series,
                            time_t now, char **out_path, char **err)
{
    if (out_path != NULL) {
        *out_path = NULL;
    }
    if (shared_db_begin(db, err) != 0) {
        return -1;
    }
    char buf[SERIES_KEY_MAX];
    int64_t enabled = 0, interval = 0, last = 0, same = 0, claim = 0;
    int64_t shared_last = 0;            /* the shared database's last backup */
    if (shared_backup_policy_get(db, SHARED_SETTING_BACKUP_ENABLED, &enabled,
                                 err) != 0
        || shared_backup_policy_get(db, SHARED_SETTING_BACKUP_INTERVAL_MIN,
                                    &interval, err) != 0
        || shared_backup_policy_get(db, SHARED_SETTING_BACKUP_LAST_AT,
                                    &shared_last, err) != 0
        || shared_settings_get_int(db, series_key(series,
                                       SHARED_SETTING_BACKUP_LAST_AT, buf),
                                   0, &last, err) != 0
        || shared_settings_get_int(db, series_key(series,
                                       SHARED_SETTING_BACKUP_SAME_AT, buf),
                                   0, &same, err) != 0
        || shared_settings_get_int(db, series_key(series,
                                       SHARED_SETTING_BACKUP_CLAIM_AT, buf),
                                   0, &claim, err) != 0) {
        shared_db_rollback(db);
        return -1;
    }
    if (same > last) {                  /* found unchanged since the copy   */
        last = same;
    }
    int64_t t = (int64_t)now;
    /* Of the shared database's own series `last` is `shared_last`.          */
    int due = enabled != 0
              && (last < shared_last
                  || (interval > 0
                      && (t - last >= interval * 60 || last > t)));
    int claimed = claim != 0 && claim <= t
                  && t - claim < SHARED_BACKUP_CLAIM_LEASE_SEC;
    if (due && !claimed) {
        char stamp[32];
        snprintf(stamp, sizeof stamp, "%lld", (long long)t);
        if (shared_settings_set(db, series_key(series,
                                    SHARED_SETTING_BACKUP_CLAIM_AT, buf),
                                stamp, err) != 0) {
            shared_db_rollback(db);
            return -1;
        }
    }
    if (shared_db_commit(db, err) != 0) {
        return -1;
    }
    if (!due || claimed) {
        return 0;
    }
    return series_run(db, series, now, 1, out_path, err);
}

/* shared_db_backup_if_due — documented in shared_db.h.                      */
int
shared_db_backup_if_due(shared_db *db, time_t now, char **out_path,
                        char **err)
{
    shared_backup_series series = own_series(db);
    return shared_series_backup_if_due(db, &series, now, out_path, err);
}

/* ===========================================================================
 * Restore
 * =========================================================================== */

/* The backup settings shared_db_restore carries from the live file into
 * the restored copy: where and how often backups are made, and when the
 * last one was — and which file is the Vault database, with what its own
 * passes recorded.                                                       */
static const char *const restore_carried[] = {
    SHARED_SETTING_BACKUP_ENABLED,
    SHARED_SETTING_BACKUP_DIR,
    SHARED_SETTING_BACKUP_INTERVAL_MIN,
    SHARED_SETTING_BACKUP_KEEP,
    SHARED_SETTING_BACKUP_LAST_AT,
    SHARED_SETTING_VAULT_PATH,
    SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_LAST_AT,
    SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_SAME_AT,
    SHARED_SETTING_VAULT_PROOFS,
    SHARED_SETTING_VAULT_COPY,
};
#define RESTORE_CARRIED_COUNT (sizeof restore_carried / sizeof *restore_carried)

/* The backup settings shared_db_restore removes from the restored copy: a
 * claim and an error of the backup's own time mean nothing now.           */
static const char *const restore_dropped[] = {
    SHARED_SETTING_BACKUP_CLAIM_AT,
    SHARED_SETTING_BACKUP_LAST_ERROR,
    SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_CLAIM_AT,
    SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_LAST_ERROR,
};

/*
 * same_file — do two paths name the same file (device and inode)?
 *
 * Inputs:
 *   a, b — paths.
 *
 * Output:
 *   1 when both exist and are one file, 0 otherwise.
 */
static int
same_file(const char *a, const char *b)
{
    struct stat sa, sb;
    return stat(a, &sa) == 0 && stat(b, &sb) == 0 && sa.st_dev == sb.st_dev
           && sa.st_ino == sb.st_ino;
}

/*
 * restore_copy — VACUUM INTO the empty file `tmp` from `backup`, over a
 * read-only connection to the backup.
 *
 * Inputs:
 *   backup — the file being restored.
 *   tmp    — an empty file only this call knows about.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 when `tmp` holds the copy, -1 on failure.
 */
static int
restore_copy(const char *backup, const char *tmp, char **err)
{
    sqlite3 *sq = NULL;
    if (open_handle(backup, SQLITE_OPEN_READONLY, &sq, err) != 0) {
        return -1;
    }
    int rc = vacuum_into(sq, tmp, err);
    sqlite3_close(sq);
    return rc;
}

/*
 * restore_settings — step 4 of shared_db_restore on the copy, in one
 * transaction: the carried keys set to the live file's values (removed
 * where the live file has none), the dropped keys removed.  With no live
 * values (the live file could not be read) only the dropped keys go.
 *
 * Inputs:
 *   tmp    — the restored copy.
 *   values — RESTORE_CARRIED_COUNT values in restore_carried's order (NULL
 *            = unset), or NULL when the live file could not be read.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
restore_settings(const char *tmp, char *const *values, char **err)
{
    sqlite3 *sq = NULL;
    if (open_handle(tmp, SQLITE_OPEN_READWRITE, &sq, err) != 0) {
        return -1;
    }
    sqlite3_stmt *del = NULL, *put = NULL;
    int rc = shared_db_exec_sql(sq, "BEGIN IMMEDIATE", err);
    if (rc == 0
        && (sqlite3_prepare_v2(sq, "DELETE FROM shared_settings WHERE key = ?",
                               -1, &del, NULL) != SQLITE_OK
            || sqlite3_prepare_v2(sq, "INSERT OR REPLACE INTO shared_settings"
                                      " (key, value) VALUES (?, ?)",
                                  -1, &put, NULL) != SQLITE_OK)) {
        rc = shared_db_set_err(err, "%s: %s", tmp, sqlite3_errmsg(sq));
    }
    for (size_t i = 0; rc == 0 && values != NULL && i < RESTORE_CARRIED_COUNT;
         i++) {
        sqlite3_stmt *st = values[i] != NULL ? put : del;
        sqlite3_reset(st);
        sqlite3_bind_text(st, 1, restore_carried[i], -1, SQLITE_STATIC);
        if (values[i] != NULL) {
            sqlite3_bind_text(st, 2, values[i], -1, SQLITE_STATIC);
        }
        if (sqlite3_step(st) != SQLITE_DONE) {
            rc = shared_db_set_err(err, "%s: %s", tmp, sqlite3_errmsg(sq));
        }
    }
    for (size_t i = 0;
         rc == 0 && i < sizeof restore_dropped / sizeof *restore_dropped; i++) {
        sqlite3_reset(del);
        sqlite3_bind_text(del, 1, restore_dropped[i], -1, SQLITE_STATIC);
        if (sqlite3_step(del) != SQLITE_DONE) {
            rc = shared_db_set_err(err, "%s: %s", tmp, sqlite3_errmsg(sq));
        }
    }
    sqlite3_finalize(del);
    sqlite3_finalize(put);
    if (rc == 0 && shared_db_exec_sql(sq, "COMMIT", err) != 0) {
        rc = -1;
    }
    if (rc != 0) {
        shared_db_exec_sql(sq, "ROLLBACK", NULL);
    }
    sqlite3_close(sq);
    return rc;
}

/*
 * restore_live — step 3 and the reading half of step 4 of
 * shared_db_restore: a backup of the live file, then its backup settings
 * as they stand after it.  Best effort throughout: a live file that
 * cannot be opened gives neither.
 *
 * Inputs:
 *   path       — the live database file.
 *   backup     — the backup being restored, which the new one must not
 *                push out.
 *   values     — out: RESTORE_CARRIED_COUNT malloc'd values (NULL = unset).
 *   out_safety — out: malloc'd path of the backup made, or NULL.
 *
 * Output:
 *   1 when `values` were read, 0 when the live file could not be read.
 */
static int
restore_live(const char *path, const char *backup, char **values,
             char **out_safety)
{
    *out_safety = NULL;
    shared_db *db = shared_db_open_existing(path, NULL);
    if (db == NULL) {
        return 0;
    }
    backup_run(db, SHARED_DB_BACKUP_PREFIX, backup, time(NULL), out_safety,
               NULL);
    int read = 1;
    for (size_t i = 0; i < RESTORE_CARRIED_COUNT; i++) {
        if (shared_settings_get(db, restore_carried[i], &values[i], NULL) < 0) {
            read = 0;
        }
    }
    shared_db_close(db);
    return read;
}

/*
 * make_aside_dir — step 6's folder: SHARED_DB_RESTORE_ASIDE_PREFIX and the
 * UTC time `now` in `dir`, or the first free "_NN" variant, created 0700.
 *
 * Inputs:
 *   dir — the live file's directory.
 *   now — the time the name records.
 *   err — optional error out-param.
 *
 * Output:
 *   malloc'd path of the new, empty folder; NULL on failure.
 */
static char *
make_aside_dir(const char *dir, time_t now, char **err)
{
    char stamp[32];
    if (utc_stamp(now, stamp, sizeof stamp, err) != 0) {
        return NULL;
    }
    for (int seq = 0; seq < 100; seq++) {
        char *path = seq == 0
            ? str_printf("%s/%s%s", dir, SHARED_DB_RESTORE_ASIDE_PREFIX, stamp)
            : str_printf("%s/%s%s_%02d", dir, SHARED_DB_RESTORE_ASIDE_PREFIX,
                         stamp, seq);
        if (path == NULL) {
            shared_db_set_err(err, "out of memory");
            return NULL;
        }
        if (mkdir(path, 0700) == 0) {
            return path;
        }
        int e = errno;
        if (e != EEXIST) {
            shared_db_set_err(err, "cannot create %s: %s", path, strerror(e));
            free(path);
            return NULL;
        }
        free(path);
    }
    shared_db_set_err(err, "every folder name for %s in %s is taken", stamp,
                      dir);
    return NULL;
}

/*
 * move_aside — step 6: rename the live file and each sidecar that exists
 * into `aside`, keeping their names.  When one cannot be moved, those
 * already moved are put back.
 *
 * Inputs:
 *   path  — the live database file.
 *   aside — the new, empty folder (same volume).
 *   err   — optional error out-param.
 *
 * Output:
 *   0 when everything that existed was moved, -1 when nothing was (or a
 *   put-back failed, which *err says).
 */
static int
move_aside(const char *path, const char *aside, char **err)
{
    const char *name = strrchr(path, '/') + 1;
    size_t n = sizeof db_sides / sizeof *db_sides;
    int moved[sizeof db_sides / sizeof *db_sides] = { 0 };
    int rc = 0;
    for (size_t i = 0; rc == 0 && i < n; i++) {
        char *from = str_printf("%s%s", path, db_sides[i]);
        char *to = str_printf("%s/%s%s", aside, name, db_sides[i]);
        struct stat st;
        if (from == NULL || to == NULL) {
            rc = shared_db_set_err(err, "out of memory");
        } else if (lstat(from, &st) != 0) {
            /* this sidecar does not exist */
        } else if (rename(from, to) == 0) {
            moved[i] = 1;
        } else {
            int e = errno;
            rc = shared_db_set_err(err, "cannot move %s into %s: %s", from,
                                   aside, strerror(e));
        }
        free(from);
        free(to);
    }
    for (size_t i = 0; rc != 0 && i < n; i++) {
        if (!moved[i]) {
            continue;
        }
        char *from = str_printf("%s/%s%s", aside, name, db_sides[i]);
        char *to = str_printf("%s%s", path, db_sides[i]);
        if (from == NULL || to == NULL || renamex_np(from, to, RENAME_EXCL) != 0) {
            char *prev = err != NULL ? *err : NULL;
            if (err != NULL) {
                *err = str_printf("%s; and %s could not be put back: it is "
                                  "in %s", prev != NULL ? prev : "restore "
                                  "failed", to != NULL ? to : path, aside);
                free(prev);
            }
        }
        free(from);
        free(to);
    }
    if (rc != 0) {
        rmdir(aside);            /* only when everything went back          */
    }
    return rc;
}

/*
 * restore_build — steps 1 to 5 of shared_db_restore: the checked backup
 * copied to a hidden temporary file beside `path`, the live file backed
 * up, the settings carried, the copy verified.
 *
 * Inputs:
 *   path       — the live database file.
 *   backup     — the file being restored.
 *   out_safety — out: malloc'd path of step 3's backup, or NULL.
 *   err        — optional error out-param.
 *
 * Output:
 *   malloc'd path of the verified copy; NULL on failure (nothing left).
 */
static char *
restore_build(const char *path, const char *backup, char **out_safety,
              char **err)
{
    *out_safety = NULL;
    struct stat st;
    struct stamps s;
    if (stat(backup, &st) != 0 || !S_ISREG(st.st_mode)) {
        shared_db_set_err(err, "%s is not a file", backup);
        return NULL;
    }
    if (same_file(path, backup)) {
        shared_db_set_err(err, "%s is the live database itself", backup);
        return NULL;
    }
    if (inspect_file(backup, &s, err) != 0) {
        return NULL;
    }
    if (!is_current(&s) && !is_migratable(&s)) {
        refuse_stamps(backup, &s, err);
        return NULL;
    }
    if (verify_backup(backup, s.user_version, err) != 0) {
        return NULL;
    }

    sweep_stale_creations(path);
    const char *slash = strrchr(path, '/');
    char *tmp = str_printf("%.*s/.%s" SHARED_DB_CREATE_TMP_INFIX "XXXXXX",
                           (int)(slash - path), path, slash + 1);
    if (tmp == NULL) {
        shared_db_set_err(err, "out of memory");
        return NULL;
    }
    int fd = mkstemp(tmp);
    if (fd < 0) {
        int e = errno;
        shared_db_set_err(err, "cannot create a temporary file beside %s: %s",
                          path, strerror(e));
        free(tmp);
        return NULL;
    }
    close(fd);

    char *values[RESTORE_CARRIED_COUNT] = { NULL };
    int rc = restore_copy(backup, tmp, err);
    if (rc == 0) {
        int have = restore_live(path, backup, values, out_safety);
        rc = restore_settings(tmp, have ? values : NULL, err);
    }
    if (rc == 0) {
        rc = verify_backup(tmp, s.user_version, err);
    }
    for (size_t i = 0; i < RESTORE_CARRIED_COUNT; i++) {
        free(values[i]);
    }
    if (rc != 0) {
        remove_sides(tmp);
        free(tmp);
        return NULL;
    }
    return tmp;
}

/* shared_db_restore — documented in shared_db.h.                           */
int
shared_db_restore(const char *path, const char *backup,
                  shared_db_restore_guard guard, void *ctx,
                  char **out_safety, char **out_aside, char **err)
{
    char *safety = NULL;
    char *why = NULL;                   /* the guard's reason               */
    if (out_safety != NULL) {
        *out_safety = NULL;
    }
    if (out_aside != NULL) {
        *out_aside = NULL;
    }
    if (path == NULL || path[0] != '/' || backup == NULL || backup[0] != '/') {
        return shared_db_set_err(err, "a restore needs two absolute paths");
    }
    /* Asked first too, so the usual refusal (an app still open) comes
     * before step 3, whose pruning could remove the backup chosen.       */
    if (guard != NULL && guard(path, ctx, &why) != 0) {
        shared_db_set_err(err, "%s", why != NULL ? why
                          : "the database is still open");
        free(why);
        return -1;
    }
    char *tmp = restore_build(path, backup, &safety, err);
    if (out_safety != NULL) {
        *out_safety = safety;
    } else {
        free(safety);
    }
    if (tmp == NULL) {
        return -1;
    }

    if (guard != NULL && guard(path, ctx, &why) != 0) {
        shared_db_set_err(err, "%s", why != NULL ? why
                          : "the database is still open");
        free(why);
        remove_sides(tmp);
        free(tmp);
        return -1;
    }

    const char *slash = strrchr(path, '/');
    char *dir = str_printf("%.*s", (int)(slash - path), path);
    char *aside = dir != NULL ? make_aside_dir(dir, time(NULL), err) : NULL;
    free(dir);
    if (aside == NULL || move_aside(path, aside, err) != 0) {
        free(aside);
        remove_sides(tmp);
        free(tmp);
        return -1;
    }

    int rc = 0;
    if (renamex_np(tmp, path, RENAME_EXCL) != 0) {
        int e = errno;
        char *kept = str_printf("%s/restored.db", aside);
        int saved = kept != NULL && renamex_np(tmp, kept, RENAME_EXCL) == 0;
        rc = shared_db_set_err(err, "cannot put the restored copy at %s: %s; "
                               "the database that was there is in %s, the "
                               "restored copy is %s", path,
                               e == EEXIST ? "a new file appeared there "
                               "(an app was started during the restore)"
                               : strerror(e), aside,
                               saved ? kept : tmp);
        free(kept);
    }
    if (rc == 0) {
        remove_sides(tmp);              /* its -journal, if SQLite left one */
    }
    free(tmp);
    if (out_aside != NULL) {
        *out_aside = aside;
    } else {
        free(aside);
    }
    return rc;
}
