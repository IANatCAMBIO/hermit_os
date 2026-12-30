/* ===========================================================================
 * test_shared_db.c — tests for the shared database module
 *
 * Every file these tests create lives under $SHARED_DB_TEST_DIR, which
 * `make test` sets to shared_data/dev/test (and the tests refuse to run on
 * any directory that is not a dev/test directory).  Nothing here reads or
 * writes the real ~/Library: path resolution and the location check are
 * exercised through the *_in seams (shared_db_internal.h) on staged
 * directories, and shared_db_path only ever with $HERMIT_SHARED_DB set.
 *
 * Exit status: 0 when every check passed, 1 otherwise.
 * =========================================================================== */

#define _DARWIN_C_SOURCE

#include "shared_attachments.h"
#include "shared_pomodoro.h"
#include "shared_config.h"
#include "shared_db.h"
#include "shared_tags.h"
#include "shared_db_internal.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* The stress test's shape: processes × write transactions each
 * (override with -D for a longer soak).                                     */
#ifndef STRESS_PROCS
#define STRESS_PROCS 4
#endif
#ifndef STRESS_TXNS
#define STRESS_TXNS  400
#endif

/* Report a failed expectation (file:line + message) and count it.         */
#define CHECK(cond, ...)                                                    \
    do {                                                                    \
        if (!(cond)) {                                                      \
            failures++;                                                     \
            fprintf(stderr, "FAIL %s:%d: ", __FILE__, __LINE__);            \
            fprintf(stderr, __VA_ARGS__);                                   \
            fputc('\n', stderr);                                            \
        }                                                                   \
    } while (0)

static int         failures;   /* failed CHECKs so far                     */
static const char *test_dir;   /* $SHARED_DB_TEST_DIR                      */

/* A file's bytes and modification time, to prove nothing was written.    */
struct snapshot {
    char           *bytes;
    size_t          size;
    struct timespec mtime;
};

/*
 * tpath — a path inside the test directory.
 *
 * Inputs:
 *   name — relative name.
 *
 * Output:
 *   malloc'd absolute path (exits on out of memory).
 */
static char *
tpath(const char *name)
{
    size_t len = strlen(test_dir) + strlen(name) + 2;
    char *p = malloc(len);
    if (p == NULL) {
        exit(2);
    }
    snprintf(p, len, "%s/%s", test_dir, name);
    return p;
}

/*
 * exec_on — run SQL on a SQLite handle, reporting a failure.
 *
 * Inputs:
 *   sq  — open handle.
 *   sql — SQL to run.
 *
 * Output:
 *   0 on success, -1 on failure (reported).
 */
static int
exec_on(sqlite3 *sq, const char *sql)
{
    char *msg = NULL;
    int rc = sqlite3_exec(sq, sql, NULL, NULL, &msg);
    CHECK(rc == SQLITE_OK, "exec %.50s: %s", sql, msg ? msg : "?");
    sqlite3_free(msg);
    return rc == SQLITE_OK ? 0 : -1;
}

/*
 * raw_exec — run SQL on a plain SQLite connection, bypassing the module
 * (to build legacy files and to seed violations).
 *
 * Inputs:
 *   path — database file.
 *   sql  — SQL to run.
 *
 * Output:
 *   0 on success, -1 on failure (reported).
 */
/* What turns a file made at the current version back into the calendar
 * tables of version 203 and before (the Google event cache, gcal_task;
 * no gcal_note): an older file's shape, for the migration tests.          */
#define CALENDAR_BEFORE_204 \
    "DROP TABLE cal_note; ALTER TABLE cal_task RENAME TO gcal_task;" \
    "CREATE TABLE gcal_calendar (id TEXT PRIMARY KEY," \
    " summary TEXT NOT NULL DEFAULT '', color TEXT NOT NULL DEFAULT ''," \
    " writable INTEGER NOT NULL DEFAULT 0, is_primary INTEGER NOT NULL DEFAULT 0);" \
    "CREATE TABLE gcal_event (calendar_id TEXT NOT NULL, event_id TEXT NOT NULL," \
    " title TEXT NOT NULL DEFAULT '', start INTEGER NOT NULL, end INTEGER NOT NULL," \
    " all_day INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (calendar_id, event_id));" \
    "CREATE INDEX idx_gcal_event_start ON gcal_event(start);"

/* What turns a file made at the current version back into one of version
 * 207 and before: no Browser tables (their triggers go with them) and no
 * browser change_rev row.                                                 */
#define TASKS_BEFORE_212 \
    "DROP TABLE task_pomodoro;"
#define BROWSER_BEFORE_211 \
    TASKS_BEFORE_212 \
    "ALTER TABLE browser_site DROP COLUMN camera;" \
    "ALTER TABLE browser_site DROP COLUMN microphone;" \
    "ALTER TABLE browser_site DROP COLUMN screen;" \
    "ALTER TABLE browser_site DROP COLUMN popups;"
#define BROWSER_BEFORE_210 \
    BROWSER_BEFORE_211 \
    "DROP TABLE browser_bookmark;" \
    "CREATE TABLE browser_bookmark (" \
    "  id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL DEFAULT ''," \
    "  url TEXT NOT NULL CHECK (trim(url) <> ''), folder TEXT NOT NULL DEFAULT ''," \
    "  position INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL DEFAULT 0);" \
    "CREATE INDEX idx_browser_bookmark_folder ON browser_bookmark(folder, position);"
#define BROWSER_BEFORE_209 \
    BROWSER_BEFORE_210 \
    "DROP TABLE browser_address; DROP TABLE browser_card;"
#define BROWSER_BEFORE_208 \
    BROWSER_BEFORE_209 \
    "DROP TABLE browser_bookmark; DROP TABLE browser_history;" \
    "DROP TABLE browser_site;" \
    "DELETE FROM change_rev WHERE name = '" SHARED_DB_REV_BROWSER "';"

/* What turns a file made at the current version back into the task shape
 * of version 206 and before: the schedule's own time of day and start date
 * on tasks (recur_unit keeps its number: the tests that care set one).  A
 * file before 207 is before 208 too.                                      */
#define TASKS_BEFORE_207 \
    BROWSER_BEFORE_208 \
    "ALTER TABLE tasks ADD COLUMN recur_time INTEGER NOT NULL DEFAULT 480;" \
    "ALTER TABLE tasks ADD COLUMN recur_start INTEGER NOT NULL DEFAULT 0;"

/* ... and of version 205 and before: the reset lead and the next-occurrence
 * stamp on tasks, no completion log, no recurring-tag triggers.           */
#define TASKS_BEFORE_206 \
    TASKS_BEFORE_207 \
    "ALTER TABLE tasks ADD COLUMN recur_lead INTEGER NOT NULL DEFAULT 10080;" \
    "ALTER TABLE tasks ADD COLUMN recur_next INTEGER NOT NULL DEFAULT 0;" \
    "DROP TABLE task_completion;" \
    "DROP TRIGGER tasks_recur_tag_ins; DROP TRIGGER tasks_recur_tag_on;" \
    "DROP TRIGGER tasks_recur_tag_off; DROP TRIGGER tasks_recur_tag_revive;"

static int
raw_exec(const char *path, const char *sql)
{
    sqlite3 *sq = NULL;
    int rc = sqlite3_open(path, &sq) == SQLITE_OK ? exec_on(sq, sql) : -1;
    CHECK(sq != NULL, "open %s", path);
    sqlite3_close(sq);
    return rc;
}

/*
 * query_i64 — first column of the first row of a query on a connection.
 *
 * Inputs:
 *   db  — open connection.
 *   sql — the query.
 *
 * Output:
 *   the value, or -999 when the query failed or returned no row.
 */
static int64_t
query_i64(shared_db *db, const char *sql)
{
    sqlite3_stmt *st = NULL;
    int64_t v = -999;
    if (sqlite3_prepare_v2(shared_db_handle(db), sql, -1, &st, NULL)
        == SQLITE_OK && sqlite3_step(st) == SQLITE_ROW) {
        v = sqlite3_column_int64(st, 0);
    }
    sqlite3_finalize(st);
    return v;
}

/*
 * exec_db — run SQL on a module connection.
 *
 * Inputs:
 *   db  — open connection.
 *   sql — SQL to run.
 *
 * Output:
 *   0 on success, -1 on failure (reported).
 */
static int
exec_db(shared_db *db, const char *sql)
{
    return exec_on(shared_db_handle(db), sql);
}

/*
 * take_snapshot — read a file's bytes and mtime.
 *
 * Inputs:
 *   path — the file.
 *   out  — out: the snapshot (bytes NULL when unreadable).
 *
 * Output:
 *   none.
 */
static void
take_snapshot(const char *path, struct snapshot *out)
{
    memset(out, 0, sizeof *out);
    struct stat st;
    FILE *f = fopen(path, "rb");
    if (f == NULL || stat(path, &st) != 0) {
        if (f != NULL) {
            fclose(f);
        }
        return;
    }
    out->size = (size_t)st.st_size;
    out->mtime = st.st_mtimespec;
    out->bytes = malloc(out->size + 1);
    if (out->bytes != NULL
        && fread(out->bytes, 1, out->size, f) != out->size) {
        free(out->bytes);
        out->bytes = NULL;
    }
    fclose(f);
}

/*
 * same_snapshot — are two snapshots byte- and mtime-identical?  Frees both.
 *
 * Inputs:
 *   a, b — snapshots.
 *
 * Output:
 *   1 when identical, 0 when not.
 */
static int
same_snapshot(struct snapshot *a, struct snapshot *b)
{
    int same = a->bytes != NULL && b->bytes != NULL && a->size == b->size
               && memcmp(a->bytes, b->bytes, a->size) == 0
               && a->mtime.tv_sec == b->mtime.tv_sec
               && a->mtime.tv_nsec == b->mtime.tv_nsec;
    free(a->bytes);
    free(b->bytes);
    return same;
}

/*
 * file_exists — does a path exist?
 *
 * Inputs:
 *   path — the path.
 *
 * Output:
 *   1 when it exists, 0 when not.
 */
static int
file_exists(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0;
}

/*
 * count_kind — how many findings of one kind.
 *
 * Inputs:
 *   f    — findings.
 *   kind — the kind.
 *
 * Output:
 *   the count.
 */
static size_t
count_kind(const shared_db_findings *f, enum shared_db_finding_kind kind)
{
    size_t n = 0;
    for (size_t i = 0; i < f->count; i++) {
        n += f->items[i].kind == kind;
    }
    return n;
}

/*
 * print_findings — list findings on stderr (for a failing check).
 *
 * Inputs:
 *   f — findings.
 *
 * Output:
 *   none.
 */
static void
print_findings(const shared_db_findings *f)
{
    for (size_t i = 0; i < f->count; i++) {
        fprintf(stderr, "    finding %d: %s\n", (int)f->items[i].kind,
                f->items[i].message);
    }
}

/*
 * test_open_new — a new file gets the whole schema and both stamps, in WAL
 * mode, with the documented defaults, views and trigger.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_open_new(void)
{
    char *path = tpath("new.db");
    char *err = NULL;
    shared_db *db = shared_db_open(path, &err);
    CHECK(db != NULL, "open new: %s", err ? err : "?");
    free(err);
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(query_i64(db, "PRAGMA application_id") == SHARED_DB_APPLICATION_ID,
          "application_id");
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "user_version");
    CHECK(query_i64(db, "SELECT journal_mode = 'wal' FROM pragma_journal_mode")
          == 1, "WAL mode");
    CHECK(query_i64(db, "PRAGMA foreign_keys") == 1, "foreign_keys on");
    CHECK(query_i64(db, "PRAGMA busy_timeout") == SHARED_DB_BUSY_TIMEOUT_MS,
          "busy timeout");
    CHECK(query_i64(db, "PRAGMA synchronous") == 1, "synchronous NORMAL");

    static const char *const objects[] = {
        "tasks", "attachments", "sync_state", "idx_tasks_parent",
        "idx_tasks_due", "idx_tasks_scheduled", "cal_task", "notes",
        "idx_notes_live", "action_uid_seq", "tags", "note_tags",
        "idx_note_tags_tag", "task_tags", "idx_task_tags_tag", "note_task",
        "idx_note_task_note", "shared_settings", "change_rev",
        "action_items", "note_task_tombstone", "note_task_action_tag",
        "task_tags_tombstone", "task_tags_revive",
        "tags_prune_note",
        "tags_prune_task", "note_file", "idx_note_file_note", "cal_note",
        "idx_cal_note_note",
    };
    for (size_t i = 0; i < sizeof objects / sizeof *objects; i++) {
        char sql[160];
        snprintf(sql, sizeof sql,
                 "SELECT COUNT(*) FROM sqlite_master WHERE name = '%s'",
                 objects[i]);
        CHECK(query_i64(db, sql) == 1, "schema object %s", objects[i]);
    }
    CHECK(query_i64(db, "SELECT next FROM action_uid_seq WHERE id = 1") == 1,
          "action_uid_seq seeded");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE type ="
                        " 'trigger' AND name LIKE 'change_rev_%'") == 42,
          "change_rev triggers: 3 on each of 14 tables");
    static const char *const gone[] = {
        "lists", "list_groups", "folders", "task_tag_names",
        "trash_folder_ids", "action_items_ctx", "idx_tasks_list",
    };
    for (size_t i = 0; i < sizeof gone / sizeof *gone; i++) {
        char sql[160];
        snprintf(sql, sizeof sql,
                 "SELECT COUNT(*) FROM sqlite_master WHERE name = '%s'",
                 gone[i]);
        CHECK(query_i64(db, sql) == 0, "no schema object %s", gone[i]);
    }

    exec_db(db, "INSERT INTO tasks (id, title) VALUES (1, 'T');"
                "INSERT INTO notes (id, created_at, updated_at)"
                " VALUES (1, 0, 0);"
                "INSERT INTO note_task (uid, task_id, note_id, ord)"
                " VALUES (1, 1, 1, 0);");
    CHECK(query_i64(db, "SELECT due_time FROM tasks WHERE id = 1")
          == SHARED_DB_TASK_DUE_TIME_DEFAULT, "due_time default");
    CHECK(query_i64(db, "SELECT scheduled_duration FROM tasks WHERE id = 1")
          == SHARED_DB_TASK_SCHEDULED_DURATION_DEFAULT,
          "scheduled_duration default");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM action_items"
                        " WHERE visible = 1 AND text = 'T'") == 1,
          "action_items view");
    /* The tombstone trigger takes the task's subtasks along, all with
     * one updated_at; other tasks are untouched.                          */
    exec_db(db, "INSERT INTO tasks (id, parent_id, title)"
                " VALUES (2, 1, 'sub'), (3, NULL, 'other');");
    exec_db(db, "DELETE FROM notes WHERE id = 1");
    CHECK(query_i64(db, "SELECT deleted FROM tasks WHERE id = 1") == 1,
          "note_task_tombstone trigger on cascade");
    CHECK(query_i64(db, "SELECT deleted FROM tasks WHERE id = 2") == 1,
          "the subtask is tombstoned with its parent");
    CHECK(query_i64(db, "SELECT COUNT(DISTINCT updated_at) FROM tasks"
                        " WHERE id IN (1, 2)") == 1, "one updated_at");
    CHECK(query_i64(db, "SELECT deleted FROM tasks WHERE id = 3") == 0,
          "an unrelated task is untouched");

    /* The tombstone fragment as Notes binds it: a subtask deleted before
     * keeps its own updated_at; the live one takes the parent's.          */
    exec_db(db, "INSERT INTO tasks (id, parent_id, title, deleted, updated_at)"
                " VALUES (4, NULL, 'p', 0, 0), (5, 4, 'live', 0, 0),"
                " (6, 4, 'gone', 1, 7);");
    sqlite3_stmt *tomb = NULL;
    CHECK(sqlite3_prepare_v2(shared_db_handle(db),
              "UPDATE tasks SET deleted = 1, updated_at = ?1 WHERE "
              SHARED_DB_SQL_TOMBSTONE_WHERE("?2"), -1, &tomb, NULL)
          == SQLITE_OK, "tombstone fragment prepares");
    sqlite3_bind_int64(tomb, 1, 99);
    sqlite3_bind_int64(tomb, 2, 4);
    CHECK(sqlite3_step(tomb) == SQLITE_DONE
          && sqlite3_changes(shared_db_handle(db)) == 2,
          "tombstone fragment: the parent and its live subtask");
    sqlite3_finalize(tomb);
    CHECK(query_i64(db, "SELECT updated_at FROM tasks WHERE id = 6") == 7,
          "an already-deleted subtask keeps its updated_at");
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at)"
                " VALUES (7, 0, 0);");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM notes WHERE id = 7 AND title ="
                        " '" SHARED_DB_NOTE_DEFAULT_TITLE "'") == 1,
          "notes.title defaults to SHARED_DB_NOTE_DEFAULT_TITLE");

    /* The shared SQL fragments run as written.                            */
    exec_db(db, "INSERT INTO tasks (id, status) VALUES (10, 0), (11, 1), (12, 2);"
                "UPDATE tasks SET " SHARED_DB_SQL_UNTICK_STATUS
                " WHERE id IN (10, 11, 12);");
    CHECK(query_i64(db, "SELECT group_concat(status, '') FROM"
                        " (SELECT status FROM tasks WHERE id IN (10, 11, 12)"
                        " ORDER BY id)") == 11, "untick: 0 1 2 -> 0 1 1");
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at)"
                " VALUES (2, 0, 0);"
                "INSERT INTO tasks (id, title, status, due, deleted)"
                " VALUES (20, 'same', 2, 5, 0), (21, 'new title', 0, 0, 0),"
                " (22, 'x', 2, 0, 0), (23, 'x', 0, 9, 0),"
                " (24, 'x', 0, 0, 1), (25, 'x', 0, 0, 1);"
                "INSERT INTO note_task (uid, task_id, note_id, ord, seen_title,"
                " seen_done, seen_due, seen_deleted) VALUES"
                " (20, 20, 2, 0, 'same', 1, 5, 0),"
                " (21, 21, 2, 1, 'old title', 0, 0, 0),"
                " (22, 22, 2, 2, 'x', 0, 0, 0),"
                " (23, 23, 2, 3, 'x', 0, 0, 0),"
                " (24, 24, 2, 4, 'x', 0, 0, 0),"
                " (25, 25, 2, 5, 'x', 0, 0, 1);"
                "UPDATE action_uid_seq SET next = 26;");
    sqlite3_stmt *st = NULL;
    char pending[64] = "";
    if (sqlite3_prepare_v2(shared_db_handle(db),
            "SELECT group_concat(uid, ',') FROM (SELECT nt.uid FROM note_task"
            " nt JOIN tasks t ON t.id = nt.task_id WHERE "
            SHARED_DB_SQL_ACTION_PENDING " AND nt.uid >= 20 ORDER BY nt.uid)",
            -1, &st, NULL) == SQLITE_OK && sqlite3_step(st) == SQLITE_ROW
        && sqlite3_column_text(st, 0) != NULL) {
        snprintf(pending, sizeof pending, "%s",
                 (const char *)sqlite3_column_text(st, 0));
    }
    sqlite3_finalize(st);
    CHECK(strcmp(pending, "21,22,23,24") == 0,
          "pending rows: title, done, due, tombstone (got %s)", pending);

    /* Every live task carries a tag (a Notes item has the action tag),
     * so the file checks clean once the others have one.                 */
    exec_db(db, "INSERT INTO tags (name) VALUES ('T');"
                "INSERT INTO task_tags (task_id, tag_id)"
                " SELECT t.id, g.id FROM tasks t, tags g"
                " WHERE g.name = 'T' AND t.deleted = 0 AND NOT EXISTS"
                " (SELECT 1 FROM task_tags WHERE task_id = t.id);");
    shared_db_findings f;
    CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
          "new file checks clean");
    print_findings(&f);
    shared_db_findings_free(&f);
    shared_db_close(db);
    free(path);
}

/*
 * test_reopen_writes_nothing — opening a current file (and reading it)
 * leaves its bytes and mtime unchanged.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_reopen_writes_nothing(void)
{
    char *path = tpath("reopen.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create reopen.db");
    shared_db_close(db);

    struct snapshot before, after;
    take_snapshot(path, &before);
    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "reopen");
    if (db != NULL) {
        CHECK(query_i64(db, "SELECT COUNT(*) FROM tasks") == 0, "read");
        CHECK(shared_db_changed(db) == 0, "nothing changed");
    }
    shared_db_close(db);
    db = shared_db_open_readonly(path, NULL);
    CHECK(db != NULL, "reopen read-only");
    shared_db_close(db);
    take_snapshot(path, &after);
    CHECK(same_snapshot(&before, &after), "reopen wrote to the file");
    free(path);
}

/*
 * test_open_existing — shared_db_open_existing refuses a missing file
 * (saying so, and creating nothing at the path or beside it), and opens a
 * current file read-write without writing to it until asked.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_open_existing(void)
{
    char *path = tpath("existing.db");
    char *err = NULL;
    shared_db *db = shared_db_open_existing(path, &err);
    CHECK(db == NULL, "open-existing created a missing file");
    CHECK(err != NULL && strstr(err, "does not exist") != NULL
          && strstr(err, "never creates") != NULL,
          "open-existing: unclear message: %s", err ? err : "(none)");
    free(err);
    shared_db_close(db);
    char side[1024];
    snprintf(side, sizeof side, "%s-wal", path);
    CHECK(!file_exists(path) && !file_exists(side),
          "open-existing left a file behind");

    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create existing.db");
    shared_db_close(db);
    struct snapshot before, after;
    take_snapshot(path, &before);
    db = shared_db_open_existing(path, NULL);
    CHECK(db != NULL, "open-existing on a current file");
    take_snapshot(path, &after);
    CHECK(same_snapshot(&before, &after), "open-existing wrote to the file");
    if (db != NULL) {
        CHECK(shared_settings_set(db, "test.key", "v", NULL) == 0,
              "open-existing connection cannot write");
        char *v = NULL;
        CHECK(shared_settings_get(db, "test.key", &v, NULL) == 1 && v != NULL
              && strcmp(v, "v") == 0, "open-existing write did not stick");
        free(v);
    }
    shared_db_close(db);
    free(path);
}

/*
 * expect_refused — the file at `name` is refused by all three open functions
 * and left byte-for-byte unchanged.
 *
 * Inputs:
 *   name — file name in the test directory.
 *   what — label for messages.
 *
 * Output:
 *   none (failures are counted).
 */
static void
expect_refused(const char *name, const char *what)
{
    char *path = tpath(name);
    char sidecar[2][1024];
    int had[2];
    snprintf(sidecar[0], sizeof sidecar[0], "%s-wal", path);
    snprintf(sidecar[1], sizeof sidecar[1], "%s-shm", path);
    for (int i = 0; i < 2; i++) {
        had[i] = file_exists(sidecar[i]);
    }
    struct snapshot before, after;
    take_snapshot(path, &before);
    char *err = NULL;
    shared_db *db = shared_db_open(path, &err);
    CHECK(db == NULL && err != NULL, "%s: not refused", what);
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db == NULL && err != NULL, "%s: not refused open-existing", what);
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "%s: not refused read-only", what);
    shared_db_close(db);
    free(err);
    take_snapshot(path, &after);
    CHECK(same_snapshot(&before, &after), "%s: file was modified", what);
    for (int i = 0; i < 2; i++) {
        CHECK(had[i] || !file_exists(sidecar[i]), "%s: %s created", what,
              sidecar[i]);
    }
    free(path);
}

/*
 * count_prefixed — entries in `dir` whose name starts with `prefix`.
 *
 * Inputs:
 *   dir    — directory.
 *   prefix — name prefix.
 *
 * Output:
 *   the count.
 */
static int
count_prefixed(const char *dir, const char *prefix)
{
    DIR *d = opendir(dir);
    int n = 0;
    struct dirent *ent;
    while (d != NULL && (ent = readdir(d)) != NULL) {
        n += strncmp(ent->d_name, prefix, strlen(prefix)) == 0;
    }
    if (d != NULL) {
        closedir(d);
    }
    return n;
}

/*
 * test_create — a missing file is created complete (WAL, 0600, no
 * temporary file left); a 0-byte file, a schema-less file and a missing
 * file with a log beside it are refused untouched.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_create(void)
{
    char *dir = tpath("create");
    mkdir(dir, 0700);
    char *path = tpath("create/made.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create a missing file");
    shared_db_close(db);
    struct stat st;
    CHECK(stat(path, &st) == 0 && (st.st_mode & 0777) == 0600,
          "created 0600");
    unsigned char header[20] = { 0 };
    FILE *f = fopen(path, "rb");
    if (f != NULL) {
        CHECK(fread(header, 1, sizeof header, f) == sizeof header, "header");
        fclose(f);
    }
    CHECK(header[18] == 2 && header[19] == 2, "created in WAL mode");
    CHECK(count_prefixed(dir, ".made.db.new-") == 0,
          "no temporary file left behind");
    free(path);

    path = tpath("create/zero.db");
    f = fopen(path, "w");
    if (f != NULL) {
        fclose(f);
    }
    free(path);
    expect_refused("create/zero.db", "0-byte file");

    path = tpath("create/schemaless.db");
    raw_exec(path, "PRAGMA journal_mode = WAL;");
    free(path);
    expect_refused("create/schemaless.db", "schema-less file");

    path = tpath("create/orphan.db");
    char wal[1024];
    snprintf(wal, sizeof wal, "%s-wal", path);
    f = fopen(wal, "w");
    if (f != NULL) {
        fputs("a log whose database went missing", f);
        fclose(f);
    }
    char *err = NULL;
    db = shared_db_open(path, &err);
    CHECK(db == NULL && err != NULL && strstr(err, "-wal") != NULL,
          "a missing file with a -wal beside it is refused: %s",
          err ? err : "opened");
    free(err);
    shared_db_close(db);
    CHECK(!file_exists(path), "nothing created beside an orphan log");
    free(path);

    /* Stale leftovers of crashed creations beside the file: only files of
     * exactly the temporary shape, older than the stale age, are swept.   */
    static const char *const leftovers[] = {
        ".swept.db" SHARED_DB_CREATE_TMP_INFIX "AbC123",       /* stale     */
        ".swept.db" SHARED_DB_CREATE_TMP_INFIX "AbC123-wal",   /* stale     */
        ".swept.db" SHARED_DB_CREATE_TMP_INFIX "Fresh1",       /* fresh     */
        ".swept.db" SHARED_DB_CREATE_TMP_INFIX "toolong1",     /* shape     */
        ".swept.db" SHARED_DB_CREATE_TMP_INFIX "AbC123.bak",   /* shape     */
        ".other.db" SHARED_DB_CREATE_TMP_INFIX "AbC123",       /* other db  */
    };
    static const int swept[] = { 1, 1, 0, 0, 0, 0 };
    char left[6][1024];
    for (size_t i = 0; i < 6; i++) {
        snprintf(left[i], sizeof left[i], "%s/%s", dir, leftovers[i]);
        f = fopen(left[i], "w");
        if (f != NULL) {
            fputs("half a file", f);
            fclose(f);
        }
        if (i != 2) {
            struct timeval tv[2];
            tv[0].tv_sec = tv[1].tv_sec = time(NULL)
                                          - SHARED_DB_TMP_STALE_SEC - 60;
            tv[0].tv_usec = tv[1].tv_usec = 0;
            CHECK(utimes(left[i], tv) == 0, "utimes");
        }
    }
    path = tpath("create/swept.db");
    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create beside leftovers");
    shared_db_close(db);
    for (size_t i = 0; i < 6; i++) {
        CHECK(file_exists(left[i]) == !swept[i], "%s %s", leftovers[i],
              swept[i] ? "not swept" : "swept");
        unlink(left[i]);
    }
    free(path);
    free(dir);
}

/*
 * rev_of — a change_rev value, -1 on error.
 *
 * Inputs:
 *   db   — open connection.
 *   name — SHARED_DB_REV_TASKS or SHARED_DB_REV_NOTES.
 *
 * Output:
 *   the revision, or -1.
 */
static int64_t
rev_of(shared_db *db, const char *name)
{
    int64_t rev = -1;
    return shared_db_rev(db, name, &rev, NULL) == 0 ? rev : -1;
}

/*
 * test_change_rev — each app's revision moves on its own tables' INSERT /
 * UPDATE / DELETE and on nothing else; a missing row is a finding.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_change_rev(void)
{
    char *path = tpath("rev.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "open");
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(rev_of(db, SHARED_DB_REV_TASKS) == 0
          && rev_of(db, SHARED_DB_REV_NOTES) == 0, "both start at 0");
    static const struct {
        const char *sql;
        int64_t     tasks;          /* expected rise of each rev          */
        int64_t     notes;
    } steps[] = {
        { "INSERT INTO tasks (id, title) VALUES (1, 'a'), (2, 'b')", 2, 0 },
        { "UPDATE tasks SET title = 'c' WHERE id = 1", 1, 0 },
        { "INSERT INTO attachments (task_id, path) VALUES (1, '/x')", 1, 0 },
        { "INSERT INTO notes (id, created_at, updated_at)"
          " VALUES (1, 0, 0)", 0, 1 },
        /* A tag is both apps': its row moves both revisions.              */
        { "INSERT INTO tags (id, name) VALUES (1, 't')", 1, 1 },
        { "UPDATE tags SET emoji = 'x' WHERE id = 1", 1, 1 },
        { "INSERT INTO note_tags (note_id, tag_id, in_field)"
          " VALUES (1, 1, 1)", 0, 1 },
        { "INSERT INTO task_tags (task_id, tag_id) VALUES (1, 1)", 1, 0 },
        /* The link, and the action tag it gives the task: its name and
         * its task_tags row.                                              */
        { "INSERT INTO note_task (uid, task_id, note_id, ord)"
          " VALUES (1, 2, 1, 0); UPDATE action_uid_seq SET next = 2", 3, 1 },
        { "UPDATE notes SET title = 'n' WHERE id = 1", 0, 1 },
        { "INSERT INTO shared_settings (key, value) VALUES ('k', 'v');"
          " INSERT INTO sync_state (key, value) VALUES ('s', 'v')", 0, 0 },
        /* Deleting the note: note_tags and note_task cascade, the trigger
         * tombstones task 2, which drops its tag row and so the action
         * tag; tag t stays, task 1 carries it.                            */
        { "DELETE FROM notes WHERE id = 1", 4, 3 },
        { "DELETE FROM attachments", 1, 0 },
    };
    for (size_t i = 0; i < sizeof steps / sizeof *steps; i++) {
        int64_t t0 = rev_of(db, SHARED_DB_REV_TASKS);
        int64_t n0 = rev_of(db, SHARED_DB_REV_NOTES);
        exec_db(db, steps[i].sql);
        int64_t dt = rev_of(db, SHARED_DB_REV_TASKS) - t0;
        int64_t dn = rev_of(db, SHARED_DB_REV_NOTES) - n0;
        CHECK(dt == steps[i].tasks && dn == steps[i].notes,
              "%.50s: tasks +%lld (want %lld), notes +%lld (want %lld)",
              steps[i].sql, (long long)dt, (long long)steps[i].tasks,
              (long long)dn, (long long)steps[i].notes);
    }
    int64_t rev = 0;
    char *err = NULL;
    CHECK(shared_db_rev(db, "calendar", &rev, &err) == -1 && err != NULL,
          "unknown rev name");
    free(err);

    exec_db(db, "DELETE FROM change_rev WHERE name = '" SHARED_DB_REV_NOTES
                "'");
    shared_db_findings f;
    CHECK(shared_db_check(db, 0, &f, NULL) == 0
          && count_kind(&f, SHARED_DB_FINDING_CHANGE_REV) == 1,
          "a missing change_rev row is a finding");
    shared_db_findings_free(&f);
    shared_db_close(db);
    free(path);
}

/*
 * test_refusals — old tasks.db (v14) and notes.db (v5), a foreign
 * application_id, our id at other versions, and a non-database file are
 * all refused untouched.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_refusals(void)
{
    char *p = tpath("old_tasks.db");
    raw_exec(p, "PRAGMA journal_mode = WAL;"
                "CREATE TABLE lists (id INTEGER PRIMARY KEY, name TEXT);"
                "CREATE TABLE tasks (id INTEGER PRIMARY KEY, list_id INTEGER,"
                " title TEXT);"
                "INSERT INTO lists VALUES (1, 'Inbox');"
                "PRAGMA user_version = 14;");
    free(p);
    expect_refused("old_tasks.db", "old tasks.db");

    /* The same while its own app holds it open with unmerged WAL content:
     * still refused, and the main file is not checkpointed.              */
    p = tpath("old_tasks_live.db");
    sqlite3 *live = NULL;
    CHECK(sqlite3_open(p, &live) == SQLITE_OK, "open live old tasks.db");
    exec_on(live, "PRAGMA journal_mode = WAL;"
                  "PRAGMA wal_autocheckpoint = 0;"
                  "CREATE TABLE tasks (id INTEGER PRIMARY KEY);"
                  "INSERT INTO tasks VALUES (1);"
                  "PRAGMA user_version = 14;");
    free(p);
    expect_refused("old_tasks_live.db", "old tasks.db held open");
    sqlite3_close(live);

    p = tpath("old_notes.db");
    raw_exec(p, "CREATE TABLE folders (id INTEGER PRIMARY KEY, name TEXT);"
                "CREATE TABLE notes (id INTEGER PRIMARY KEY, title TEXT);"
                "PRAGMA user_version = 5;");
    free(p);
    expect_refused("old_notes.db", "old notes.db");

    p = tpath("foreign.db");
    raw_exec(p, "CREATE TABLE t (x); PRAGMA application_id = 305419896;"
                "PRAGMA user_version = 100;");
    free(p);
    expect_refused("foreign.db", "foreign application_id");

    char sql[160];
    /* 99: older than the first version a migration starts from (100);
     * 101 and 102: development versions of 200 that were never released,
     * with no step from them.                                            */
    p = tpath("older.db");
    snprintf(sql, sizeof sql, "CREATE TABLE t (x); PRAGMA application_id = %d;"
             "PRAGMA user_version = 99;", SHARED_DB_APPLICATION_ID);
    raw_exec(p, sql);
    free(p);
    expect_refused("older.db", "older schema version");
    for (int v = 101; v <= 102; v++) {
        char name[32];
        snprintf(name, sizeof name, "dev_v%d.db", v);
        p = tpath(name);
        snprintf(sql, sizeof sql, "CREATE TABLE t (x);"
                 " PRAGMA application_id = %d; PRAGMA user_version = %d;",
                 SHARED_DB_APPLICATION_ID, v);
        raw_exec(p, sql);
        free(p);
        expect_refused(name, "an unreleased schema version");
    }

    p = tpath("newer.db");
    snprintf(sql, sizeof sql, "PRAGMA application_id = %d;"
             "PRAGMA user_version = %d;", SHARED_DB_APPLICATION_ID,
             SHARED_DB_SCHEMA_VERSION + 1);
    raw_exec(p, sql);
    free(p);
    expect_refused("newer.db", "newer schema version");

    p = tpath("stamped_only_version.db");
    raw_exec(p, "PRAGMA user_version = 100;");
    free(p);
    expect_refused("stamped_only_version.db", "user_version without id");

    p = tpath("text.db");
    FILE *f = fopen(p, "w");
    if (f != NULL) {
        fputs("this is not a database, it is a text file of some length\n", f);
        fclose(f);
    }
    free(p);
    expect_refused("text.db", "text file");

    p = tpath("missing.db");
    shared_db *db = shared_db_open_readonly(p, NULL);
    CHECK(db == NULL && !file_exists(p), "read-only open of a missing file");
    shared_db_close(db);
    free(p);
}

/*
 * read_file_line — the contents of a small text file.
 *
 * Inputs:
 *   path — the file.
 *   buf  — out buffer.
 *   len  — its size.
 *
 * Output:
 *   buf, or "" when unreadable.
 */
static char *
read_file_line(const char *path, char *buf, size_t len)
{
    buf[0] = '\0';
    FILE *f = fopen(path, "r");
    if (f != NULL) {
        size_t n = fread(buf, 1, len - 1, f);
        buf[n] = '\0';
        fclose(f);
    }
    return buf;
}

/*
 * test_paths — $HERMIT_SHARED_DB wins; the pointer file; the default;
 * the atomic setter; malformed pointers are errors.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_paths(void)
{
    char *saved = getenv(SHARED_DB_ENV_VAR) ? strdup(getenv(SHARED_DB_ENV_VAR))
                                            : NULL;
    char *envdb = tpath("env.db");
    setenv(SHARED_DB_ENV_VAR, envdb, 1);
    char *got = shared_db_path(NULL);
    CHECK(got != NULL && strcmp(got, envdb) == 0, "env var wins");
    free(got);
    setenv(SHARED_DB_ENV_VAR, "relative/path.db", 1);
    char *err = NULL;
    got = shared_db_path(&err);
    CHECK(got == NULL && err != NULL, "relative env var refused");
    free(got);
    free(err);

    /* Sandboxed: the per-user pointer is never written.                  */
    setenv(SHARED_DB_ENV_VAR, envdb, 1);
    err = NULL;
    CHECK(shared_db_set_default_path(envdb, &err) == -1 && err != NULL,
          "set as default refused while $%s is set", SHARED_DB_ENV_VAR);
    free(err);

    /* Backups default to "backups" in the open file's own directory,
     * whatever $HERMIT_SHARED_DB says.                                    */
    char *subdir = tpath("elsewhere");
    mkdir(subdir, 0700);
    char *sandbox = tpath("elsewhere/sandbox.db");
    shared_db *sdb = shared_db_open(sandbox, NULL);
    char *bdir = sdb != NULL ? shared_db_backup_dir(sdb, NULL) : NULL;
    char *beside = tpath("elsewhere/backups");
    CHECK(bdir != NULL && strcmp(bdir, beside) == 0,
          "backups beside the open file (%s)", bdir != NULL ? bdir : "NULL");
    free(beside);
    free(bdir);
    shared_db_close(sdb);
    free(sandbox);
    free(subdir);

    if (saved != NULL) {
        setenv(SHARED_DB_ENV_VAR, saved, 1);
    }
    free(saved);
    free(envdb);

    char *base = tpath("hermit/nested");
    char *def = tpath("hermit/nested/" SHARED_DB_FILE_NAME);
    char *pointer = tpath("hermit/nested/" SHARED_DB_POINTER_NAME);
    got = shared_db_path_in(base, NULL);
    CHECK(got != NULL && strcmp(got, def) == 0, "default path");
    free(got);
    struct stat st;
    CHECK(stat(base, &st) == 0 && S_ISDIR(st.st_mode)
          && (st.st_mode & 0777) == 0700, "base dir created 0700");

    char *other = tpath("elsewhere.db");
    CHECK(shared_db_set_default_path_in(base, other, NULL) == 0, "set default");
    got = shared_db_path_in(base, NULL);
    CHECK(got != NULL && strcmp(got, other) == 0, "pointer file followed");
    free(got);
    char line[4096], want[4096];
    snprintf(want, sizeof want, "%s\n", other);
    CHECK(strcmp(read_file_line(pointer, line, sizeof line), want) == 0,
          "pointer file holds one line");

    DIR *d = opendir(base);
    int stray = 0;
    struct dirent *ent;
    while (d != NULL && (ent = readdir(d)) != NULL) {
        stray += strstr(ent->d_name, ".tmp.") != NULL;
    }
    if (d != NULL) {
        closedir(d);
    }
    CHECK(stray == 0, "no temporary file left behind");

    err = NULL;
    CHECK(shared_db_set_default_path_in(base, "rel.db", &err) == -1
          && err != NULL, "relative default refused");
    free(err);
    got = shared_db_path_in(base, NULL);
    CHECK(got != NULL && strcmp(got, other) == 0, "refusal kept the pointer");
    free(got);

    FILE *f = fopen(pointer, "w");
    if (f != NULL) {
        fputs("not/absolute.db\n", f);
        fclose(f);
    }
    err = NULL;
    got = shared_db_path_in(base, &err);
    CHECK(got == NULL && err != NULL, "relative pointer is an error");
    free(got);
    free(err);
    f = fopen(pointer, "w");
    if (f != NULL) {
        fclose(f);
    }
    err = NULL;
    got = shared_db_path_in(base, &err);
    CHECK(got == NULL && err != NULL, "empty pointer is an error");
    free(got);
    free(err);

    CHECK(shared_db_set_default_path_in(base, NULL, NULL) == 0,
          "remove pointer");
    CHECK(!file_exists(pointer), "pointer removed");
    got = shared_db_path_in(base, NULL);
    CHECK(got != NULL && strcmp(got, def) == 0, "back to the default");
    free(got);
    free(other);
    free(pointer);
    free(def);
    free(base);
}

/*
 * test_location — cloud-synced folders (direct and through a symlink) and
 * missing directories are refused; a plain local directory is accepted.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_location(void)
{
    static const char *const clouds[] = {
        "home/Library/Mobile Documents/com~apple~CloudDocs",
        "home/Library/CloudStorage/GoogleDrive-x",
        "home/Dropbox/sub",
        "home/Google Drive",
    };
    char *home = tpath("home");
    char *ok_dir = tpath("home/local");
    mkdir(home, 0700);
    mkdir(ok_dir, 0700);
    for (size_t i = 0; i < sizeof clouds / sizeof *clouds; i++) {
        char cmd[512];
        char *dir = tpath(clouds[i]);
        snprintf(cmd, sizeof cmd, "mkdir -p '%s'", dir);
        CHECK(system(cmd) == 0, "mkdir %s", dir);
        char db[1024];
        snprintf(db, sizeof db, "%s/x.db", dir);
        char *err = NULL;
        CHECK(shared_db_location_check(db, home, &err) == -1 && err != NULL,
              "cloud folder %s accepted", clouds[i]);
        free(err);
        free(dir);
    }
    char *link = tpath("home/local/link");
    char *target = tpath("home/Dropbox");
    CHECK(symlink(target, link) == 0, "symlink");
    char *via_link = tpath("home/local/link/x.db");
    CHECK(shared_db_location_check(via_link, home, NULL) == -1,
          "cloud folder through a symlink accepted");

    char *ok = tpath("home/local/x.db");
    char *err = NULL;
    CHECK(shared_db_location_check(ok, home, &err) == 0,
          "local dir refused: %s", err ? err : "");
    free(err);
    char *missing = tpath("home/nope/x.db");
    CHECK(shared_db_location_check(missing, home, NULL) == -1,
          "missing directory accepted");
    CHECK(shared_db_location_check("relative.db", home, NULL) == -1,
          "relative path accepted");
    free(missing);
    free(ok);
    free(via_link);
    free(target);
    free(link);
    free(ok_dir);
    free(home);
}

/*
 * write_setting — one committed write on a connection.
 *
 * Inputs:
 *   db    — open connection.
 *   key   — setting key.
 *   value — its value.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
write_setting(shared_db *db, const char *key, const char *value)
{
    if (shared_db_begin(db, NULL) != 0) {
        return -1;
    }
    if (shared_settings_set(db, key, value, NULL) != 0) {
        shared_db_rollback(db);
        return -1;
    }
    return shared_db_commit(db, NULL);
}

/*
 * test_data_version — shared_db_changed sees a commit from a second
 * connection and from a second process, but not the connection's own.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_data_version(void)
{
    char *path = tpath("dv.db");
    shared_db *a = shared_db_open(path, NULL);
    shared_db *b = shared_db_open(path, NULL);
    CHECK(a != NULL && b != NULL, "open two connections");
    if (a == NULL || b == NULL) {
        shared_db_close(a);
        shared_db_close(b);
        free(path);
        return;
    }
    CHECK(shared_db_changed(a) == 0, "quiet at first");
    CHECK(write_setting(b, "k", "1") == 0, "write on b");
    CHECK(shared_db_changed(a) == 1, "a sees b's write");
    CHECK(shared_db_changed(a) == 0, "once");
    CHECK(shared_db_changed(b) == 0, "b ignores its own write");
    CHECK(write_setting(a, "k", "2") == 0, "write on a");
    CHECK(shared_db_changed(a) == 0, "a ignores its own write");
    CHECK(shared_db_changed(b) == 1, "b sees a's write");

    fflush(NULL);
    pid_t pid = fork();
    if (pid == 0) {
        shared_db *c = shared_db_open(path, NULL);
        int rc = c != NULL && write_setting(c, "k", "3") == 0 ? 0 : 1;
        shared_db_close(c);
        _exit(rc);
    }
    int status = 0;
    CHECK(pid > 0 && waitpid(pid, &status, 0) == pid
          && WIFEXITED(status) && WEXITSTATUS(status) == 0, "child write");
    CHECK(shared_db_changed(a) == 1, "a sees another process's write");
    char *v = NULL;
    CHECK(shared_settings_get(a, "k", &v, NULL) == 1 && v != NULL
          && strcmp(v, "3") == 0, "value from the other process");
    free(v);

    shared_db *r = shared_db_open_readonly(path, NULL);
    CHECK(r != NULL, "read-only connection");
    if (r != NULL) {
        CHECK(shared_db_begin(r, NULL) == -1, "no writes on read-only");
        CHECK(write_setting(b, "k", "4") == 0, "write on b");
        CHECK(shared_db_changed(r) == 1, "read-only sees the write");
    }
    shared_db_close(r);
    CHECK(shared_db_begin(a, NULL) == 0 && shared_db_begin(a, NULL) == -1,
          "transactions do not nest");
    CHECK(shared_db_rollback(a) == 0, "rollback");
    shared_db_close(a);
    shared_db_close(b);
    free(path);
}

/*
 * test_poll — shared_db_poll: revs and "changed" from one snapshot; after
 * the connection's own commit it reports no change (rebase), after an
 * outside commit (even one followed by its own) it reports the change;
 * it works inside an open transaction and on a read-only connection.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_poll(void)
{
    char *path = tpath("poll.db");
    shared_db *a = shared_db_open(path, NULL);
    shared_db *b = shared_db_open(path, NULL);
    CHECK(a != NULL && b != NULL, "open two connections");
    if (a == NULL || b == NULL) {
        shared_db_close(a);
        shared_db_close(b);
        free(path);
        return;
    }
    int changed = -1;
    int64_t t = -1, n = -1;
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 0
          && t == 0 && n == 0, "quiet at first");

    exec_db(a, "INSERT INTO tasks (id, title) VALUES (1, 'L')");
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 0
          && t == 1 && n == 0, "own commit: no change, the rev moved (rebase)");

    exec_db(b, "INSERT INTO notes (id, created_at, updated_at) VALUES (1, 0, 0)");
    exec_db(a, "INSERT INTO tasks (id, title) VALUES (2, 'M')");
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 1
          && t == 2 && n == 1,
          "an outside commit before an own one is still a change");
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 0,
          "reported once");
    CHECK(shared_db_changed(a) == 0, "shared_db_changed agrees");

    exec_db(b, "INSERT INTO tasks (id, title) VALUES (3, 'N')");
    CHECK(shared_db_begin(a, NULL) == 0, "begin");
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 1
          && t == 3, "inside a transaction");
    CHECK(shared_db_commit(a, NULL) == 0, "the transaction is still open");

    shared_db *r = shared_db_open_readonly(path, NULL);
    CHECK(r != NULL, "read-only connection");
    if (r != NULL) {
        exec_db(b, "INSERT INTO notes (id, created_at, updated_at)"
                   " VALUES (2, 0, 0)");
        CHECK(shared_db_poll(r, &changed, &t, &n, NULL) == 0 && changed == 1
              && t == 3 && n == 2, "read-only connection");
    }
    shared_db_close(r);

    exec_db(b, "DELETE FROM change_rev WHERE name = '" SHARED_DB_REV_NOTES
               "'");
    char *err = NULL;
    CHECK(shared_db_poll(a, &changed, &t, &n, &err) == -1 && err != NULL
          && changed == 0, "a missing rev row is an error");
    free(err);
    exec_db(b, "INSERT INTO change_rev (name, rev) VALUES ('"
               SHARED_DB_REV_NOTES "', 0)");
    CHECK(shared_db_poll(a, &changed, &t, &n, NULL) == 0 && changed == 1,
          "a failed poll does not swallow the change");
    shared_db_close(a);
    shared_db_close(b);
    free(path);
}

/*
 * count_backups — backup-named files in a directory.
 *
 * Inputs:
 *   dir — directory.
 *
 * Output:
 *   the count.
 */
static int
count_backups(const char *dir)
{
    DIR *d = opendir(dir);
    int n = 0;
    struct dirent *ent;
    while (d != NULL && (ent = readdir(d)) != NULL) {
        n += strncmp(ent->d_name, SHARED_DB_BACKUP_PREFIX,
                     strlen(SHARED_DB_BACKUP_PREFIX)) == 0;
    }
    if (d != NULL) {
        closedir(d);
    }
    return n;
}

/*
 * test_shared_tags — the one tag table both apps share: names compare
 * case-insensitively and are never blank; a note_tags row names its source
 * (field, text or both); a live task may lose its last tag (201); a tag goes
 * when the last note or live task carrying it lets go (untagged,
 * tombstoned, purged, or its note deleted) and stays while either app's
 * item carries it; a task Notes writes is tagged with the action tag;
 * task_tags moves the "tasks" revision, note_tags the "notes" one, and a
 * tag's own row both.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_shared_tags(void)
{
    char *path = tpath("shared_tags.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create shared_tags.db");
    free(path);
    if (db == NULL) {
        return;
    }
    exec_db(db, "INSERT INTO tasks (id, title)"
                " VALUES (1, 'a'), (2, 'b'), (3, 'c');"
                "INSERT INTO tags (name, emoji, favorite_tasks)"
                " VALUES ('Work', 'W', 1), ('home', '', 0);"
                "INSERT INTO task_tags (task_id, tag_id)"
                " SELECT t.id, g.id FROM tasks t, tags g"
                " WHERE (g.name = 'work' AND t.id IN (1, 2))"
                "    OR (g.name = 'home' AND t.id IN (1, 3));");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'WORK'"
                        " AND emoji = 'W' AND favorite_tasks = 1"
                        " AND favorite_notes = 0") == 1,
          "names ignore case; a tag keeps its emoji and per-app favorites");
    sqlite3 *sq = shared_db_handle(db);
    CHECK(sqlite3_exec(sq, "INSERT INTO tags (name) VALUES ('work')",
                       NULL, NULL, NULL) == SQLITE_CONSTRAINT,
          "a second spelling of a tag is refused");
    CHECK(sqlite3_exec(sq, "INSERT INTO tags (name) VALUES ('  ')",
                       NULL, NULL, NULL) == SQLITE_CONSTRAINT,
          "a blank tag name is refused");

    exec_db(db, "DELETE FROM task_tags WHERE task_id = 3;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 3") == 0
          && query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'home'") == 1,
          "a live task's last tag can be taken off (201); the tag another task"
          " carries stays");

    int64_t t0 = rev_of(db, SHARED_DB_REV_TASKS);
    int64_t n0 = rev_of(db, SHARED_DB_REV_NOTES);
    exec_db(db, "DELETE FROM task_tags WHERE task_id = 1"
                " AND tag_id = (SELECT id FROM tags WHERE name = 'Work');");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'Work'") == 1,
          "a tag another task carries stays");
    CHECK(rev_of(db, SHARED_DB_REV_TASKS) == t0 + 1
          && rev_of(db, SHARED_DB_REV_NOTES) == n0,
          "untagging a task moves the tasks revision only");

    /* A note carrying Work keeps it alive once no task does.             */
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at)"
                " VALUES (1, 0, 0), (2, 0, 0);");
    CHECK(sqlite3_exec(sq, "INSERT INTO note_tags (note_id, tag_id)"
                           " SELECT 1, id FROM tags WHERE name = 'Work'",
                       NULL, NULL, NULL) == SQLITE_CONSTRAINT,
          "a note_tags row without a source is refused");
    t0 = rev_of(db, SHARED_DB_REV_TASKS);
    n0 = rev_of(db, SHARED_DB_REV_NOTES);
    exec_db(db, "INSERT INTO note_tags (note_id, tag_id, in_field)"
                " SELECT 1, id, 1 FROM tags WHERE name = 'Work';");
    CHECK(rev_of(db, SHARED_DB_REV_TASKS) == t0
          && rev_of(db, SHARED_DB_REV_NOTES) == n0 + 1,
          "tagging a note moves the notes revision only");
    exec_db(db, "UPDATE tasks SET deleted = 1 WHERE id = 2;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 2")
          == 0, "a tombstoned task loses its tags, its last one too");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'Work'") == 1,
          "a tag a note carries outlives its last task");
    t0 = rev_of(db, SHARED_DB_REV_TASKS);
    n0 = rev_of(db, SHARED_DB_REV_NOTES);
    exec_db(db, "UPDATE tags SET emoji = 'X' WHERE name = 'Work';");
    CHECK(rev_of(db, SHARED_DB_REV_TASKS) == t0 + 1
          && rev_of(db, SHARED_DB_REV_NOTES) == n0 + 1,
          "a tag's own change moves both revisions");

    /* A tag only a note carries: one source going keeps the row, the
     * note going takes the tag.                                          */
    exec_db(db, "INSERT INTO tags (name) VALUES ('idea');"
                "INSERT INTO note_tags (note_id, tag_id, in_field, in_text)"
                " SELECT 2, id, 1, 1 FROM tags WHERE name = 'idea';"
                "UPDATE note_tags SET in_field = 0 WHERE note_id = 2;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM note_tags WHERE note_id = 2"
                        " AND in_field = 0 AND in_text = 1") == 1,
          "a text tag stays when the field lets go");
    exec_db(db, "DELETE FROM notes WHERE id = 2;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'idea'") == 0,
          "a deleted note's last tag goes with it");
    exec_db(db, "DELETE FROM note_tags WHERE note_id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = 'Work'") == 0,
          "a tag nothing carries any more is deleted");

    exec_db(db, "DELETE FROM tasks WHERE id IN (1, 3);");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags") == 0,
          "purged tasks' tags go, their last ones too");

    exec_db(db, "INSERT INTO tasks (id, title) VALUES (4, 'noted');"
                "INSERT INTO note_task (uid, task_id, note_id, ord)"
                " VALUES (1, 4, 1, 0); UPDATE action_uid_seq SET next = 2;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt"
                        " JOIN tags g ON g.id = tt.tag_id"
                        " WHERE tt.task_id = 4 AND g.name = '"
                        SHARED_DB_ACTION_LIST_NAME "' AND g.emoji = '"
                        SHARED_DB_ACTION_LIST_EMOJI "'") == 1,
          "a task Notes writes carries the action tag");

    /* Revived as Notes revives an item, with its subtask: the tombstone
     * took their tags, and neither comes back untagged.                  */
    exec_db(db, "INSERT INTO tasks (id, parent_id, title) VALUES (5, 4, 'sub');"
                "UPDATE tasks SET deleted = 1 WHERE id IN (4, 5);"
                "UPDATE tasks SET deleted = 0 WHERE id IN (4, 5);");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt JOIN tags g"
                        " ON g.id = tt.tag_id WHERE g.name = '"
                        SHARED_DB_ACTION_LIST_NAME "' AND tt.task_id IN (4, 5)")
          == 2, "a revived task without a tag gets the action tag");

    shared_db_findings f;
    CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
          "clean after the tag changes");
    print_findings(&f);
    shared_db_findings_free(&f);
    shared_db_close(db);
}

/*
 * read_text — the whole of a text file.
 *
 * Inputs:
 *   path — the file.
 *
 * Output:
 *   malloc'd, NUL-terminated contents; NULL when it cannot be read.
 */
static char *
read_text(const char *path)
{
    FILE *f = fopen(path, "r");
    char *text = NULL;
    long  len = -1;
    if (f != NULL && fseek(f, 0, SEEK_END) == 0 && (len = ftell(f)) >= 0
        && fseek(f, 0, SEEK_SET) == 0 && (text = malloc((size_t)len + 1)) != NULL) {
        text[fread(text, 1, (size_t)len, f)] = '\0';
    }
    if (f != NULL) {
        fclose(f);
    }
    return text;
}

/*
 * make_v100 — a file at schema version 100 in its own directory (so its
 * backups folder holds only the migration's backup), with the fixture's
 * schema, the given rows, and both stamps.
 *
 * Inputs:
 *   dir  — directory name in the test directory (created).
 *   rows — SQL run after the schema.
 *
 * Output:
 *   malloc'd path of the file (dir/v100.db); NULL when it could not be
 *   built (reported).
 */
static char *
make_v100(const char *dir, const char *rows)
{
    char *schema = read_text(FIXTURE_DIR "/v100_schema.sql");
    CHECK(schema != NULL, "read %s", FIXTURE_DIR "/v100_schema.sql");
    char name[256];
    snprintf(name, sizeof name, "%s/v100.db", dir);
    char *d = tpath(dir);
    char *path = tpath(name);
    mkdir(d, 0700);
    free(d);
    char stamps[96];
    snprintf(stamps, sizeof stamps, "PRAGMA application_id = %d;"
             "PRAGMA user_version = 100;", SHARED_DB_APPLICATION_ID);
    if (schema == NULL || raw_exec(path, schema) != 0 || raw_exec(path, rows) != 0
        || raw_exec(path, stamps) != 0) {
        free(path);
        path = NULL;
    }
    free(schema);
    return path;
}

/*
 * query_text — first column of the first row of a query, as text.
 *
 * Inputs:
 *   db  — open connection.
 *   sql — the query.
 *   buf — out buffer ("?" when the query failed or gave no row or NULL).
 *   len — its size.
 *
 * Output:
 *   buf.
 */
static const char *
query_text(shared_db *db, const char *sql, char *buf, size_t len)
{
    sqlite3_stmt *st = NULL;
    snprintf(buf, len, "?");
    if (sqlite3_prepare_v2(shared_db_handle(db), sql, -1, &st, NULL) == SQLITE_OK
        && sqlite3_step(st) == SQLITE_ROW && sqlite3_column_text(st, 0) != NULL) {
        snprintf(buf, len, "%s", (const char *)sqlite3_column_text(st, 0));
    }
    sqlite3_finalize(st);
    return buf;
}

/* The rows test_migrate migrates: lists in a group (one named like a
 * folder, one nameless, one empty, one deleted), a folder tree with names
 * repeated across branches and in another case, a trashed folder subtree,
 * #word tags in two cases, Notes items with and without the folder's name
 * already in front (in ASCII and in accented capitals), and an AUTOINCREMENT
 * high-water mark above the last note.                                     */
static const char V100_ROWS[] =
    "INSERT INTO list_groups (id, name) VALUES (1, ' Work ');"
    "INSERT INTO lists (id, name, emoji, position, group_id, deleted) VALUES"
    " (1, 'Deploy', 'D', 0, 1, 0), (2, 'Home', '', 1, NULL, 0),"
    " (3, 'Empty', 'E', 2, NULL, 0), (4, '', '', 3, NULL, 0),"
    " (5, 'Gone', '', 4, NULL, 1), (6, 'summit', 'S', 5, NULL, 0);"
    "INSERT INTO tasks (id, list_id, parent_id, title, position, deleted) VALUES"
    " (1, 1, NULL, 'release', 0, 0), (2, 1, 1, 'tag it', 7, 0),"
    " (3, 2, NULL, 'garden', 0, 0), (4, 4, NULL, 'nameless', 0, 0),"
    " (5, 5, NULL, 'deleted', 0, 1), (6, 2, NULL, 'rerun the reports', 0, 0),"
    " (7, 2, NULL, 'summit: already', 0, 0),"
    " (8, 2, NULL, '\xc3\x89T\xc3\x89 - plan', 0, 0),"
    " (9, 2, NULL, 'loose', 0, 0), (11, 2, NULL, 'old', 0, 1);"
    "INSERT INTO folders (id, parent_id, name, emoji, trashed) VALUES"
    " (1, NULL, 'Sage', '', 0), (2, 1, 'Deployments', 'R', 0),"
    " (3, 2, 'Summit', '', 0), (4, NULL, ' \xc3\xa9t\xc3\xa9 ', '', 0),"
    " (5, NULL, 'Old', '', 1), (6, 5, 'Inner', '', 0),"
    " (7, NULL, 'Deployments', '', 0), (8, NULL, 'work', '', 0);"
    "INSERT INTO notes (id, folder_id, created_at, updated_at) VALUES"
    " (1, 3, 0, 0), (2, 4, 0, 0), (3, NULL, 0, 0), (4, 6, 0, 0),"
    " (5, 7, 0, 0), (6, 8, 0, 0), (50, NULL, 0, 0);"
    "DELETE FROM notes WHERE id = 50;"
    "INSERT INTO tags (id, name) VALUES (1, 'urgent'), (2, 'Urgent'),"
    " (3, 'sage');"
    "INSERT INTO note_tags (note_id, tag_id) VALUES (1, 3), (2, 1), (2, 2);"
    "INSERT INTO note_task (uid, task_id, note_id, ord, seen_title) VALUES"
    " (1, 6, 1, 0, 'rerun the reports'), (2, 7, 1, 1, 'summit: already'),"
    " (3, 8, 2, 0, '\xc3\x89T\xc3\x89 - plan'), (4, 9, 3, 0, 'loose'),"
    " (5, 11, 1, 2, 'old');"
    "UPDATE note_task SET seen_deleted = 1 WHERE uid = 5;"
    "UPDATE action_uid_seq SET next = 6;";

/*
 * test_migrate — a file at schema version 100 is refused by a read-only
 * open and brought to the current version by a read-write one, after a
 * backup: the result has exactly the schema a new file has, and every list,
 * list group, folder and #word tag is a tag, merged by name.  Then: a file
 * the migration would leave with a broken foreign key is rolled back, and
 * one whose backup fails is not migrated — both still at version 100.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_migrate(void)
{
    char *fresh = tpath("fresh.db");
    shared_db *db = shared_db_open(fresh, NULL);
    CHECK(db != NULL, "create fresh.db");
    if (db == NULL) {
        free(fresh);
        return;
    }
    int64_t objects = query_i64(db, "SELECT COUNT(*) FROM sqlite_master");
    shared_db_close(db);
    free(fresh);

    char *path = make_v100("mig", V100_ROWS);
    if (path == NULL) {
        return;
    }
    char *err = NULL;
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "read-only open migrated an old file");
    shared_db_close(db);
    free(err);

    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    char *backups = tpath("mig/" SHARED_DB_BACKUP_DIR_NAME);
    CHECK(count_backups(backups) == 1, "one backup, made before migrating");
    free(backups);
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master") == objects,
          "migrated schema has every object a new file has");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE name IN"
                        " ('lists', 'list_groups', 'folders', 'trash_folder_ids',"
                        "  'action_items_ctx', 'mig_tags', 'mig_tasks')") == 0,
          "the old tables and views are gone");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_sequence WHERE name NOT IN"
                        " ('notes', 'tags')") == 0,
          "sqlite_sequence names only the current tables");

    char got[512];
    query_text(db, "SELECT group_concat(name || ':' || emoji, ',') FROM"
                   " (SELECT name, emoji FROM tags ORDER BY name COLLATE NOCASE)",
               got, sizeof got);
    CHECK(strcmp(got, SHARED_DB_ACTION_LIST_NAME ":" SHARED_DB_ACTION_LIST_EMOJI
                      ",Deploy:D,Deployments:R,Home:,Inner:,Old:,Sage:,"
                      "summit:S,Untagged:,urgent:,Work:,\xc3\xa9t\xc3\xa9:") == 0,
          "tags, by name: the earliest source's spelling and emoji, a"
          " later emoji filling a gap; nothing unused (got %s)", got);

    static const struct {
        int64_t     id;
        const char *tags;           /* "name:field:text", by name          */
    } notes[] = {
        { 1, "Deployments:1:0,Sage:1:1,summit:1:0" },
        { 2, "urgent:0:1,\xc3\xa9t\xc3\xa9:1:0" },
        { 3, "?" },
        { 4, "Inner:1:0,Old:1:0" },
        { 5, "Deployments:1:0" },
        { 6, "Work:1:0" },
    };
    for (size_t i = 0; i < sizeof notes / sizeof *notes; i++) {
        char sql[320];
        snprintf(sql, sizeof sql,
                 "SELECT group_concat(x, ',') FROM (SELECT g.name || ':'"
                 " || nt.in_field || ':' || nt.in_text AS x FROM note_tags nt"
                 " JOIN tags g ON g.id = nt.tag_id WHERE nt.note_id = %lld"
                 " ORDER BY g.name COLLATE NOCASE)", (long long)notes[i].id);
        query_text(db, sql, got, sizeof got);
        CHECK(strcmp(got, notes[i].tags) == 0,
              "note %lld has \"%s\", want \"%s\"", (long long)notes[i].id,
              got, notes[i].tags);
    }
    CHECK(query_i64(db, "SELECT group_concat(id, ',') FROM notes"
                        " WHERE trashed = 1") == 4,
          "a note inside a trashed folder is a trashed note");

    static const struct {
        int64_t     id;
        const char *tags;           /* "name", by name                     */
        const char *title;
    } tasks[] = {
        { 1, "Deploy,Work", "release" },
        { 2, "Deploy,Work", "tag it" },
        { 3, "Home", "garden" },
        { 4, "Untagged", "nameless" },
        { 5, "?", "deleted" },
        { 6, SHARED_DB_ACTION_LIST_NAME ",Home", "Summit - rerun the reports" },
        { 7, SHARED_DB_ACTION_LIST_NAME ",Home", "summit: already" },
        { 8, SHARED_DB_ACTION_LIST_NAME ",Home", "\xc3\x89T\xc3\x89 - plan" },
        { 9, SHARED_DB_ACTION_LIST_NAME ",Home", "loose" },
        { 11, "?", "old" },
    };
    for (size_t i = 0; i < sizeof tasks / sizeof *tasks; i++) {
        char sql[320];
        snprintf(sql, sizeof sql,
                 "SELECT group_concat(x, ',') FROM (SELECT g.name AS x"
                 " FROM task_tags tt JOIN tags g ON g.id = tt.tag_id"
                 " WHERE tt.task_id = %lld ORDER BY g.name COLLATE NOCASE)", (long long)tasks[i].id);
        query_text(db, sql, got, sizeof got);
        CHECK(strcmp(got, tasks[i].tags) == 0,
              "task %lld has \"%s\", want \"%s\"", (long long)tasks[i].id,
              got, tasks[i].tags);
        snprintf(sql, sizeof sql, "SELECT title FROM tasks WHERE id = %lld",
                 (long long)tasks[i].id);
        query_text(db, sql, got, sizeof got);
        CHECK(strcmp(got, tasks[i].title) == 0,
              "task %lld is titled \"%s\", want \"%s\"",
              (long long)tasks[i].id, got, tasks[i].title);
    }
    CHECK(query_i64(db, "SELECT COUNT(*) FROM note_task nt JOIN tasks t"
                        " ON t.id = nt.task_id WHERE "
                        SHARED_DB_SQL_ACTION_PENDING) == 1
          && query_i64(db, "SELECT updated_at > 0 FROM tasks WHERE id = 6") == 1,
          "the prefixed title is stamped and waits for Notes' pull");
    /* One order for the top-level tasks: the lists by name ('', Deploy,
     * Gone, Home), each list's own order kept; a subtask keeps its own.  */
    query_text(db, "SELECT group_concat(id, ',') FROM (SELECT id FROM tasks"
                   " WHERE parent_id IS NULL ORDER BY position)",
               got, sizeof got);
    CHECK(strcmp(got, "4,1,5,3,6,7,8,9,11") == 0
          && query_i64(db, "SELECT position FROM tasks WHERE id = 2") == 7,
          "top-level positions renumbered list by list (got %s)", got);
    exec_db(db, "INSERT INTO notes (created_at, updated_at) VALUES (0, 0);");
    CHECK(query_i64(db, "SELECT MAX(id) FROM notes") == 51,
          "a deleted note's id is never handed out again");
    exec_db(db, "DELETE FROM notes WHERE id = 51;");

    shared_db_findings f;
    CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
          "clean after the migration");
    print_findings(&f);
    shared_db_findings_free(&f);
    shared_db_close(db);

    /* A Notes item linked to a task that is not there: the copy keeps the
     * link, foreign_key_check finds it, and the whole step rolls back.   */
    path = make_v100("mig_bad", "INSERT INTO lists (id, name) VALUES (1, 'L');"
                     "INSERT INTO notes (id, created_at, updated_at)"
                     " VALUES (1, 0, 0);"
                     "INSERT INTO note_task (uid, task_id, note_id, ord)"
                     " VALUES (1, 999, 1, 0);");
    if (path != NULL) {
        err = NULL;
        db = shared_db_open_existing(path, &err);
        CHECK(db == NULL && err != NULL && strstr(err, "foreign key") != NULL,
              "a migration that breaks a foreign key fails: %s",
              err ? err : "(opened)");
        free(err);
        shared_db_close(db);
        sqlite3 *sq = NULL;
        sqlite3_stmt *st = NULL;
        CHECK(sqlite3_open_v2(path, &sq, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK
              && sqlite3_prepare_v2(sq, "SELECT (SELECT user_version FROM"
                                        " pragma_user_version) * 10 + (SELECT"
                                        " COUNT(*) FROM lists)", -1, &st,
                                    NULL) == SQLITE_OK
              && sqlite3_step(st) == SQLITE_ROW
              && sqlite3_column_int64(st, 0) == 1001,
              "rolled back: still version 100, its list still there");
        sqlite3_finalize(st);
        sqlite3_close(sq);
        free(path);
    }

    /* The backup must come first: where it cannot be written, the file is
     * not migrated.                                                      */
    char *blocker = tpath("mig_nobackup_file");
    FILE *bf = fopen(blocker, "w");
    if (bf != NULL) {
        fclose(bf);
    }
    char rows[1200];
    snprintf(rows, sizeof rows, "INSERT INTO shared_settings (key, value)"
             " VALUES ('" SHARED_SETTING_BACKUP_DIR "', '%s/backups');", blocker);
    path = make_v100("mig_nobackup", rows);
    if (path != NULL) {
        err = NULL;
        db = shared_db_open_existing(path, &err);
        CHECK(db == NULL && err != NULL
              && strstr(err, "backup that must come first") != NULL,
              "no backup, no migration: %s", err ? err : "(opened)");
        free(err);
        shared_db_close(db);
        sqlite3 *sq = NULL;
        CHECK(sqlite3_open_v2(path, &sq, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK
              && sqlite3_exec(sq, "SELECT 1 FROM lists", NULL, NULL, NULL)
                 == SQLITE_OK, "not migrated: the old tables are still there");
        sqlite3_close(sq);
        free(path);
    }
    free(blocker);
}

/*
 * utc_backup_name — the backup path the module gives time `t` in `dir`
 * (SHARED_DB_BACKUP_PREFIX + UTC "YYYYMMDD-HHMMSSZ" + suffix + ".db").
 *
 * Inputs:
 *   dir    — backup directory.
 *   t      — the time.
 *   suffix — "" or e.g. "_01".
 *   buf    — out buffer.
 *   len    — its size.
 *
 * Output:
 *   buf.
 */
static char *
utc_backup_name(const char *dir, time_t t, const char *suffix, char *buf,
                size_t len)
{
    struct tm tm;
    char stamp[32];
    gmtime_r(&t, &tm);
    strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%SZ", &tm);
    snprintf(buf, len, "%s/%s%s%s.db", dir, SHARED_DB_BACKUP_PREFIX, stamp,
             suffix);
    return buf;
}

/*
 * get_setting_int — a shared_settings value as an integer, -1 when unset.
 *
 * Inputs:
 *   db  — open connection.
 *   key — setting key.
 *
 * Output:
 *   the value, or -1.
 */
static int64_t
get_setting_int(shared_db *db, const char *key)
{
    int64_t v = -1;
    shared_settings_get_int(db, key, -1, &v, NULL);
    return v;
}

/*
 * make_leftover — a directory `name` in `dir` holding one small file,
 * optionally back-dated by two hours (directory and file).
 *
 * Inputs:
 *   dir  — parent directory.
 *   name — directory name.
 *   old  — nonzero to back-date it past SHARED_DB_TMP_STALE_SEC.
 *
 * Output:
 *   malloc'd path of the directory.
 */
static char *
make_leftover(const char *dir, const char *name, int old)
{
    char *path = malloc(strlen(dir) + strlen(name) + 2);
    char file[2048];
    if (path == NULL) {
        exit(2);
    }
    sprintf(path, "%s/%s", dir, name);
    CHECK(mkdir(path, 0700) == 0, "mkdir %s", path);
    snprintf(file, sizeof file, "%s/copy.db", path);
    FILE *f = fopen(file, "w");
    if (f != NULL) {
        fputs("half a copy", f);
        fclose(f);
    }
    if (old) {
        struct timeval tv[2];
        tv[0].tv_sec = tv[1].tv_sec = time(NULL) - 2 * 3600;
        tv[0].tv_usec = tv[1].tv_usec = 0;
        CHECK(utimes(file, tv) == 0 && utimes(path, tv) == 0, "utimes");
    }
    return path;
}

/*
 * test_backup — verified copies with UTC names, the schedule and its
 * lease, last_at only on success, retention, never overwriting, foreign
 * files left alone.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_backup(void)
{
    char *path = tpath("bk.db");
    char *dir = tpath("backups");
    shared_db *db = shared_db_open(path, NULL);
    shared_db *other = shared_db_open(path, NULL);
    CHECK(db != NULL && other != NULL, "open");
    if (db == NULL || other == NULL) {
        shared_db_close(db);
        shared_db_close(other);
        free(dir);
        free(path);
        return;
    }
    exec_db(db, "INSERT INTO tasks (title) VALUES ('a'), ('b');");
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, dir, NULL);
    shared_settings_set(db, SHARED_SETTING_BACKUP_KEEP, "3", NULL);

    /* Explicitly off: nothing is due.  (The default is on.)               */
    time_t t0 = 1790000000;
    shared_settings_set(db, SHARED_SETTING_BACKUP_ENABLED, "0", NULL);
    CHECK(shared_db_backup_if_due(db, t0, NULL, NULL) == 0, "off when disabled");
    shared_settings_set(db, SHARED_SETTING_BACKUP_ENABLED, "1", NULL);
    shared_settings_set(db, SHARED_SETTING_BACKUP_INTERVAL_MIN, "1", NULL);

    char want[1024];
    char *out = NULL, *err = NULL;
    CHECK(shared_db_backup_if_due(db, t0, &out, &err) == 1,
          "first backup: %s", err ? err : "");
    free(err);
    utc_backup_name(dir, t0, "", want, sizeof want);
    CHECK(out != NULL && strcmp(out, want) == 0, "UTC name %s, want %s",
          out ? out : "NULL", want);
    CHECK(out != NULL && file_exists(out), "backup file exists");
    if (out != NULL) {
        shared_db *copy = shared_db_open_readonly(out, NULL);
        CHECK(copy != NULL && query_i64(copy, "SELECT COUNT(*) FROM tasks") == 2,
              "backup holds the data");
        shared_db_close(copy);
    }
    free(out);
    CHECK(count_prefixed(dir, SHARED_DB_BACKUP_TMP_PREFIX) == 0,
          "no temporary directory left");
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT) == (int64_t)t0,
          "last_at recorded");
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_CLAIM_AT) == -1,
          "the claim is released on success");

    CHECK(shared_db_backup_if_due(other, t0, NULL, NULL) == 0,
          "the other app finds it already done");
    CHECK(shared_db_backup_if_due(db, t0 + 30, NULL, NULL) == 0,
          "not due before the interval");

    /* Due, but nothing changed since: looked at, not copied.  */
    out = NULL;
    CHECK(shared_db_backup_if_due(db, t0 + 60, &out, NULL) == 0 && out == NULL
          && count_backups(dir) == 1, "an unchanged database is not copied");
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_SAME_AT) == (int64_t)t0 + 60
          && get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT) == (int64_t)t0
          && get_setting_int(db, SHARED_SETTING_BACKUP_CLAIM_AT) == -1,
          "the look is recorded, the last copy's time is not");
    shared_settings_set(db, SHARED_SETTING_BACKUP_SAME_AT, NULL, NULL);
    exec_db(db, "UPDATE tasks SET title = 'c' WHERE title = 'b';");

    /* The lease: a fresh claim by another app blocks; a stale one or one
     * from the future does not.                                           */
    time_t t1 = t0 + 60;
    char stamp[32];
    snprintf(stamp, sizeof stamp, "%lld", (long long)(t1 - 100));
    shared_settings_set(db, SHARED_SETTING_BACKUP_CLAIM_AT, stamp, NULL);
    CHECK(shared_db_backup_if_due(other, t1, NULL, NULL) == 0,
          "a fresh claim is respected");
    CHECK(count_backups(dir) == 1, "nothing made under someone's claim");

    /* Never overwrite: a file already holding the next name survives.    */
    char taken[1024];
    utc_backup_name(dir, t1, "", taken, sizeof taken);
    FILE *f = fopen(taken, "w");
    if (f != NULL) {
        fputs("precious", f);
        fclose(f);
    }
    snprintf(stamp, sizeof stamp, "%lld",
             (long long)(t1 - SHARED_BACKUP_CLAIM_LEASE_SEC - 1));
    shared_settings_set(db, SHARED_SETTING_BACKUP_CLAIM_AT, stamp, NULL);
    out = NULL;
    CHECK(shared_db_backup_if_due(other, t1, &out, NULL) == 1,
          "a stale claim is taken over");
    utc_backup_name(dir, t1, "_01", want, sizeof want);
    CHECK(out != NULL && strcmp(out, want) == 0,
          "a taken name gets a suffix (%s)", out ? out : "");
    free(out);
    char buf[64];
    CHECK(strcmp(read_file_line(taken, buf, sizeof buf), "precious") == 0,
          "an existing file was overwritten");

    /* Retention: 3 kept, the newest; foreign names untouched.            */
    char *foreign = tpath("backups/keep-me.db");
    f = fopen(foreign, "w");
    if (f != NULL) {
        fclose(f);
    }
    CHECK(count_backups(dir) == 3, "three so far");
    snprintf(stamp, sizeof stamp, "%lld", (long long)(t0 + 5000));
    for (int i = 2; i <= 4; i++) {
        /* A claim in the future (a clock that went back) is no claim.    */
        shared_settings_set(db, SHARED_SETTING_BACKUP_CLAIM_AT, stamp, NULL);
        exec_db(db, "INSERT INTO tasks (title) VALUES ('more');");
        CHECK(shared_db_backup_if_due(db, t0 + 60 * i, NULL, NULL) == 1,
              "backup %d", i);
    }
    CHECK(count_backups(dir) == 3, "retention keeps 3 (has %d)",
          count_backups(dir));
    CHECK(!file_exists(taken), "the oldest were pruned");
    CHECK(file_exists(foreign), "a foreign file was pruned");
    CHECK(file_exists(path), "the live file is untouched");

    /* A failure: last_error recorded, last_at unchanged, the claim kept,
     * so the next attempt waits out the lease.                          */
    time_t t5 = t0 + 600;
    exec_db(db, "INSERT INTO tasks (title) VALUES ('t5');");
    int64_t last_before = get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT);
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, "relative", NULL);
    err = NULL;
    CHECK(shared_db_backup_if_due(db, t5, NULL, &err) == -1 && err != NULL,
          "relative backup dir refused");
    free(err);
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT) == last_before,
          "last_at only on success");
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_CLAIM_AT) == (int64_t)t5,
          "a failed run keeps its claim");
    char *recorded = NULL;
    CHECK(shared_settings_get(db, SHARED_SETTING_BACKUP_LAST_ERROR, &recorded,
                              NULL) == 1, "failure recorded");
    free(recorded);
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, dir, NULL);
    CHECK(shared_db_backup_if_due(other, t5 + 60, NULL, NULL) == 0,
          "retry waits for the lease");
    CHECK(shared_db_backup_if_due(other, t5 + SHARED_BACKUP_CLAIM_LEASE_SEC,
                                  NULL, NULL) == 1, "retry after the lease");
    CHECK(shared_settings_get(db, SHARED_SETTING_BACKUP_LAST_ERROR, &recorded,
                              NULL) == 0, "success clears the error");
    free(recorded);

    /* A verified copy whose pruning fails: last_at recorded, the claim
     * released, the prune error in last_error, the path still returned.  */
    char *blocker = tpath("backups/" SHARED_DB_BACKUP_PREFIX
                          "20000101-000000Z.db");
    CHECK(mkdir(blocker, 0700) == 0, "a backup-named directory");
    char *inner = tpath("backups/" SHARED_DB_BACKUP_PREFIX
                        "20000101-000000Z.db/x");
    f = fopen(inner, "w");
    if (f != NULL) {
        fclose(f);
    }
    time_t t6 = t5 + 4 * SHARED_BACKUP_CLAIM_LEASE_SEC;
    exec_db(db, "INSERT INTO tasks (title) VALUES ('t6');");
    shared_settings_set(db, SHARED_SETTING_BACKUP_CLAIM_AT, NULL, NULL);
    out = NULL;
    err = NULL;
    CHECK(shared_db_backup_if_due(db, t6, &out, &err) == -1 && err != NULL
          && strstr(err, "removing old backups") != NULL,
          "a pruning failure is reported: %s", err ? err : "none");
    free(err);
    CHECK(out != NULL && file_exists(out), "the copy is still returned");
    free(out);
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT) == (int64_t)t6,
          "the copy succeeded: last_at recorded");
    CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_CLAIM_AT) == -1,
          "the claim is released");
    recorded = NULL;
    CHECK(shared_settings_get(db, SHARED_SETTING_BACKUP_LAST_ERROR, &recorded,
                              NULL) == 1 && recorded != NULL
          && strstr(recorded, "removing old backups") != NULL,
          "the prune error is recorded");
    free(recorded);
    unlink(inner);
    rmdir(blocker);
    free(inner);
    free(blocker);

    /* Leftovers of crashed runs: only stale directories of exactly the
     * temporary shape go.                                                 */
    char *stale = make_leftover(dir, SHARED_DB_BACKUP_TMP_PREFIX "AbC123", 1);
    char *fresh = make_leftover(dir, SHARED_DB_BACKUP_TMP_PREFIX "Fresh1", 0);
    char *odd = make_leftover(dir, SHARED_DB_BACKUP_TMP_PREFIX "toolong1", 1);
    char *plain = tpath("backups/" SHARED_DB_BACKUP_TMP_PREFIX "File01");
    f = fopen(plain, "w");
    if (f != NULL) {
        fclose(f);
    }
    out = NULL;
    CHECK(shared_db_backup(db, &out, NULL) == 0 && out != NULL,
          "manual backup");
    free(out);
    CHECK(!file_exists(stale), "a stale leftover was not removed");
    CHECK(file_exists(fresh), "a fresh run's directory was removed");
    CHECK(file_exists(odd), "a directory of another shape was removed");
    CHECK(file_exists(plain), "a file of the temporary shape was removed");
    free(stale);
    free(fresh);
    free(odd);
    free(plain);

    shared_db *ro = shared_db_open_readonly(path, NULL);
    CHECK(ro != NULL && shared_db_backup(ro, NULL, NULL) == -1,
          "backup refused on a read-only connection");
    shared_db_close(ro);
    CHECK(shared_db_begin(db, NULL) == 0
          && shared_db_backup(db, NULL, NULL) == -1
          && shared_db_rollback(db) == 0, "backup refused inside a transaction");

    free(foreign);
    shared_db_close(other);
    shared_db_close(db);
    free(dir);
    free(path);
}

/*
 * kill_mid_copy — progress handler for test_backup_crash's child: once
 * VACUUM INTO has opened its copy inside a temporary directory (it writes
 * the pages at its commit), kill this process outright (SIGKILL: no
 * cleanup of any kind runs).
 *
 * Inputs:
 *   ctx — the backup directory (const char *).
 *
 * Output:
 *   0 (continue) until it kills the process.
 */
static int
kill_mid_copy(void *ctx)
{
    const char *dir = ctx;
    DIR *d = opendir(dir);
    struct dirent *ent;
    while (d != NULL && (ent = readdir(d)) != NULL) {
        if (strncmp(ent->d_name, SHARED_DB_BACKUP_TMP_PREFIX,
                    strlen(SHARED_DB_BACKUP_TMP_PREFIX)) != 0) {
            continue;
        }
        char copy[2048];
        struct stat st;
        snprintf(copy, sizeof copy, "%s/%s/copy.db", dir, ent->d_name);
        if (stat(copy, &st) == 0) {
            kill(getpid(), SIGKILL);
        }
    }
    if (d != NULL) {
        closedir(d);
    }
    return 0;
}

/*
 * test_backup_crash — a backup killed (SIGKILL) half-way through its copy
 * leaves only a temporary directory: no backup-named file, nothing counted
 * by retention; the next run after it went stale removes it.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_backup_crash(void)
{
    char *path = tpath("crash.db");
    char *dir = tpath("crash_backups");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "open");
    if (db == NULL) {
        free(dir);
        free(path);
        return;
    }
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, dir, NULL);
    exec_db(db, "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1"
                " FROM n WHERE i < 4000)"
                " INSERT INTO sync_state (key, value)"
                " SELECT 'k' || i, hex(randomblob(60)) FROM n;");
    CHECK(shared_db_backup(db, NULL, NULL) == 0, "a first, good backup");

    fflush(NULL);
    pid_t pid = fork();
    if (pid == 0) {
        shared_db *c = shared_db_open(path, NULL);
        if (c != NULL) {
            sqlite3_progress_handler(shared_db_handle(c), 50, kill_mid_copy,
                                     dir);
            shared_db_backup(c, NULL, NULL);
        }
        _exit(3);                       /* not reached when the kill works */
    }
    int status = 0;
    CHECK(pid > 0 && waitpid(pid, &status, 0) == pid && WIFSIGNALED(status)
          && WTERMSIG(status) == SIGKILL, "child killed mid-copy (status %d)",
          status);
    CHECK(count_prefixed(dir, SHARED_DB_BACKUP_TMP_PREFIX) == 1,
          "the crash left its temporary directory");
    CHECK(count_backups(dir) == 1, "the crash made no backup-named file");

    /* Too fresh to be judged a leftover: kept by the next run.           */
    CHECK(shared_db_backup(db, NULL, NULL) == 0, "backup after the crash");
    CHECK(count_prefixed(dir, SHARED_DB_BACKUP_TMP_PREFIX) == 1,
          "a fresh leftover is left alone");
    CHECK(count_backups(dir) == 2, "two good backups");

    /* Once stale (every file in it back-dated: the crash also left the
     * copy's journal), the next run removes it.                          */
    char cmd[2048];
    snprintf(cmd, sizeof cmd, "touch -t 202001010000 '%s'/%s*/* '%s'/%s*",
             dir, SHARED_DB_BACKUP_TMP_PREFIX, dir,
             SHARED_DB_BACKUP_TMP_PREFIX);
    CHECK(system(cmd) == 0, "back-date the leftover");
    CHECK(shared_db_backup(db, NULL, NULL) == 0, "backup after it went stale");
    CHECK(count_prefixed(dir, SHARED_DB_BACKUP_TMP_PREFIX) == 0,
          "the stale leftover was removed");
    CHECK(count_backups(dir) == SHARED_BACKUP_KEEP_DEFAULT,
          "of three good backups, as many as are kept");
    shared_db_close(db);
    free(dir);
    free(path);
}

/*
 * test_backup_policy — shared_backup_policy_get's defaults and clamps, and
 * shared_db_set_backup_dir's checks.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_backup_policy(void)
{
    char *path = tpath("policy.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "open");
    if (db == NULL) {
        free(path);
        return;
    }
    static const struct {
        const char *key;
        const char *stored;          /* NULL = unset                      */
        int64_t     want;
    } cases[] = {
        { SHARED_SETTING_BACKUP_ENABLED, NULL, SHARED_BACKUP_ENABLED_DEFAULT },
        { SHARED_SETTING_BACKUP_ENABLED, "0", 0 },
        { SHARED_SETTING_BACKUP_ENABLED, "7", 1 },
        { SHARED_SETTING_BACKUP_INTERVAL_MIN, NULL,
          SHARED_BACKUP_INTERVAL_MIN_DEFAULT },
        { SHARED_SETTING_BACKUP_INTERVAL_MIN, "-5", 0 },
        { SHARED_SETTING_BACKUP_INTERVAL_MIN, "99999",
          SHARED_BACKUP_INTERVAL_MIN_MAX },
        { SHARED_SETTING_BACKUP_INTERVAL_MIN, "junk",
          SHARED_BACKUP_INTERVAL_MIN_DEFAULT },
        { SHARED_SETTING_BACKUP_KEEP, NULL, SHARED_BACKUP_KEEP_DEFAULT },
        { SHARED_SETTING_BACKUP_KEEP, "0", SHARED_BACKUP_KEEP_MIN },
        { SHARED_SETTING_BACKUP_KEEP, "9999", SHARED_BACKUP_KEEP_MAX },
        { SHARED_SETTING_BACKUP_KEEP, "12", 12 },
        { SHARED_SETTING_BACKUP_LAST_AT, NULL, 0 },
        { SHARED_SETTING_BACKUP_CLAIM_AT, "1790000000", 1790000000 },
    };
    for (size_t i = 0; i < sizeof cases / sizeof *cases; i++) {
        int64_t v = -42;
        shared_settings_set(db, cases[i].key, cases[i].stored, NULL);
        CHECK(shared_backup_policy_get(db, cases[i].key, &v, NULL) == 0
              && v == cases[i].want, "%s = %s: got %lld, want %lld",
              cases[i].key, cases[i].stored ? cases[i].stored : "(unset)",
              (long long)v, (long long)cases[i].want);
    }
    int64_t v = 0;
    char *err = NULL;
    CHECK(shared_backup_policy_get(db, "backup_dir", &v, &err) == -1
          && err != NULL, "not an integer policy key");
    free(err);

    char *folder = tpath("policy_dir");
    char *locked = tpath("policy_locked");
    char *file = tpath("policy.db");
    mkdir(folder, 0700);
    mkdir(locked, 0500);
    static const char *const bad[] = { "relative/dir", "/no/such/dir" };
    for (size_t i = 0; i < sizeof bad / sizeof *bad; i++) {
        err = NULL;
        CHECK(shared_db_set_backup_dir(db, bad[i], &err) == -1 && err != NULL,
              "backup dir %s accepted", bad[i]);
        free(err);
    }
    CHECK(shared_db_set_backup_dir(db, file, NULL) == -1, "a file accepted");
    CHECK(shared_db_set_backup_dir(db, locked, NULL) == -1,
          "an unwritable folder accepted");
    char *got = NULL;
    CHECK(shared_db_set_backup_dir(db, folder, NULL) == 0
          && shared_settings_get(db, SHARED_SETTING_BACKUP_DIR, &got, NULL) == 1
          && got != NULL && strcmp(got, folder) == 0, "folder stored");
    free(got);
    got = NULL;
    CHECK(shared_db_set_backup_dir(db, NULL, NULL) == 0
          && shared_settings_get(db, SHARED_SETTING_BACKUP_DIR, &got, NULL) == 0,
          "NULL returns to the default");
    free(got);
    chmod(locked, 0700);
    free(file);
    free(locked);
    free(folder);
    shared_db_close(db);
    free(path);
}

/*
 * corrupt_middle — overwrite the page in the middle of a (rollback-journal)
 * file with garbage, to make integrity_check fail.  (Not the last page:
 * VACUUM writes the views and triggers last, so that page holds schema.)
 *
 * Inputs:
 *   path — the file.
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
corrupt_middle(const char *path)
{
    struct stat st;
    int fd = open(path, O_WRONLY);
    if (fd < 0 || fstat(fd, &st) != 0 || st.st_size < 8192) {
        if (fd >= 0) {
            close(fd);
        }
        return -1;
    }
    char junk[4096];
    memset(junk, 0x5a, sizeof junk);
    int ok = pwrite(fd, junk, sizeof junk, st.st_size / 2 / 4096 * 4096)
             == 4096;
    close(fd);
    return ok ? 0 : -1;
}

/*
 * test_migrate_200 — a file at version 200 (the keep-one trigger still in
 * it) is refused by a read-only open and brought to 201 by a read-write
 * one, after a backup: the trigger is gone, the stamp is current, the
 * rows are as they were, and a task's last tag now comes off.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_migrate_200(void)
{
    char *dir = tpath("mig200");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("mig200/v200.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v200.db");
    if (db == NULL) {
        free(path);
        return;
    }
    exec_db(db, "INSERT INTO tasks (id, title) VALUES (1, 'kept');"
                "INSERT INTO tags (name) VALUES ('t');"
                "INSERT INTO task_tags (task_id, tag_id) VALUES (1, 1);");
    shared_db_close(db);
    raw_exec(path, "CREATE TRIGGER task_tags_keep_one BEFORE DELETE ON task_tags"
                   " BEGIN SELECT RAISE(ABORT, 'kept'); END;"
                   "DROP TABLE note_file;" CALENDAR_BEFORE_204 TASKS_BEFORE_206
                   "PRAGMA user_version = 200;");

    char *err = NULL;
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "read-only open refuses a version-200 file");
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 200: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    char *backups = tpath("mig200/" SHARED_DB_BACKUP_DIR_NAME);
    CHECK(count_backups(backups) == 1
          && count_prefixed(backups, SHARED_DB_MIGRATION_BACKUP_PREFIX) == 1,
          "one backup, made before migrating from 200, named for it");
    for (int i = 0; i <= SHARED_BACKUP_KEEP_DEFAULT; i++) {
        CHECK(shared_db_backup(db, NULL, NULL) == 0, "an ordinary backup");
    }
    CHECK(count_prefixed(backups, SHARED_DB_MIGRATION_BACKUP_PREFIX) == 1
          && count_backups(backups) == 1 + SHARED_BACKUP_KEEP_DEFAULT,
          "ordinary backups never push out the one before the migration");
    free(backups);
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 200: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master"
                        " WHERE name = 'task_tags_keep_one'") == 0,
          "migrated from 200: the keep-one trigger is gone");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tasks WHERE id = 1 AND title = 'kept'") == 1
          && query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 1") == 1,
          "migrated from 200: the rows are as they were");
    exec_db(db, "DELETE FROM task_tags WHERE task_id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags") == 0
          && query_i64(db, "SELECT COUNT(*) FROM tasks WHERE id = 1") == 1,
          "migrated from 200: the task's last tag comes off, the task stays");
    shared_db_close(db);
}

/*
 * test_migrate_201 — a file at version 201 (tasks without created_at) is
 * brought to 202 by a read-write open: the column exists, a task's
 * creation time is the earlier of its completed_at and updated_at that is
 * set, and one with neither stays 0.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_migrate_201(void)
{
    char *dir = tpath("mig201");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("mig201/v201.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v201.db");
    if (db == NULL) {
        free(path);
        return;
    }
    exec_db(db, "INSERT INTO tasks (id, title, updated_at, completed_at) VALUES"
                " (1, 'edited', 500, 0), (2, 'done early', 900, 400),"
                " (3, 'done late', 300, 700), (4, 'blank', 0, 0);");
    shared_db_close(db);
    raw_exec(path, "ALTER TABLE tasks DROP COLUMN created_at;"
                   "DROP TABLE note_file;" CALENDAR_BEFORE_204 TASKS_BEFORE_206
                   "PRAGMA user_version = 201;");

    char *err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 201: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 201: user_version");
    CHECK(query_i64(db, "SELECT created_at FROM tasks WHERE id = 1") == 500
          && query_i64(db, "SELECT created_at FROM tasks WHERE id = 2") == 400
          && query_i64(db, "SELECT created_at FROM tasks WHERE id = 3") == 300
          && query_i64(db, "SELECT created_at FROM tasks WHERE id = 4") == 0,
          "migrated from 201: created_at is the earliest known time");
    shared_db_close(db);
}

/*
 * test_note_file — schema 203: a file belongs to its note and goes with it.
 * A new file has the table; deleting a note deletes its files (and only
 * its files) in the same statement, which is how emptying the Trash frees
 * them; a name may not be blank; ids are never reused; and a file at 202
 * is brought to 203 by a read-write open with its notes untouched.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_note_file(void)
{
    char *dir = tpath("notefile");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("notefile/v203.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v203.db");
    if (db == NULL) {
        free(path);
        return;
    }
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at, trashed)"
                " VALUES (1, 1, 1, 0), (2, 1, 1, 1);"
                "INSERT INTO note_file (note_id, name, size, data) VALUES"
                " (1, 'a.bin', 3, x'010203'), (1, 'b.bin', 1, x'ff'),"
                " (2, 'c.bin', 2, x'0a0b');");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM note_file") == 3,
          "note_file takes rows");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_foreign_key_check") == 0,
          "note_file rows reference their notes");
    exec_db(db, "DELETE FROM notes WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM note_file WHERE note_id = 1") == 0
          && query_i64(db, "SELECT COUNT(*) FROM note_file WHERE note_id = 2") == 1,
          "deleting a note deletes its files, and only its files");
    exec_db(db, "DELETE FROM notes WHERE trashed = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM note_file") == 0,
          "emptying the Trash deletes the files of the notes it held");
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at) VALUES (3, 1, 1);"
                "INSERT INTO note_file (note_id, name, size, data)"
                " VALUES (3, 'd.bin', 1, x'00');");
    CHECK(query_i64(db, "SELECT id FROM note_file") == 4,
          "a file id is never reused");
    CHECK(shared_db_exec_sql(shared_db_handle(db),
                             "INSERT INTO note_file (note_id, name, size, data)"
                             " VALUES (3, '  ', 1, x'00');", NULL) != 0,
          "a blank file name is refused");
    shared_db_close(db);

    /* A file at 202 has no note_file; the open brings it to 203.           */
    raw_exec(path, "DROP TABLE note_file;" CALENDAR_BEFORE_204 TASKS_BEFORE_206
             "PRAGMA user_version = 202;");
    char *err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 202: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 202: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM notes WHERE id = 3") == 1
          && query_i64(db, "SELECT COUNT(*) FROM note_file") == 0,
          "migrated from 202: the notes are kept, note_file starts empty");
    shared_db_close(db);
}

/*
 * test_calendar_tables — schema 205: the calendar tables of the macOS
 * Calendar build.  A new file has cal_task and cal_note and no Google
 * event cache; a note's binding goes with the note (emptying the Trash
 * unbinds it), one per occurrence of an event.  A file at 203 (the cache,
 * gcal_task) is brought through 204 to 205 by a read-write open: Tasks'
 * bindings kept as cal_task, the cache and the Google account gone.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_calendar_tables(void)
{
    char *dir = tpath("calendar");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("calendar/v205.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v205.db");
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE name LIKE 'gcal%'") == 0,
          "a new file has no Google tables");
    exec_db(db, "INSERT INTO notes (id, created_at, updated_at, trashed)"
                " VALUES (1, 1, 1, 0), (2, 1, 1, 1);"
                "INSERT INTO cal_note (event_id, occurrence, note_id)"
                " VALUES ('ev', 100, 1), ('ev', 200, 2);");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM cal_note WHERE event_id = 'ev'") == 2,
          "each occurrence of an event has its own note");
    CHECK(shared_db_exec_sql(shared_db_handle(db),
                             "INSERT INTO cal_note (event_id, occurrence, note_id)"
                             " VALUES ('ev', 300, 99);", NULL) != 0,
          "a binding to a note that does not exist is refused");
    exec_db(db, "DELETE FROM notes WHERE trashed = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM cal_note WHERE note_id = 2") == 0
          && query_i64(db, "SELECT COUNT(*) FROM cal_note WHERE note_id = 1") == 1,
          "emptying the Trash unbinds its notes' events, and only theirs");
    shared_db_close(db);

    /* A file at 203: the Google cache and gcal_task, a binding, the account. */
    raw_exec(path, CALENDAR_BEFORE_204 TASKS_BEFORE_206
                   "INSERT INTO gcal_event (calendar_id, event_id, title, start, end)"
                   " VALUES ('c', 'e3', 'Lunch', 500, 600);"
                   "INSERT INTO gcal_task (task_id, calendar_id, event_id, pushed_start,"
                   " pushed_duration, pushed_title) VALUES (7, 'c', 'g7', 900, 60, 'Plan');"
                   "INSERT INTO sync_state (key, value) VALUES ('gcal_account', 'me@x'),"
                   " ('other', 'kept');"
                   "PRAGMA user_version = 203;");
    char *err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 203: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 203: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE name LIKE 'gcal%'") == 0,
          "migrated from 203: no Google tables left");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM cal_task WHERE task_id = 7 AND event_id = 'g7'"
                        " AND pushed_start = 900") == 1,
          "migrated from 203: Tasks' bindings kept as cal_task");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sync_state WHERE key = 'gcal_account'") == 0
          && query_i64(db, "SELECT COUNT(*) FROM sync_state WHERE key = 'other'") == 1,
          "migrated from 203: the Google account forgotten, other state kept");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM cal_note") == 0,
          "migrated from 203: cal_note starts empty");
    shared_db_close(db);
}

/*
 * test_recurring — schema 206: a recurring task is never Done.  The
 * recurring tag is the schema's: a task whose recur_interval becomes
 * nonzero carries it (made with its emoji), one whose interval goes back to
 * 0 loses it and the tag goes with its last carrier, and a revived
 * recurring task gets it back.  task_completion goes with its task and
 * moves the tasks revision.  A file at 205 (the lead and next-occurrence
 * columns, no log, no tag triggers) is brought up to date by a read-write
 * open: the columns gone, the log there, every recurring task tagged, and
 * its monthly task renumbered.  A file at 206 (the schedule's own start
 * date and time of day, the minute and hour units) is brought to 207: the
 * columns gone, an hourly task daily, a weekly task renumbered, every
 * recurring task due at SHARED_DB_TASK_RECUR_DUE_TIME and a task that does
 * not recur left at its own time.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_recurring(void)
{
    char *dir = tpath("recurring");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("recurring/v207.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v207.db");
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('tasks')"
                        " WHERE name IN ('recur_lead', 'recur_next',"
                        " 'recur_time', 'recur_start')") == 0,
          "a new file has no reset lead, next-occurrence stamp, start date or time");
    exec_db(db, "INSERT INTO tasks (id, title) VALUES (1, 'weekly'), (2, 'once');"
                "INSERT INTO tasks (id, title, recur_interval) VALUES (3, 'born daily', 1);"
                "UPDATE tasks SET recur_interval = 1, recur_unit = 1 WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags WHERE name = '"
                        SHARED_DB_RECUR_TAG_NAME "' AND emoji = '"
                        SHARED_DB_RECUR_TAG_EMOJI "'") == 1,
          "a task made recurring brings the recurring tag, with its emoji");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt JOIN tags g ON g.id = tt.tag_id"
                        " WHERE g.name = '" SHARED_DB_RECUR_TAG_NAME "'"
                        " AND tt.task_id IN (1, 3)") == 2
          && query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 2") == 0,
          "a task updated or inserted as recurring carries the tag; another does not");
    exec_db(db, "UPDATE tasks SET recur_interval = 2 WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 1") == 1,
          "changing the interval keeps the one tag");
    exec_db(db, "UPDATE tasks SET recur_interval = 0 WHERE id = 3;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id = 3") == 0
          && query_i64(db, "SELECT COUNT(*) FROM tags") == 1,
          "a task that stops recurring loses the tag; another still carries it");
    exec_db(db, "UPDATE tasks SET deleted = 1 WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tags") == 0,
          "the tag goes with its last carrier");
    exec_db(db, "UPDATE tasks SET deleted = 0 WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt JOIN tags g ON g.id = tt.tag_id"
                        " WHERE g.name = '" SHARED_DB_RECUR_TAG_NAME "'"
                        " AND tt.task_id = 1") == 1,
          "a revived recurring task gets the tag back");

    int64_t rev = query_i64(db, "SELECT rev FROM change_rev WHERE name = '"
                                SHARED_DB_REV_TASKS "'");
    exec_db(db, "INSERT INTO task_completion (task_id, completed_at, occurrence)"
                " VALUES (1, 100, 90), (1, 200, 190), (2, 300, 0);");
    CHECK(query_i64(db, "SELECT rev FROM change_rev WHERE name = '"
                        SHARED_DB_REV_TASKS "'") == rev + 3,
          "a completion moves the tasks revision");
    CHECK(shared_db_exec_sql(shared_db_handle(db),
                             "INSERT INTO task_completion (task_id, completed_at)"
                             " VALUES (99, 1);", NULL) != 0,
          "a completion of a task that does not exist is refused");
    exec_db(db, "DELETE FROM tasks WHERE id = 1;");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_completion WHERE task_id = 1") == 0
          && query_i64(db, "SELECT COUNT(*) FROM task_completion") == 1,
          "deleting a task deletes its completions, and only its own");
    shared_db_close(db);

    /* A file at 205: the two columns, no log, no tag triggers, a recurring
     * task without the tag.  The open brings it to 206.                   */
    raw_exec(path, TASKS_BEFORE_206
                   "UPDATE tasks SET recur_interval = 3, recur_unit = 4 WHERE id = 2;"
                   "INSERT INTO tasks (id, title, recur_interval, deleted)"
                   " VALUES (4, 'gone', 1, 1);"
                   "PRAGMA user_version = 205;");
    char *err = NULL;
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "read-only open refuses a version-205 file");
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 205: %s", err ? err : "?");
    free(err);
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 205: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('tasks')"
                        " WHERE name IN ('recur_lead', 'recur_next')") == 0,
          "migrated from 205: the lead and next-occurrence columns are gone");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master"
                        " WHERE name IN ('task_completion', 'idx_task_completion_task',"
                        " 'tasks_recur_tag_ins', 'tasks_recur_tag_on',"
                        " 'tasks_recur_tag_off', 'tasks_recur_tag_revive')") == 6,
          "migrated from 205: the log, its index and the tag triggers are there");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt JOIN tags g ON g.id = tt.tag_id"
                        " WHERE g.name = '" SHARED_DB_RECUR_TAG_NAME "'"
                        " AND g.emoji = '" SHARED_DB_RECUR_TAG_EMOJI "'"
                        " AND tt.task_id = 2") == 1
          && query_i64(db, "SELECT COUNT(*) FROM task_tags WHERE task_id IN (3, 4)") == 0,
          "migrated from 205: the live recurring task is tagged, the others are not");
    CHECK(query_i64(db, "SELECT recur_interval FROM tasks WHERE id = 2") == 3
          && query_i64(db, "SELECT recur_unit FROM tasks WHERE id = 2") == 2
          && query_i64(db, "SELECT COUNT(*) FROM task_completion") == 0,
          "migrated from 205: the rows are as they were (the month renumbered), "
          "the log starts empty");
    shared_db_close(db);

    /* A file at 206: the schedule's own columns and the old unit numbers.
     * Task 2 every 3 hours, task 5 every 2 weeks, task 6 not recurring,
     * each at its own time of day.  The open brings it to 207.           */
    raw_exec(path, TASKS_BEFORE_207
                   "UPDATE tasks SET recur_unit = 1, due_time = 600 WHERE id = 2;"
                   "INSERT INTO tasks (id, title, recur_interval, recur_unit, due_time)"
                   " VALUES (5, 'weekly', 2, 3, 600), (6, 'once', 0, 0, 600);"
                   "PRAGMA user_version = 206;");
    err = NULL;
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "read-only open refuses a version-206 file");
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 206: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 206: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('tasks')"
                        " WHERE name IN ('recur_time', 'recur_start')") == 0,
          "migrated from 206: the start date and time columns are gone");
    CHECK(query_i64(db, "SELECT recur_interval FROM tasks WHERE id = 2") == 1
          && query_i64(db, "SELECT recur_unit FROM tasks WHERE id = 2") == 0,
          "migrated from 206: an hourly task is daily");
    CHECK(query_i64(db, "SELECT recur_interval FROM tasks WHERE id = 5") == 2
          && query_i64(db, "SELECT recur_unit FROM tasks WHERE id = 5") == 1,
          "migrated from 206: a weekly task keeps its count, its unit renumbered");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM tasks WHERE id IN (2, 5)"
                        " AND due_time = " SHARED_DB_STR(SHARED_DB_TASK_RECUR_DUE_TIME)) == 2
          && query_i64(db, "SELECT due_time FROM tasks WHERE id = 6") == 600,
          "migrated from 206: every recurring task is due at the recurring time, "
          "a task that does not recur keeps its own");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM task_tags tt JOIN tags g ON g.id = tt.tag_id"
                        " WHERE g.name = '" SHARED_DB_RECUR_TAG_NAME "'"
                        " AND tt.task_id IN (2, 5)") == 2,
          "migrated from 206: the recurring tasks still carry the tag");
    shared_db_close(db);
}

/*
 * test_browser_tables — schema 208: the Browser app's tables and their
 * change_rev row.  A new file has all three tables and the row; a row
 * change in any of them raises the browser revision and nothing else; a
 * file at 207 (no browser tables, two change_rev rows) is brought to 208
 * with its data intact, and a read-only open refuses it until then.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_browser_tables(void)
{
    char *dir = tpath("browser");
    mkdir(dir, 0700);
    free(dir);
    char *path = tpath("browser/v208.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v208.db");
    if (db == NULL) {
        free(path);
        return;
    }
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table'"
                        " AND name IN ('browser_bookmark', 'browser_history',"
                        " 'browser_site')") == 3,
          "a new file has the three browser tables");
    CHECK(rev_of(db, SHARED_DB_REV_BROWSER) == 0, "the browser revision starts at 0");
    static const struct {
        const char *sql;
        int64_t     browser;        /* expected rise of each rev          */
        int64_t     tasks;
    } steps[] = {
        { "INSERT INTO browser_bookmark (title, url)"
          " VALUES ('a', 'https://a.example/'), ('b', 'https://b.example/')", 2, 0 },
        { "UPDATE browser_bookmark SET position = 1 WHERE title = 'b'", 1, 0 },
        { "INSERT INTO browser_history (url, title, first_visit, last_visit)"
          " VALUES ('https://a.example/', 'A', 1, 1)", 1, 0 },
        { "UPDATE browser_history SET visits = visits + 1, last_visit = 2", 1, 0 },
        { "INSERT INTO browser_site (host, block_ads) VALUES ('a.example', 0)", 1, 0 },
        { "INSERT INTO tasks (id, title) VALUES (1, 'a')", 0, 1 },
        { "DELETE FROM browser_bookmark", 2, 0 },
    };
    for (size_t i = 0; i < sizeof steps / sizeof *steps; i++) {
        int64_t b0 = rev_of(db, SHARED_DB_REV_BROWSER);
        int64_t t0 = rev_of(db, SHARED_DB_REV_TASKS);
        exec_db(db, steps[i].sql);
        int64_t dbr = rev_of(db, SHARED_DB_REV_BROWSER) - b0;
        int64_t dt  = rev_of(db, SHARED_DB_REV_TASKS) - t0;
        CHECK(dbr == steps[i].browser && dt == steps[i].tasks,
              "%.50s: browser +%lld (want %lld), tasks +%lld (want %lld)",
              steps[i].sql, (long long)dbr, (long long)steps[i].browser,
              (long long)dt, (long long)steps[i].tasks);
    }
    char *err = NULL;
    CHECK(sqlite3_exec(shared_db_handle(db), "INSERT INTO browser_bookmark (title, url, parent_id)"
                       " VALUES ('x', 'https://x.example/', 999)", NULL, NULL, NULL) == SQLITE_CONSTRAINT,
          "a bookmark's parent must exist");
    CHECK(sqlite3_exec(shared_db_handle(db), "INSERT INTO browser_history (url)"
                       " VALUES ('https://a.example/')", NULL, NULL, NULL) == SQLITE_CONSTRAINT,
          "one history row per URL");
    shared_db_close(db);

    /* A file at 207: no browser tables, two change_rev rows.  A task and a
     * note already in it survive the step.                                */
    raw_exec(path, BROWSER_BEFORE_208
                   "INSERT INTO notes (id, created_at, updated_at) VALUES (1, 0, 0);"
                   "PRAGMA user_version = 207;");
    db = shared_db_open_readonly(path, &err);
    CHECK(db == NULL && err != NULL, "read-only open refuses a version-207 file");
    shared_db_close(db);
    free(err);
    err = NULL;
    db = shared_db_open_existing(path, &err);
    CHECK(db != NULL, "migrate 207: %s", err ? err : "?");
    free(err);
    free(path);
    if (db == NULL) {
        return;
    }
    CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION,
          "migrated from 207: user_version");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table'"
                        " AND name LIKE 'browser_%'") == 5
          && query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger'"
                           " AND name LIKE 'change_rev_browser_%'") == 15,
          "migrated from 207: the browser tables and their triggers");
    CHECK(rev_of(db, SHARED_DB_REV_BROWSER) == 0
          && query_i64(db, "SELECT COUNT(*) FROM tasks") == 1
          && query_i64(db, "SELECT COUNT(*) FROM notes") == 1,
          "migrated from 207: the browser revision row, the data intact");
    shared_db_findings f;
    CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
          "migrated from 207: the file checks clean");
    shared_db_close(db);

    /* Schema 209: the autofill tables.  A file at 208 (the first three
     * browser tables, a bookmark in them) gains the two with its data
     * intact; a card needs four digits and a real expiry; the number is
     * not a column.                                                       */
    path = tpath("browser/v209.db");
    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v209.db");
    if (db != NULL) {
        exec_db(db, "INSERT INTO browser_address (given_name, family_name, street) VALUES ('A', 'B', '1 Road')");
        int64_t b0 = rev_of(db, SHARED_DB_REV_BROWSER);
        exec_db(db, "INSERT INTO browser_card (holder, last4, exp_month, exp_year) VALUES ('A B', '1234', 12, 2030)");
        CHECK(rev_of(db, SHARED_DB_REV_BROWSER) == b0 + 1, "a card raises the browser revision");
        CHECK(sqlite3_exec(shared_db_handle(db), "INSERT INTO browser_card (holder, last4, exp_month, exp_year)"
                           " VALUES ('x', '12', 1, 2030)", NULL, NULL, NULL) == SQLITE_CONSTRAINT,
              "a card's last4 is four characters");
        CHECK(sqlite3_exec(shared_db_handle(db), "INSERT INTO browser_card (holder, last4, exp_month, exp_year)"
                           " VALUES ('x', '1234', 13, 2030)", NULL, NULL, NULL) == SQLITE_CONSTRAINT,
              "a card's month is 1-12");
        CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('browser_card') WHERE name LIKE '%number%'") == 0,
              "no card number column");
        shared_db_close(db);
        raw_exec(path, BROWSER_BEFORE_209
                       "INSERT INTO browser_bookmark (title, url) VALUES ('k', 'https://k.example/');"
                       "PRAGMA user_version = 208;");
        db = shared_db_open_existing(path, &err);
        CHECK(db != NULL, "migrate 208: %s", err ? err : "?");
        free(err);
        err = NULL;
        if (db != NULL) {
            CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION
                  && query_i64(db, "SELECT COUNT(*) FROM browser_address") == 0
                  && query_i64(db, "SELECT COUNT(*) FROM browser_card") == 0
                  && query_i64(db, "SELECT COUNT(*) FROM browser_bookmark") == 1,
                  "migrated from 208: the autofill tables, the bookmark intact");
            CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
                  "migrated from 208: the file checks clean");
        }
    }
    free(path);
    shared_db_findings_free(&f);
    shared_db_close(db);

    /* Schema 210: the bookmark tree.  In a new file a folder is a row with
     * no URL and deleting it takes its contents; a file at 209 (a flat
     * table with folder paths) is rebuilt with a folder row per level of
     * each path, the bookmarks filed under the deepest, ids kept, and the
     * table's triggers back. */
    path = tpath("browser/v210.db");
    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v210.db");
    if (db != NULL) {
        exec_db(db, "INSERT INTO browser_bookmark (id, title, url) VALUES (1, 'F', '');"
                    "INSERT INTO browser_bookmark (id, title, url, parent_id) VALUES (2, 'in F', 'https://f.example/', 1);"
                    "INSERT INTO browser_bookmark (id, title, url, parent_id) VALUES (3, 'G', '', 1);"
                    "INSERT INTO browser_bookmark (id, title, url, parent_id) VALUES (4, 'in G', 'https://g.example/', 3);");
        int64_t b0 = rev_of(db, SHARED_DB_REV_BROWSER);
        exec_db(db, "DELETE FROM browser_bookmark WHERE id = 1");
        CHECK(query_i64(db, "SELECT COUNT(*) FROM browser_bookmark") == 0, "deleting a folder takes its contents, folders within too");
        CHECK(rev_of(db, SHARED_DB_REV_BROWSER) > b0, "which raises the browser revision");
        shared_db_close(db);
        raw_exec(path, BROWSER_BEFORE_210
                       "INSERT INTO browser_bookmark (id, title, url, folder, position) VALUES"
                       " (7, 'a', 'https://a.example/', 'Bookmarks Toolbar / Work / Clients', 0),"
                       " (8, 'b', 'https://b.example/', 'Reading', 0),"
                       " (9, 'c', 'https://c.example/', '', 0),"
                       " (10, 'd', 'https://d.example/', 'Bookmarks Toolbar', 0);"
                       "PRAGMA user_version = 209;");
        db = shared_db_open_existing(path, &err);
        CHECK(db != NULL, "migrate 209: %s", err ? err : "?");
        free(err);
        err = NULL;
        if (db != NULL) {
            CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION
                  && query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('browser_bookmark') WHERE name = 'folder'") == 0
                  && query_i64(db, "SELECT COUNT(*) FROM browser_bookmark") == 8
                  && query_i64(db, "SELECT COUNT(*) FROM browser_bookmark WHERE url = ''") == 4,
                  "migrated from 209: the tree shape, four bookmarks and four folders");
            CHECK(query_i64(db, "SELECT COUNT(*) FROM browser_bookmark a"
                                " JOIN browser_bookmark c ON a.parent_id = c.id"
                                " JOIN browser_bookmark w ON c.parent_id = w.id"
                                " JOIN browser_bookmark t ON w.parent_id = t.id"
                                " WHERE a.id = 7 AND c.title = 'Clients' AND c.url = '' AND w.title = 'Work'"
                                " AND t.title = 'Bookmarks Toolbar' AND t.parent_id IS NULL") == 1
                  && query_i64(db, "SELECT COUNT(*) FROM browser_bookmark d JOIN browser_bookmark t ON d.parent_id = t.id"
                                   " WHERE d.id = 10 AND t.title = 'Bookmarks Toolbar'") == 1
                  && query_i64(db, "SELECT parent_id IS NULL FROM browser_bookmark WHERE id = 9") == 1,
                  "migrated from 209: a path is a chain of folders, shared where paths share a prefix, ids kept");
            CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'trigger'"
                                " AND name LIKE 'change_rev_browser_bookmark_%'") == 3,
                  "migrated from 209: the table's triggers are back");
            CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
                  "migrated from 209: the file checks clean");
        }
    }
    free(path);
    shared_db_findings_free(&f);
    shared_db_close(db);

    /* Schema 211: a site's permissions.  A new file's browser_site has the
     * four columns, 0 by default and nothing past 3; a file at 210 gains
     * them with its rows kept, every permission at the default. */
    path = tpath("browser/v211.db");
    db = shared_db_open(path, NULL);
    CHECK(db != NULL, "create v211.db");
    if (db != NULL) {
        CHECK(query_i64(db, "SELECT COUNT(*) FROM pragma_table_info('browser_site')"
                            " WHERE name IN ('camera', 'microphone', 'screen', 'popups')") == 4,
              "a new file's browser_site has the permission columns");
        exec_db(db, "INSERT INTO browser_site (host, camera) VALUES ('a.example', 2)");
        CHECK(query_i64(db, "SELECT camera * 10 + microphone FROM browser_site WHERE host = 'a.example'") == 20,
              "a permission is stored, the others at the default");
        CHECK(sqlite3_exec(shared_db_handle(db), "UPDATE browser_site SET screen = 4", NULL, NULL, NULL) != SQLITE_OK,
              "a permission past deny is refused");
        shared_db_close(db);
        raw_exec(path, "DELETE FROM browser_site;" BROWSER_BEFORE_211
                       "INSERT INTO browser_site (host, block_ads, zoom) VALUES ('b.example', 0, 125);"
                       "PRAGMA user_version = 210;");
        db = shared_db_open_existing(path, &err);
        CHECK(db != NULL, "migrate 210: %s", err ? err : "?");
        free(err);
        err = NULL;
        if (db != NULL) {
            CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION
                  && query_i64(db, "SELECT block_ads * 1000 + zoom FROM browser_site WHERE host = 'b.example'") == 125
                  && query_i64(db, "SELECT camera + microphone + screen + popups FROM browser_site") == 0,
                  "migrated from 210: the row kept, every permission at the default");
            CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
                  "migrated from 210: the file checks clean");
        }
    }
    free(path);
    shared_db_findings_free(&f);
    shared_db_close(db);
}

/*
 * refuse_guard — a shared_db_restore guard that says the file is open.
 *
 * Inputs:
 *   path — unused.
 *   ctx  — an int counting the calls.
 *   err  — out: the reason.
 *
 * Output:
 *   1 (refuse).
 */
static int
refuse_guard(const char *path, void *ctx, char **err)
{
    (void)path;
    (*(int *)ctx)++;
    *err = strdup("open in Notes");
    return 1;
}

/*
 * allow_guard — a shared_db_restore guard that lets the restore go on.
 *
 * Inputs:
 *   path — the live file: must still be in place when asked.
 *   ctx  — an int counting the calls.
 *   err  — unused.
 *
 * Output:
 *   0 (allow).
 */
static int
allow_guard(const char *path, void *ctx, char **err)
{
    (void)err;
    CHECK(file_exists(path), "the live file is in place when the guard is asked");
    (*(int *)ctx)++;
    return 0;
}

/*
 * test_restore — shared_db_restore: refusals leave the live file as it
 * was (a guard that says no, the live file itself, a file that is not a
 * database); a restore puts the backup's data in place, carries the
 * backup settings over, keeps the replaced file (and its backup) and
 * leaves no temporary file; an older backup is restored and migrated by
 * the next open.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_restore(void)
{
    char *dir = tpath("rs");
    char *path = tpath("rs/live.db");
    char *bdir = tpath("rs/bk");
    mkdir(dir, 0700);
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "open");
    if (db == NULL) {
        free(bdir);
        free(path);
        free(dir);
        return;
    }
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, bdir, NULL);
    exec_db(db, "INSERT INTO tasks (title) VALUES ('old');");
    char *backup = NULL;
    CHECK(shared_db_backup(db, &backup, NULL) == 0 && backup != NULL, "backup");
    exec_db(db, "INSERT INTO tasks (title) VALUES ('new');");
    shared_settings_set(db, SHARED_SETTING_BACKUP_INTERVAL_MIN, "30", NULL);
    shared_settings_set(db, SHARED_SETTING_BACKUP_KEEP, "1", NULL);
    shared_settings_set(db, SHARED_SETTING_BACKUP_CLAIM_AT, "5", NULL);
    shared_db_close(db);
    if (backup == NULL) {
        free(bdir);
        free(path);
        free(dir);
        return;
    }

    /* Refusals: nothing moves.                                            */
    int calls = 0;
    char *err = NULL, *aside = NULL;
    CHECK(shared_db_restore(path, backup, refuse_guard, &calls, NULL, &aside,
                            &err) != 0
          && err != NULL && strstr(err, "open in Notes") != NULL,
          "a guard's no refuses: %s", err ? err : "(restored)");
    CHECK(calls == 1 && aside == NULL, "refused at the first question, nothing moved aside");
    free(err);
    err = NULL;
    CHECK(shared_db_restore(path, path, NULL, NULL, NULL, NULL, &err) != 0
          && err != NULL, "the live file is not its own backup");
    free(err);
    err = NULL;
    char *junk = tpath("rs/junk.db");
    FILE *f = fopen(junk, "w");
    if (f != NULL) {
        fputs("not a database", f);
        fclose(f);
    }
    CHECK(shared_db_restore(path, junk, NULL, NULL, NULL, NULL, &err) != 0
          && err != NULL, "a file that is not a database is refused");
    free(err);
    free(junk);
    CHECK(count_prefixed(dir, SHARED_DB_RESTORE_ASIDE_PREFIX) == 0,
          "no pre-restore folder after refusals");
    CHECK(count_prefixed(dir, ".live.db" SHARED_DB_CREATE_TMP_INFIX) == 0,
          "no temporary copy left after refusals");
    db = shared_db_open_existing(path, NULL);
    CHECK(db != NULL && query_i64(db, "SELECT COUNT(*) FROM tasks") == 2,
          "the live file is as it was");
    shared_db_close(db);

    /* The restore.                                                        */
    calls = 0;
    err = NULL;
    char *safety = NULL;
    CHECK(shared_db_restore(path, backup, allow_guard, &calls, &safety, &aside,
                            &err) == 0, "restore: %s", err ? err : "");
    free(err);
    CHECK(calls == 2, "the guard was asked first and before the move");
    CHECK(count_prefixed(dir, ".live.db" SHARED_DB_CREATE_TMP_INFIX) == 0,
          "no temporary copy left");
    db = shared_db_open_existing(path, NULL);
    CHECK(db != NULL, "the restored file opens");
    if (db != NULL) {
        CHECK(query_i64(db, "SELECT COUNT(*) FROM tasks") == 1,
              "the restored file holds the backup's data");
        CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_INTERVAL_MIN) == 30,
              "the live interval was carried over");
        CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_CLAIM_AT) == -1,
              "no claim in the restored file");
        CHECK(get_setting_int(db, SHARED_SETTING_BACKUP_LAST_AT) > 0,
              "the last backup is the safety copy's");
        shared_db_close(db);
    }
    CHECK(safety != NULL && file_exists(safety), "the replaced file was backed up");
    CHECK(file_exists(backup), "that did not push out the backup restored");
    if (safety != NULL) {
        shared_db *copy = shared_db_open_readonly(safety, NULL);
        CHECK(copy != NULL && query_i64(copy, "SELECT COUNT(*) FROM tasks") == 2,
              "the safety backup holds the replaced data");
        shared_db_close(copy);
    }
    CHECK(aside != NULL && count_prefixed(dir, SHARED_DB_RESTORE_ASIDE_PREFIX) == 1,
          "one pre-restore folder");
    if (aside != NULL) {
        char kept[1024];
        snprintf(kept, sizeof kept, "%s/live.db", aside);
        shared_db *old = shared_db_open_existing(kept, NULL);
        CHECK(old != NULL && query_i64(old, "SELECT COUNT(*) FROM tasks") == 2,
              "the replaced file is kept whole in %s", aside);
        shared_db_close(old);
    }
    free(safety);
    free(aside);
    aside = NULL;

    /* An older backup: restored as it is, migrated by the next open.      */
    char *v100 = make_v100("rs_old", V100_ROWS);
    if (v100 != NULL) {
        err = NULL;
        CHECK(shared_db_restore(path, v100, NULL, NULL, NULL, &aside, &err) == 0,
              "restore an older backup: %s", err ? err : "");
        free(err);
        db = shared_db_open_existing(path, NULL);
        CHECK(db != NULL && query_i64(db, "PRAGMA user_version")
                                == SHARED_DB_SCHEMA_VERSION,
              "the older backup was migrated on open");
        shared_db_close(db);
    }
    free(v100);
    free(aside);
    free(backup);
    free(bdir);
    free(path);
    free(dir);
}

/*
 * test_check — a clean file has no findings; each seeded violation is
 * reported with its kind; stamp, journal-mode and corruption findings.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_check(void)
{
    char *path = tpath("check.db");
    shared_db *db = shared_db_open(path, NULL);
    CHECK(db != NULL, "open");
    if (db == NULL) {
        free(path);
        return;
    }
    raw_exec(path,
        "PRAGMA foreign_keys = OFF;"
        "INSERT INTO tasks (id, parent_id, title, deleted) VALUES"
        " (1, NULL, 'top', 0),"
        " (2, 1, 'sub ok', 0),"
        " (3, 2, 'sub of sub', 0),"
        " (4, NULL, 'untagged', 0),"
        " (5, NULL, 'deleted, untagged', 1),"
        " (6, 999, 'no parent', 0);"
        "INSERT INTO tags (id, name) VALUES (1, 'A'), (2, 'unused');"
        "INSERT INTO task_tags (task_id, tag_id) VALUES (1, 1), (3, 1), (6, 1);"
        "INSERT INTO notes (id, created_at, updated_at) VALUES (1, 0, 0);"
        "INSERT INTO note_task (uid, task_id, note_id, ord) VALUES"
        " (1, 1, 1, 0),"
        " (2, 500, 1, 1),"
        " (7, 2, 77, 0);");
    shared_db_findings f;
    char *err = NULL;
    CHECK(shared_db_check(db, 0, &f, &err) == 0, "check ran: %s",
          err ? err : "");
    free(err);
    CHECK(count_kind(&f, SHARED_DB_FINDING_NOTE_TASK_TASK) == 1, "note_task→task");
    CHECK(count_kind(&f, SHARED_DB_FINDING_NOTE_TASK_NOTE) == 1, "note_task→note");
    CHECK(count_kind(&f, SHARED_DB_FINDING_UID_SEQ) == 1, "uid seq");
    CHECK(count_kind(&f, SHARED_DB_FINDING_SUBTASK_DEPTH) == 1, "depth");
    CHECK(count_kind(&f, SHARED_DB_FINDING_SUBTASK_PARENT) == 1, "parent");
    CHECK(count_kind(&f, SHARED_DB_FINDING_TAG_UNUSED) == 1, "unused tag");
    CHECK(count_kind(&f, SHARED_DB_FINDING_FOREIGN_KEY) >= 3, "foreign keys");
    CHECK(count_kind(&f, SHARED_DB_FINDING_INTEGRITY) == 0, "integrity ok");
    CHECK(count_kind(&f, SHARED_DB_FINDING_STAMP) == 0, "stamps ok");
    CHECK(count_kind(&f, SHARED_DB_FINDING_JOURNAL_MODE) == 0, "wal ok");

    /* The joined text: one line per finding, on the connection and on a
     * fresh read-only connection to the file.                            */
    char *detail = NULL;
    int ran = -1;
    CHECK(shared_db_check_summary(db, 0, &detail, NULL) == 1
          && detail != NULL, "summary reports findings");
    size_t lines = detail != NULL ? 1 : 0;
    for (const char *c = detail; c != NULL && *c != '\0'; c++) {
        lines += *c == '\n';
    }
    CHECK(lines == f.count, "one line per finding (%zu lines, %zu findings)",
          lines, f.count);
    free(detail);
    detail = NULL;
    CHECK(shared_db_check_file(path, 0, &ran, &detail, NULL) == 1 && ran == 1
          && detail != NULL, "check_file reports findings");
    free(detail);
    shared_db_findings_free(&f);
    char *clean = tpath("new.db");
    detail = NULL;
    CHECK(shared_db_check_file(clean, 1, &ran, &detail, NULL) == 0 && ran == 1
          && detail == NULL, "check_file on a clean file");
    free(clean);
    char *missing = tpath("missing.db");
    char *why = NULL;
    CHECK(shared_db_check_file(missing, 0, &ran, &detail, &why) == -1
          && ran == 0 && detail == NULL && why != NULL,
          "check_file on a missing file did not run");
    free(why);
    free(missing);

    raw_exec(path, "DELETE FROM action_uid_seq; PRAGMA user_version = 99;");
    CHECK(shared_db_check(db, 1, &f, NULL) == 0, "check ran");
    CHECK(count_kind(&f, SHARED_DB_FINDING_UID_SEQ) == 1, "missing seq row");
    CHECK(count_kind(&f, SHARED_DB_FINDING_STAMP) == 1, "stamp finding");
    shared_db_findings_free(&f);
    char stamp[64];
    snprintf(stamp, sizeof stamp, "PRAGMA user_version = %d;",
             SHARED_DB_SCHEMA_VERSION);
    raw_exec(path, stamp);

    /* A backup is in rollback-journal mode by design: a read-only check
     * does not report it.                                                 */
    exec_db(db, "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1"
                " FROM n WHERE i < 3000)"
                " INSERT INTO sync_state (key, value)"
                " SELECT 'k' || i, hex(randomblob(40)) FROM n;");
    shared_settings_set(db, SHARED_SETTING_BACKUP_DIR, test_dir, NULL);
    char *copy = NULL;
    CHECK(shared_db_backup(db, &copy, NULL) == 0 && copy != NULL, "backup");
    shared_db_close(db);
    if (copy != NULL) {
        shared_db *ro = shared_db_open_readonly(copy, NULL);
        CHECK(ro != NULL, "open backup read-only");
        if (ro != NULL) {
            CHECK(shared_db_check(ro, 0, &f, NULL) == 0, "check ran");
            CHECK(count_kind(&f, SHARED_DB_FINDING_JOURNAL_MODE) == 0,
                  "no journal mode finding on a read-only backup");
            shared_db_findings_free(&f);
        }
        shared_db_close(ro);

        CHECK(corrupt_middle(copy) == 0, "corrupt the copy");
        ro = shared_db_open_readonly(copy, NULL);
        CHECK(ro != NULL, "open corrupted copy");
        if (ro != NULL) {
            CHECK(shared_db_check(ro, 1, &f, NULL) == 0, "check ran");
            CHECK(count_kind(&f, SHARED_DB_FINDING_INTEGRITY) >= 1,
                  "integrity finding");
            shared_db_findings_free(&f);
        }
        shared_db_close(ro);
    }
    free(copy);
    free(path);
}

/*
 * stress_child — one writer process: open (possibly creating the file at
 * the same moment as its siblings), then STRESS_TXNS write transactions,
 * each adding list 1 if missing, inserting a task and incrementing a
 * shared counter.
 *
 * Inputs:
 *   path — database file.
 *   id   — this writer's number.
 *
 * Output:
 *   the number of failures (0 = all transactions committed).
 */
static int
stress_child(const char *path, int id)
{
    char *err = NULL;
    shared_db *db = shared_db_open(path, &err);
    if (db == NULL) {
        fprintf(stderr, "writer %d: open: %s\n", id, err ? err : "?");
        free(err);
        return 1;
    }
    int fails = 0;
    for (int i = 0; i < STRESS_TXNS; i++) {
        err = NULL;
        int64_t n = 0;
        char value[32];
        sqlite3_stmt *st = NULL;
        int ok = shared_db_begin(db, &err) == 0;
        ok = ok && sqlite3_prepare_v2(shared_db_handle(db),
                    "INSERT INTO tasks (title) VALUES (?)",
                    -1, &st, NULL) == SQLITE_OK;
        if (ok) {
            char title[32];
            snprintf(title, sizeof title, "w%d-%d", id, i);
            sqlite3_bind_text(st, 1, title, -1, SQLITE_TRANSIENT);
            ok = sqlite3_step(st) == SQLITE_DONE;
        }
        sqlite3_finalize(st);
        /* Every live task carries a tag (made by the first writer): the
         * new task is the newest, inside this write transaction.         */
        ok = ok && sqlite3_exec(shared_db_handle(db),
                    "INSERT OR IGNORE INTO tags (name) VALUES ('S');"
                    "INSERT INTO task_tags (task_id, tag_id)"
                    " SELECT (SELECT MAX(id) FROM tasks), id FROM tags"
                    " WHERE name = 'S'",
                    NULL, NULL, NULL) == SQLITE_OK;
        ok = ok && shared_settings_get_int(db, "counter", 0, &n, &err) == 0;
        snprintf(value, sizeof value, "%lld", (long long)(n + 1));
        ok = ok && shared_settings_set(db, "counter", value, &err) == 0;
        ok = ok && shared_db_commit(db, &err) == 0;
        if (!ok) {
            fprintf(stderr, "writer %d txn %d: %s\n", id, i,
                    err ? err : sqlite3_errmsg(shared_db_handle(db)));
            shared_db_rollback(db);
            fails++;
        }
        free(err);
    }
    shared_db_close(db);
    return fails;
}

/*
 * test_stress — STRESS_PROCS processes create the same new file at once
 * and then write concurrently: no SQLITE_BUSY surfaces, every transaction
 * lands, the counter is exact, and the file checks clean.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_stress(void)
{
    char *path = tpath("stress.db");
    int gate[2];
    CHECK(pipe(gate) == 0, "pipe");
    pid_t pids[STRESS_PROCS];
    fflush(NULL);
    for (int p = 0; p < STRESS_PROCS; p++) {
        pids[p] = fork();
        if (pids[p] == 0) {
            char c;
            close(gate[1]);
            /* Wait until the parent opens the gate: all start together.  */
            while (read(gate[0], &c, 1) > 0) {
            }
            int fails = stress_child(path, p);
            _exit(fails > 255 ? 255 : fails);
        }
    }
    close(gate[0]);
    /* Opening the gate starts every writer at once, so the file is also
     * CREATED concurrently; the parent opens it alongside them.          */
    close(gate[1]);
    char *err = NULL;
    shared_db *db = shared_db_open(path, &err);
    CHECK(db != NULL, "parent open during the stress: %s", err ? err : "");
    free(err);
    int total_fails = 0;
    for (int p = 0; p < STRESS_PROCS; p++) {
        int status = 0;
        if (pids[p] > 0 && waitpid(pids[p], &status, 0) == pids[p]
            && WIFEXITED(status)) {
            total_fails += WEXITSTATUS(status);
        } else {
            total_fails += 1000;
        }
    }
    CHECK(total_fails == 0, "stress: %d failed transactions", total_fails);
    if (db != NULL) {
        int64_t want = (int64_t)STRESS_PROCS * STRESS_TXNS;
        int64_t tasks = query_i64(db, "SELECT COUNT(*) FROM tasks");
        int64_t counter = 0;
        shared_settings_get_int(db, "counter", 0, &counter, NULL);
        CHECK(tasks == want, "stress: %lld tasks, want %lld",
              (long long)tasks, (long long)want);
        CHECK(counter == want, "stress: counter %lld, want %lld",
              (long long)counter, (long long)want);
        shared_db_findings f;
        CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0,
              "stress: file checks clean");
        print_findings(&f);
        shared_db_findings_free(&f);
        printf("stress: %d processes x %d transactions, %lld rows\n",
               STRESS_PROCS, STRESS_TXNS, (long long)tasks);
    }
    shared_db_close(db);
    free(path);
}

/*
 * test_migrated_behind — a file another program brings to a newer schema
 * while it is open: this connection stops writing and goes on reading.
 * A read that fails is told apart from the end of the rows.
 *
 * Inputs:  none.
 * Output:  none (failures are counted).
 */
static void
test_migrated_behind(void)
{
    char *path = tpath("behind.db");
    shared_db *a = shared_db_open(path, NULL);
    shared_db *b = shared_db_open(path, NULL);
    shared_db *c = shared_db_open(path, NULL);
    CHECK(a != NULL && b != NULL && c != NULL, "open three times");
    CHECK(write_setting(a, "k", "1") == 0, "writes before the migration");

    char bump[64];
    snprintf(bump, sizeof bump, "PRAGMA user_version = %d", SHARED_DB_SCHEMA_VERSION + 1);
    CHECK(sqlite3_exec(shared_db_handle(b), bump, NULL, NULL, NULL) == SQLITE_OK, "migrated by another");

    char *err = NULL;
    CHECK(shared_db_begin(a, &err) == -1 && err != NULL && strstr(err, "reopen") != NULL,
          "no transaction starts");
    free(err);
    CHECK(sqlite3_get_autocommit(shared_db_handle(a)), "and none is left open");
    CHECK(shared_db_changed(c) == 1
          && sqlite3_exec(shared_db_handle(c), "DELETE FROM shared_settings", NULL, NULL, NULL) != SQLITE_OK,
          "seen by a poll, a single write is refused too");
    char *value = NULL;
    CHECK(shared_settings_get(c, "k", &value, NULL) == 1 && value != NULL && strcmp(value, "1") == 0,
          "reading goes on");
    free(value);

    sqlite3_stmt *st = NULL;
    int failed = 0;
    sqlite3_prepare_v2(shared_db_handle(c), "SELECT 1 UNION ALL SELECT abs(-9223372036854775807 - 1)",
                       -1, &st, NULL);
    CHECK(shared_db_next_row(st, &failed) == 1 && !failed, "a row, then");
    CHECK(shared_db_next_row(st, &failed) == 0 && failed, "a failed read says so");
    sqlite3_finalize(st);
    failed = 0;
    sqlite3_prepare_v2(shared_db_handle(c), "SELECT 1 WHERE 0", -1, &st, NULL);
    CHECK(shared_db_next_row(st, &failed) == 0 && !failed, "the end of the rows does not");
    sqlite3_finalize(st);
    shared_db_close(a);
    shared_db_close(b);
    shared_db_close(c);
    free(path);
}

/*
 * test_tags — the tags both apps share (shared_tags.h) and the joined
 * transactions under them (shared_query.h).
 */
static void
test_tags(void)
{
    char *err  = NULL;
    char *path = NULL;
    asprintf(&path, "%s/tags.db", test_dir);
    shared_db *db = shared_db_open(path, &err);
    CHECK(db != NULL, "open: %s", err ? err : "?");
    free(path);
    if (db == NULL) {
        free(err);
        return;
    }
    CHECK(shared_db_run(db, "INSERT INTO tags (name) VALUES ('work'), ('Acme')"), "two tags");

    sqlite3_stmt *st    = shared_tags_query(db, SHARED_TAGS_OF_TASKS, SHARED_TAGS_ALL);
    shared_tag   *first = shared_tag_next(st);
    shared_tag   *next  = shared_tag_next(st);
    CHECK(first != NULL && strcmp(first->name, "Acme") == 0 && first->emoji[0] == '\0', "in order of name");
    CHECK(next != NULL && strcmp(next->name, "work") == 0 && shared_tag_next(st) == NULL, "and no more");
    sqlite3_finalize(st);
    shared_tag_free(first);
    shared_tag_free(next);
    st = shared_tags_query(db, SHARED_TAGS_OF_NOTES, SHARED_TAGS_CARRIED);
    CHECK(st != NULL && shared_tag_next(st) == NULL, "no note carries one");
    sqlite3_finalize(st);

    shared_tag *work = shared_tag_find(db, SHARED_TAGS_OF_NOTES, "  WORK\n");
    CHECK(work != NULL, "found in any case, trimmed");
    CHECK(shared_tag_find(db, SHARED_TAGS_OF_NOTES, "wor") == NULL, "not by a part");
    if (work != NULL) {
        CHECK(shared_tag_set_emoji(db, work->id, " * "), "emoji written");
        CHECK(shared_tag_set_favorite(db, SHARED_TAGS_OF_NOTES, work->id, true), "favorite written");
        shared_tag *notes = shared_tag_get(db, SHARED_TAGS_OF_NOTES, work->id);
        shared_tag *tasks = shared_tag_get(db, SHARED_TAGS_OF_TASKS, work->id);
        CHECK(notes != NULL && notes->favorite && strcmp(notes->emoji, "*") == 0, "a favorite in Notes");
        CHECK(tasks != NULL && !tasks->favorite && strcmp(tasks->emoji, "*") == 0, "not in Tasks");
        shared_tag_free(notes);
        shared_tag_free(tasks);

        bool outer = false, inner = true;
        CHECK(shared_db_join(db, &outer) && outer, "the first join begins");
        CHECK(shared_db_join(db, &inner) && !inner, "the second joins it");
        CHECK(shared_tag_set_emoji(db, work->id, "x"), "a write inside");
        CHECK(!shared_db_leave(db, inner, false), "the inner failure is reported");
        CHECK(!shared_db_leave(db, outer, false), "and the owner rolls back");
        tasks = shared_tag_get(db, SHARED_TAGS_OF_TASKS, work->id);
        CHECK(tasks != NULL && strcmp(tasks->emoji, "*") == 0, "nothing of it stays");
        shared_tag_free(tasks);
    }
    shared_tag_free(work);
    shared_db_close(db);
}

/*
 * config_text — the settings file's text, in a static buffer.
 *
 * Inputs:
 *   path — the file
 *
 * Output:
 *   its text, "" when there is none.
 */
static const char *
config_text(const char *path)
{
    static char text[1024];
    FILE  *file = fopen(path, "r");
    size_t len  = file != NULL ? fread(text, 1, sizeof text - 1, file) : 0;
    text[len] = '\0';
    if (file != NULL) {
        fclose(file);
    }
    return text;
}

/*
 * test_config — the settings file (shared_config.h): GKeyFile's escapes,
 * what a save leaves alone, holding, and a file that is not one.
 */
static void
test_config(void)
{
    char *path = NULL;
    asprintf(&path, "%s/app.ini", test_dir);
    shared_config *config = shared_config_open(path, "app");
    CHECK(shared_config_problem(config) == NULL, "a missing file is no problem");
    CHECK(shared_config_get(config, "a") == NULL, "and sets nothing");
    shared_config_set(config, "a", NULL);
    CHECK(access(path, F_OK) != 0, "removing nothing saves nothing");
    shared_config_set(config, "a", " \t x\ty\\z\nw");
    CHECK(strcmp(config_text(path), "[app]\na=\\s\\t\\sx\ty\\\\z\\nw\n") == 0, "escaped as GKeyFile: %s",
          config_text(path));
    shared_config_close(config);

    FILE *file = fopen(path, "w");
    fputs("# mine\n[other]\na=1\n\n[app]\nb = two\\sx \nb=3\n\n[last]\nz=9", file);
    fclose(file);
    config = shared_config_open(path, "app");
    char *b = shared_config_get(config, "b");
    CHECK(b != NULL && strcmp(b, "3") == 0 && shared_config_get(config, "a") == NULL, "own group, last one wins");
    free(b);
    shared_config_hold(config);
    shared_config_set(config, "b", NULL);
    shared_config_set(config, "c", "new");
    CHECK(strstr(config_text(path), "new") == NULL, "held");
    shared_config_release(config);
    CHECK(strcmp(config_text(path), "# mine\n[other]\na=1\n\n[app]\nc=new\n\n[last]\nz=9\n") == 0,
          "saved whole, the rest kept: %s", config_text(path));
    shared_config_close(config);

    file = fopen(path, "w");
    fputs("[app]\na=1\nnonsense\n", file);
    fclose(file);
    config = shared_config_open(path, "app");
    CHECK(shared_config_problem(config) != NULL && strstr(shared_config_problem(config), "line 3") != NULL,
          "a bad line is named");
    CHECK(shared_config_get(config, "a") == NULL && access(path, F_OK) != 0, "moved aside, nothing set");
    shared_config_close(config);
    free(path);
}

/*
 * test_attachments_moved — links to a moved item and to what is inside it
 * follow; those to its neighbours of a like name do not.
 */
static void
test_attachments_moved(void)
{
    char *path = tpath("attachments.db");
    shared_db *db = shared_db_open(path, NULL);
    free(path);
    CHECK(db != NULL, "create attachments.db");
    if (db == NULL) {
        return;
    }
    exec_db(db, "INSERT INTO tasks (id, title) VALUES (1, 't');"
                "INSERT INTO attachments (task_id, path) VALUES"
                " (1, '/a/caf\xc3\xa9_x'), (1, '/a/caf\xc3\xa9_x/in/f'),"
                " (1, '/a/caf\xc3\xa9_xy'), (1, '/a/caf\xc3\xa9-x/f'), (1, '/A/CAF\xc3\xa9_X/f');");
    CHECK(shared_attachments_moved(db, "/a/caf\xc3\xa9_x", "/b") == 2, "two links follow");
    CHECK(query_i64(db, "SELECT COUNT(*) FROM attachments WHERE path IN ('/b', '/b/in/f')") == 2,
          "the item's and the one inside it");
    CHECK(shared_attachments_moved(db, "/nothing", "/c") == 0, "none follows an item without links");
    shared_db_close(db);
}

/*
 * test_pomodoros — logged on a task, added up with its subtasks', gone with
 * it; and schema 212 gives a file at 211 the table, keeping its tasks.
 */
static void
test_pomodoros(void)
{
    char *path = tpath("pomodoros.db"), *err = NULL;
    shared_db *db = shared_db_open(path, NULL);
    shared_db_findings f = { 0 };
    int64_t seconds = -1;

    CHECK(db != NULL, "create pomodoros.db");
    if (db != NULL) {
        exec_db(db, "INSERT INTO tasks (id, title) VALUES (1, 't'), (3, 'other');"
                    "INSERT INTO tasks (id, title, parent_id) VALUES (2, 's', 1);");
        CHECK(shared_pomodoro_total(db, 1, &seconds) == 0 && seconds == 0, "none yet");
        int64_t before = rev_of(db, SHARED_DB_REV_TASKS);
        CHECK(shared_pomodoro_add(db, 1, 1000, 1500) && shared_pomodoro_add(db, 2, 2000, 1500)
              && shared_pomodoro_add(db, 3, 3000, 1500), "three are logged");
        CHECK(rev_of(db, SHARED_DB_REV_TASKS) > before, "which raises the tasks revision");
        CHECK(shared_pomodoro_total(db, 1, &seconds) == 2 && seconds == 3000, "a task's, with its subtask's");
        CHECK(shared_pomodoro_total(db, 2, &seconds) == 1 && seconds == 1500, "the subtask's alone");
        CHECK(!shared_pomodoro_add(db, 99, 1, 1500), "none on a task that is not there");
        CHECK(!shared_pomodoro_add(db, 1, 1, 0), "none without work");
        exec_db(db, "DELETE FROM tasks WHERE id = 3");
        CHECK(query_i64(db, "SELECT COUNT(*) FROM task_pomodoro") == 2, "they go with their task");
        shared_db_close(db);

        raw_exec(path, TASKS_BEFORE_212 "PRAGMA user_version = 211;");
        db = shared_db_open_existing(path, &err);
        CHECK(db != NULL, "migrate 211: %s", err ? err : "?");
        free(err);
    }
    if (db != NULL) {
        CHECK(query_i64(db, "PRAGMA user_version") == SHARED_DB_SCHEMA_VERSION
              && query_i64(db, "SELECT COUNT(*) FROM tasks") == 2, "migrated from 211: the tasks kept");
        CHECK(shared_pomodoro_add(db, 1, 1000, 1500) && shared_pomodoro_total(db, 1, &seconds) == 1,
              "migrated from 211: a pomodoro can be logged");
        CHECK(query_i64(db, "SELECT COUNT(*) FROM sqlite_master WHERE name LIKE 'change_rev_task_pomodoro_%'"
                            " OR name = 'idx_task_pomodoro_task'") == 4,
              "migrated from 211: the triggers and the index are there");
        CHECK(shared_db_check(db, 1, &f, NULL) == 0 && f.count == 0, "migrated from 211: the file checks clean");
    }
    free(path);
    shared_db_findings_free(&f);
    shared_db_close(db);
}

/*
 * main — run every test against $SHARED_DB_TEST_DIR.
 *
 * Inputs:  none (environment: SHARED_DB_TEST_DIR, a dev/test directory).
 * Output:  0 when all checks passed, 1 when any failed, 2 on bad setup.
 */
int
main(void)
{
    test_dir = getenv("SHARED_DB_TEST_DIR");
    if (test_dir == NULL || test_dir[0] != '/'
        || strstr(test_dir, "/dev/test") == NULL) {
        fprintf(stderr, "SHARED_DB_TEST_DIR must be an absolute dev/test "
                "directory (run the tests with `make test`)\n");
        return 2;
    }
    const char *env = getenv(SHARED_DB_ENV_VAR);
    if (env == NULL || strstr(env, "/dev/test") == NULL) {
        fprintf(stderr, "%s must point into dev/test (run `make test`)\n",
                SHARED_DB_ENV_VAR);
        return 2;
    }
    test_open_new();
    test_reopen_writes_nothing();
    test_open_existing();
    test_create();
    test_change_rev();
    test_shared_tags();
    test_migrate();
    test_migrate_200();
    test_migrate_201();
    test_note_file();
    test_calendar_tables();
    test_recurring();
    test_browser_tables();
    test_refusals();
    test_paths();
    test_location();
    test_data_version();
    test_poll();
    test_migrated_behind();
    test_backup();
    test_backup_crash();
    test_backup_policy();
    test_restore();
    test_check();
    test_tags();
    test_config();
    test_attachments_moved();
    test_pomodoros();
    test_stress();
    if (failures != 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    printf("all shared_db tests passed\n");
    return 0;
}
