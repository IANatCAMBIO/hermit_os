/*
 * store.c — see store.h.  Every write is one short BEGIN IMMEDIATE … COMMIT
 * through the shared module (shared_db_begin / shared_db_commit), so a
 * failure never leaves the connection inside a transaction.
 */

#include "browser_paths.h"
#include "store.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

/* A prepared statement kept for reuse (prepare, release).                   */
typedef struct {
    char         *sql;
    sqlite3_stmt *st;
    int           busy;    /* handed out and not yet released               */
} cached_stmt;

/* How many statements are kept prepared: more than the module has distinct
 * SQL texts, so a steady state never re-prepares.                          */
#define STMT_CACHE 48

/* One history URL for the address bar's completion, with where its
 * comparable parts start (completion_load).                                 */
typedef struct {
    char   *url;
    size_t  after_scheme;  /* past "://", 0 when there is none              */
    size_t  after_www;     /* past a "www." that follows the scheme          */
    int64_t visits;        /* what the list is sorted by, the latest visited first among equals */
} completion_entry;

struct browser_store {
    shared_db        *db;
    int64_t           rev;        /* the browser revision last seen           */
    int               batch;      /* inside browser_store_batch_begin: writes share its transaction */
    cached_stmt       stmts[STMT_CACHE];
    size_t            next_stmt;  /* the slot the next eviction looks at first */
    completion_entry *completions;       /* history URLs, most visited first  */
    size_t            completion_count;
    size_t            completion_cap;
    int64_t           completion_rev;    /* the browser revision they are of  */
    int               completion_loaded;
};

/*
 * dup_text — a malloc'd copy of a column's text ('' for NULL).
 *
 * Inputs:
 *   st  — the statement
 *   col — the column
 *
 * Output:
 *   the copy, or NULL on allocation failure.
 */
static char *
dup_text(sqlite3_stmt *st, int col)
{
    const unsigned char *text = sqlite3_column_text(st, col);
    return strdup(text != NULL ? (const char *)text : "");
}

/*
 * prepare — a statement ready to bind: the one kept from its last use when
 * the same SQL ran before (preparing costs more than most of these
 * statements take to run), else freshly prepared and kept.  Every
 * statement goes back through release; a statement whose text is in use
 * already (a query inside another's loop) is prepared again.
 *
 * Inputs:
 *   s   — the store
 *   sql — the statement
 *   st  — out: the statement, bindings clear
 *   err — optional error out-param
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
prepare(browser_store *s, const char *sql, sqlite3_stmt **st, char **err)
{
    for (size_t i = 0; i < STMT_CACHE; i++) {
        cached_stmt *c = &s->stmts[i];
        if (c->st != NULL && !c->busy && strcmp(c->sql, sql) == 0) {
            c->busy = 1;
            *st = c->st;
            return 0;
        }
    }
    sqlite3 *sq = shared_db_handle(s->db);
    if (sqlite3_prepare_v2(sq, sql, -1, st, NULL) != SQLITE_OK) {
        return browser_set_error(err, "%s (in: %.60s)", sqlite3_errmsg(sq), sql);
    }
    /* Keep it in an idle slot, the one least recently filled first. */
    for (size_t tries = 0; tries < STMT_CACHE; tries++) {
        cached_stmt *c = &s->stmts[s->next_stmt];
        s->next_stmt = (s->next_stmt + 1) % STMT_CACHE;
        if (c->busy) {
            continue;
        }
        char *copy = strdup(sql);
        if (copy == NULL) {
            break;
        }
        sqlite3_finalize(c->st);
        free(c->sql);
        c->sql  = copy;
        c->st   = *st;
        c->busy = 1;
        break;
    }
    return 0;
}

/*
 * release — done with a statement from prepare: its row and bindings are
 * dropped (a stepped statement holds the database's read snapshot until
 * it is reset) and it is kept for next time; one that is not kept is
 * finalized.
 *
 * Inputs:
 *   s  — the store
 *   st — the statement
 */
static void
release(browser_store *s, sqlite3_stmt *st)
{
    sqlite3_reset(st);
    sqlite3_clear_bindings(st);
    for (size_t i = 0; i < STMT_CACHE; i++) {
        if (s->stmts[i].st == st) {
            s->stmts[i].busy = 0;
            return;
        }
    }
    sqlite3_finalize(st);
}

/*
 * adopt_rev — my own commit moved the browser revision: remember it, so
 * the poll stays quiet.
 *
 * Inputs:
 *   s — the store
 */
static void
adopt_rev(browser_store *s)
{
    int64_t rev = 0;
    if (shared_db_rev(s->db, SHARED_DB_REV_BROWSER, &rev, NULL) == 0) {
        s->rev = rev;
    }
}

/*
 * step_write — run a bound write statement inside one write transaction
 * (or the open batch) and release it.
 *
 * Inputs:
 *   s      — the store
 *   st     — the statement, bound; released here either way
 *   rowid  — optional out: last_insert_rowid after the statement
 *   err    — optional error out-param
 *
 * Output:
 *   0 when committed, -1 on failure (rolled back).
 */
static int
step_write(browser_store *s, sqlite3_stmt *st, int64_t *rowid, char **err)
{
    if (!s->batch && shared_db_begin(s->db, err) != 0) {
        release(s, st);
        return -1;
    }
    int rc = sqlite3_step(st);
    if (rc != SQLITE_DONE && rc != SQLITE_ROW) {
        browser_set_error(err, "%s", sqlite3_errmsg(shared_db_handle(s->db)));
        release(s, st);
        if (!s->batch) {
            shared_db_rollback(s->db);
        }
        return -1;
    }
    release(s, st);
    if (rowid != NULL) {
        *rowid = sqlite3_last_insert_rowid(shared_db_handle(s->db));
    }
    if (s->batch) {
        return 0;                      /* browser_store_batch_end commits */
    }
    if (shared_db_commit(s->db, err) != 0) {
        return -1;
    }
    adopt_rev(s);
    return 0;
}

/*
 * bind_params — bind text then integer values to a statement, in order.
 * A folder id is bound as the number (0 for the top level): the SQL says
 * NULLIF(?n, 0) where the column holds NULL for the top level.
 *
 * Inputs:
 *   st      — the statement
 *   texts   — text parameters, NULL-terminated array (may be empty)
 *   ints    — integer parameters
 *   n_ints  — how many
 */
static void
bind_params(sqlite3_stmt *st, const char *const *texts, const int64_t *ints, size_t n_ints)
{
    int idx = 1;
    for (size_t i = 0; texts[i] != NULL; i++) {
        sqlite3_bind_text(st, idx++, texts[i], -1, SQLITE_TRANSIENT);
    }
    for (size_t i = 0; i < n_ints; i++) {
        sqlite3_bind_int64(st, idx++, ints[i]);
    }
}

/*
 * run_write — bind values to a statement (bind_params) and run it
 * (step_write).
 *
 * Inputs:
 *   s       — the store
 *   sql     — the statement
 *   texts   — text parameters, NULL-terminated array (may be empty)
 *   ints    — integer parameters
 *   n_ints  — how many
 *   rowid   — optional out: last_insert_rowid after the statement
 *   err     — optional error out-param
 *
 * Output:
 *   0 when committed, -1 on failure (rolled back).
 */
static int
run_write(browser_store *s, const char *sql, const char *const *texts,
          const int64_t *ints, size_t n_ints, int64_t *rowid, char **err)
{
    sqlite3_stmt *st = NULL;
    if (prepare(s, sql, &st, err) != 0) {
        return -1;
    }
    bind_params(st, texts, ints, n_ints);
    return step_write(s, st, rowid, err);
}

/*
 * query_one — bind values to a SELECT that yields at most one row
 * (bind_params) and read its first column.
 *
 * Inputs:
 *   s       — the store
 *   sql     — the statement
 *   texts   — text parameters, NULL-terminated array (may be empty)
 *   ints    — integer parameters
 *   n_ints  — how many
 *   value   — out: the first column, when there is a row
 *   err     — optional error out-param
 *
 * Output:
 *   1 with value set, 0 when there is no row, -1 on failure.
 */
static int
query_one(browser_store *s, const char *sql, const char *const *texts,
          const int64_t *ints, size_t n_ints, int64_t *value, char **err)
{
    sqlite3_stmt *st = NULL;
    if (prepare(s, sql, &st, err) != 0) {
        return -1;
    }
    bind_params(st, texts, ints, n_ints);
    int rc  = sqlite3_step(st);
    int out = rc == SQLITE_ROW ? 1 : rc == SQLITE_DONE ? 0 : -1;
    if (out == 1) {
        *value = sqlite3_column_int64(st, 0);
    } else if (out < 0) {
        browser_set_error(err, "%s", sqlite3_errmsg(shared_db_handle(s->db)));
    }
    release(s, st);
    return out;
}

/*
 * browser_store_batch_begin — see store.h.
 */
int
browser_store_batch_begin(browser_store *s, char **err)
{
    if (s->batch) {
        return browser_set_error(err, "a batch is already open");
    }
    if (shared_db_begin(s->db, err) != 0) {
        return -1;
    }
    s->batch = 1;
    return 0;
}

/*
 * browser_store_batch_end — see store.h.
 */
int
browser_store_batch_end(browser_store *s, int commit, char **err)
{
    if (!s->batch) {
        return browser_set_error(err, "no batch is open");
    }
    s->batch = 0;
    if (!commit) {
        shared_db_rollback(s->db);
        return 0;
    }
    if (shared_db_commit(s->db, err) != 0) {
        return -1;
    }
    adopt_rev(s);
    return 0;
}

/*
 * like_pattern — "%text%" with LIKE's wildcards escaped, for a search.
 *
 * Inputs:
 *   text — the search text
 *
 * Output:
 *   malloc'd pattern, or NULL on allocation failure.
 */
static char *
like_pattern(const char *text)
{
    size_t n   = strlen(text);
    char  *out = malloc(2 * n + 3);
    if (out == NULL) {
        return NULL;
    }
    char *p = out;
    *p++ = '%';
    for (size_t i = 0; i < n; i++) {
        if (text[i] == '%' || text[i] == '_' || text[i] == '\\') {
            *p++ = '\\';
        }
        *p++ = text[i];
    }
    *p++ = '%';
    *p   = '\0';
    return out;
}

/* ── The store ──────────────────────────────────────────────────────────── */

/* browser_store_open — see store.h.                                         */
browser_store *
browser_store_open(int create, char **err)
{
    char *path = shared_db_path(err);
    if (path == NULL) {
        return NULL;
    }
    shared_db *db = create ? shared_db_open(path, err) : shared_db_open_existing(path, err);
    free(path);
    if (db == NULL) {
        return NULL;
    }
    browser_store *s = calloc(1, sizeof *s);
    if (s == NULL) {
        shared_db_close(db);
        browser_set_error(err, "out of memory");
        return NULL;
    }
    s->db = db;
    /* The one folder the bookmarks bar shows is always there to file into,
     * also in a database just migrated or one it was deleted from. */
    int64_t toolbar = 0;
    if (browser_store_folder_find(s, BROWSER_BOOKMARKS_TOOLBAR, 0, &toolbar, err) < 0
        || (toolbar == 0 && browser_store_folder_add(s, BROWSER_BOOKMARKS_TOOLBAR, 0, time(NULL), err) < 0)) {
        shared_db_close(db);
        free(s);
        return NULL;
    }
    shared_db_changed(db);                       /* take the opening snapshot */
    if (shared_db_rev(db, SHARED_DB_REV_BROWSER, &s->rev, NULL) != 0) {
        s->rev = -1;                             /* then the first poll refreshes */
    }
    return s;
}

/*
 * completion_free — drop the completion cache (completion_load).
 *
 * Inputs:
 *   s — the store
 */
static void
completion_free(browser_store *s)
{
    for (size_t i = 0; i < s->completion_count; i++) {
        free(s->completions[i].url);
    }
    free(s->completions);
    s->completions       = NULL;
    s->completion_count  = 0;
    s->completion_cap    = 0;
    s->completion_loaded = 0;
}

/* browser_store_close — see store.h.                                        */
void
browser_store_close(browser_store *s)
{
    if (s == NULL) {
        return;
    }
    for (size_t i = 0; i < STMT_CACHE; i++) {
        sqlite3_finalize(s->stmts[i].st);
        free(s->stmts[i].sql);
    }
    completion_free(s);
    shared_db_close(s->db);
    free(s);
}

/* browser_store_db — see store.h.                                           */
shared_db *
browser_store_db(browser_store *s)
{
    return s->db;
}

/* browser_store_changed — see store.h.                                      */
int
browser_store_changed(browser_store *s)
{
    int moved = shared_db_changed(s->db);
    if (moved < 0) {
        return -1;
    }
    int64_t rev = 0;
    if (shared_db_rev(s->db, SHARED_DB_REV_BROWSER, &rev, NULL) != 0) {
        return -1;
    }
    int changed = rev != s->rev;
    s->rev = rev;
    return changed;
}

/* ── Bookmarks ──────────────────────────────────────────────────────────── */

/* The columns every bookmark query reads, in browser_bookmark order.      */
#define BOOKMARK_COLUMNS "id, title, url, COALESCE(parent_id, 0), position, created_at"

/* The tree, parents before contents: a recursive walk from the top level,
 * each folder's rows in position order, folders descended as they come.  */
#define BOOKMARK_TREE \
    "WITH RECURSIVE tree(id, title, url, parent_id, position, created_at, sort) AS (" \
    "  SELECT id, title, url, parent_id, position, created_at," \
    "         printf('%08d%012d', position, id)" \
    "  FROM browser_bookmark WHERE parent_id IS NULL" \
    "  UNION ALL" \
    "  SELECT b.id, b.title, b.url, b.parent_id, b.position, b.created_at," \
    "         t.sort || printf('%08d%012d', b.position, b.id)" \
    "  FROM browser_bookmark b JOIN tree t ON b.parent_id = t.id)" \
    " SELECT " BOOKMARK_COLUMNS " FROM tree"

/*
 * is_folder — is an id a folder (or the top level)?
 *
 * Inputs:
 *   s   — the store
 *   id  — the row, 0 for the top level
 *   err — optional error out-param
 *
 * Output:
 *   1, 0 for a bookmark or an unknown id, -1 on error.
 */
static int
is_folder(browser_store *s, int64_t id, char **err)
{
    if (id == 0) {
        return 1;
    }
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { id };
    int64_t folder = 0;
    int rc = query_one(s, "SELECT url = '' FROM browser_bookmark WHERE id = ?1", texts, ints, 1, &folder, err);
    return rc == 1 ? (int)folder : rc;
}

/*
 * require_folder — the error for a parent that is not a folder.
 *
 * Inputs:
 *   s      — the store
 *   parent — the id
 *   err    — optional error out-param
 *
 * Output:
 *   0 when it is a folder, -1 otherwise (err set).
 */
static int
require_folder(browser_store *s, int64_t parent, char **err)
{
    int folder = is_folder(s, parent, err);
    if (folder < 0) {
        return -1;
    }
    return folder ? 0 : browser_set_error(err, "not a folder: %lld", (long long)parent);
}

/* browser_store_bookmarks — see store.h.                                    */
int
browser_store_bookmarks(browser_store *s, const char *search, browser_bookmark_list *out, char **err)
{
    out->items = NULL;
    out->count = 0;
    const char *sql = search != NULL && search[0] != '\0'
        ? BOOKMARK_TREE " WHERE title LIKE ?1 ESCAPE '\\' OR url LIKE ?1 ESCAPE '\\' ORDER BY sort"
        : BOOKMARK_TREE " ORDER BY sort";
    sqlite3_stmt *st = NULL;
    if (prepare(s, sql, &st, err) != 0) {
        return -1;
    }
    char *pattern = NULL;
    if (search != NULL && search[0] != '\0') {
        pattern = like_pattern(search);
        sqlite3_bind_text(st, 1, pattern != NULL ? pattern : "%", -1, SQLITE_TRANSIENT);
    }
    size_t cap = 0;
    int    rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        if (browser_grow((void **)&out->items, &cap, out->count, sizeof *out->items) != 0) {
            rc = SQLITE_NOMEM;
            break;
        }
        browser_bookmark *b = &out->items[out->count++];
        b->id         = sqlite3_column_int64(st, 0);
        b->title      = dup_text(st, 1);
        b->url        = dup_text(st, 2);
        b->parent_id  = sqlite3_column_int64(st, 3);
        b->position   = sqlite3_column_int64(st, 4);
        b->created_at = sqlite3_column_int64(st, 5);
    }
    free(pattern);
    release(s, st);
    if (rc != SQLITE_DONE) {
        browser_bookmark_list_free(out);
        return browser_set_error(err, "reading bookmarks: %s", sqlite3_errmsg(shared_db_handle(s->db)));
    }
    return 0;
}

/* browser_bookmark_list_free — see store.h.                                 */
void
browser_bookmark_list_free(browser_bookmark_list *list)
{
    if (list == NULL) {
        return;
    }
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i].title);
        free(list->items[i].url);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}

/* browser_bookmark_list_find — see store.h.                                 */
const browser_bookmark *
browser_bookmark_list_find(const browser_bookmark_list *list, int64_t id)
{
    for (size_t i = 0; i < list->count; i++) {
        if (list->items[i].id == id) {
            return &list->items[i];
        }
    }
    return NULL;
}

/* browser_bookmark_list_path — see store.h.                                 */
char *
browser_bookmark_list_path(const browser_bookmark_list *list, int64_t id)
{
    /* The titles from the folder up, then joined from the top down. */
    const char *titles[256];
    size_t depth = 0;
    for (const browser_bookmark *b = browser_bookmark_list_find(list, id);
         b != NULL && depth < sizeof titles / sizeof *titles;
         b = browser_bookmark_list_find(list, b->parent_id)) {
        titles[depth++] = b->title;
    }
    size_t len = 1;
    for (size_t i = 0; i < depth; i++) {
        len += strlen(titles[i]) + strlen(BROWSER_FOLDER_SEP);
    }
    char *path = malloc(len);
    if (path == NULL) {
        return NULL;
    }
    path[0] = '\0';
    while (depth > 0) {
        strcat(path, titles[--depth]);
        if (depth > 0) {
            strcat(path, BROWSER_FOLDER_SEP);
        }
    }
    return path;
}

/*
 * add_row — a bookmark or a folder at the end of a folder.
 *
 * Inputs:
 *   s      — the store
 *   title  — the title
 *   url    — the URL, "" for a folder
 *   parent — the folder, 0 for the top level
 *   now    — created_at
 *   err    — optional error out-param
 *
 * Output:
 *   the new id, or -1.
 */
static int64_t
add_row(browser_store *s, const char *title, const char *url, int64_t parent, time_t now, char **err)
{
    if (require_folder(s, parent, err) != 0) {
        return -1;
    }
    const char *const texts[] = { title != NULL ? title : "", url, NULL };
    const int64_t     ints[]  = { (int64_t)now, parent };
    int64_t id = -1;
    if (run_write(s, "INSERT INTO browser_bookmark (title, url, position, created_at, parent_id)"
                     " VALUES (?1, ?2, COALESCE((SELECT MAX(position) + 1 FROM browser_bookmark"
                     " WHERE parent_id IS NULLIF(?4, 0)), 0), ?3, NULLIF(?4, 0))",
                  texts, ints, 2, &id, err) != 0) {
        return -1;
    }
    return id;
}

/* browser_store_bookmark_add — see store.h.                                 */
int64_t
browser_store_bookmark_add(browser_store *s, const char *title, const char *url,
                           int64_t parent, time_t now, char **err)
{
    if (url == NULL || url[strspn(url, " \t")] == '\0') {
        return browser_set_error(err, "a bookmark needs an address");
    }
    return add_row(s, title, url, parent, now, err);
}

/* browser_store_folder_add — see store.h.                                   */
int64_t
browser_store_folder_add(browser_store *s, const char *title, int64_t parent, time_t now, char **err)
{
    if (title == NULL || title[strspn(title, " \t")] == '\0') {
        return browser_set_error(err, "a folder needs a name");
    }
    return add_row(s, title, "", parent, now, err);
}

/* browser_store_folder_find — see store.h.                                  */
int
browser_store_folder_find(browser_store *s, const char *title, int64_t parent, int64_t *id, char **err)
{
    const char *const texts[] = { title, NULL };
    const int64_t     ints[]  = { parent };
    return query_one(s, "SELECT id FROM browser_bookmark WHERE url = '' AND title = ?1 AND parent_id IS NULLIF(?2, 0)"
                        " ORDER BY position, id LIMIT 1", texts, ints, 1, id, err);
}

/* browser_store_folder_resolve — see store.h.                               */
int
browser_store_folder_resolve(browser_store *s, const char *const *names, size_t count, int create,
                             int64_t *id, char **err)
{
    *id = 0;
    int rc = 1;
    for (size_t i = 0; rc == 1 && i < count; i++) {
        int64_t found = 0;
        rc = browser_store_folder_find(s, names[i], *id, &found, err);
        if (rc == 0 && create) {
            found = browser_store_folder_add(s, names[i], *id, time(NULL), err);
            rc    = found > 0 ? 1 : -1;
        }
        if (rc == 1) {
            *id = found;
        }
    }
    return rc;
}

/* browser_store_folder_by_path — see store.h.                               */
int
browser_store_folder_by_path(browser_store *s, const char *path, int create, int64_t *id, char **err)
{
    *id = 0;
    char *copy = strdup(path != NULL ? path : "");
    if (copy == NULL) {
        return browser_set_error(err, "out of memory");
    }
    /* The levels, trimmed; a blank one ("Work /  / Clients", a trailing
     * separator) is skipped. */
    const char *names[256];
    size_t count = 0;
    for (char *level = copy; level != NULL && count < sizeof names / sizeof *names; ) {
        char *sep = strstr(level, BROWSER_FOLDER_SEP);
        if (sep != NULL) {
            *sep = '\0';
        }
        char *name = browser_trim_line(level);
        if (name[0] != '\0') {
            names[count++] = name;
        }
        level = sep != NULL ? sep + strlen(BROWSER_FOLDER_SEP) : NULL;
    }
    int rc = browser_store_folder_resolve(s, names, count, create, id, err);
    free(copy);
    return rc;
}

/* browser_store_bookmark_update — see store.h.                              */
int
browser_store_bookmark_update(browser_store *s, int64_t id, const char *title,
                              const char *url, char **err)
{
    int folder = is_folder(s, id, err);
    if (folder < 0) {
        return -1;
    }
    if (!folder && (url == NULL || url[strspn(url, " \t")] == '\0')) {
        return browser_set_error(err, "a bookmark needs an address");
    }
    const char *const texts[] = { title != NULL ? title : "", folder ? "" : url, NULL };
    const int64_t     ints[]  = { id };
    return run_write(s, "UPDATE browser_bookmark SET title = ?1, url = ?2 WHERE id = ?3", texts, ints, 1, NULL, err);
}

/*
 * renumber_folder — give a folder's rows the positions 0, 1, 2… in their
 * current order (position, then id), inside the open transaction.
 *
 * Inputs:
 *   s      — the store, with a batch open
 *   parent — the folder, 0 for the top level
 *   err    — optional error out-param
 *
 * Output:
 *   0 on success, -1 on error.
 */
static int
renumber_folder(browser_store *s, int64_t parent, char **err)
{
    sqlite3_stmt *st = NULL;
    if (prepare(s, "SELECT id FROM browser_bookmark WHERE parent_id IS NULLIF(?1, 0) ORDER BY position, id", &st, err) != 0) {
        return -1;
    }
    sqlite3_bind_int64(st, 1, parent);
    int64_t *ids = NULL;
    size_t   n = 0, cap = 0;
    while (sqlite3_step(st) == SQLITE_ROW) {
        if (browser_grow((void **)&ids, &cap, n, sizeof *ids) != 0) {
            free(ids);
            release(s, st);
            return browser_set_error(err, "out of memory");
        }
        ids[n++] = sqlite3_column_int64(st, 0);
    }
    release(s, st);
    const char *const texts[] = { NULL };
    for (size_t i = 0; i < n; i++) {
        const int64_t ints[] = { (int64_t)i, ids[i] };
        if (run_write(s, "UPDATE browser_bookmark SET position = ?1 WHERE id = ?2", texts, ints, 2, NULL, err) != 0) {
            free(ids);
            return -1;
        }
    }
    free(ids);
    return 0;
}

/* browser_store_bookmark_move — see store.h.                                */
int
browser_store_bookmark_move(browser_store *s, int64_t id, int64_t parent, int64_t before, char **err)
{
    if (require_folder(s, parent, err) != 0) {
        return -1;
    }
    /* Not into itself or anything under it: walk up from the target. */
    const char *const texts[] = { NULL };
    const int64_t     walk[]  = { parent, id };
    int64_t inside = 0;
    if (query_one(s, "WITH RECURSIVE up(id) AS (SELECT ?1 UNION ALL"
                     "  SELECT b.parent_id FROM browser_bookmark b JOIN up ON b.id = up.id WHERE b.parent_id IS NOT NULL)"
                     " SELECT COUNT(*) FROM up WHERE id = ?2", texts, walk, 2, &inside, err) < 0) {
        return -1;
    }
    if (inside > 0) {
        return browser_set_error(err, "a folder cannot be moved into itself");
    }
    /* Its place: `before`'s position, else one past the last. */
    int64_t position = 0;
    if (before != 0) {
        const int64_t where[] = { before, parent };
        int found = query_one(s, "SELECT position FROM browser_bookmark WHERE id = ?1 AND parent_id IS NULLIF(?2, 0)",
                              texts, where, 2, &position, err);
        if (found < 0) {
            return -1;
        }
        if (found == 0) {
            return browser_set_error(err, "the row to place it before is not in that folder");
        }
    } else {
        const int64_t where[] = { parent };
        if (query_one(s, "SELECT COALESCE(MAX(position) + 1, 0) FROM browser_bookmark WHERE parent_id IS NULLIF(?1, 0)",
                      texts, where, 1, &position, err) < 0) {
            return -1;
        }
    }
    /* One transaction: make room, move it in, renumber the folder. */
    int own = !s->batch;
    if (own && browser_store_batch_begin(s, err) != 0) {
        return -1;
    }
    const int64_t place[] = { parent, position, id };
    int rc = run_write(s, "UPDATE browser_bookmark SET position = position + 1"
                          " WHERE parent_id IS NULLIF(?1, 0) AND position >= ?2 AND id != ?3", texts, place, 3, NULL, err);
    if (rc == 0) {
        rc = run_write(s, "UPDATE browser_bookmark SET parent_id = NULLIF(?1, 0), position = ?2 WHERE id = ?3",
                       texts, place, 3, NULL, err);
    }
    if (rc == 0) {
        rc = renumber_folder(s, parent, err);
    }
    if (rc != 0) {
        if (own) {
            browser_store_batch_end(s, 0, NULL);
        }
        return -1;
    }
    return own ? browser_store_batch_end(s, 1, err) : 0;
}

/* browser_store_bookmark_remove — see store.h.                              */
int
browser_store_bookmark_remove(browser_store *s, int64_t id, char **err)
{
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { id };
    return run_write(s, "DELETE FROM browser_bookmark WHERE id = ?1", texts, ints, 1, NULL, err);
}

/* browser_store_bookmark_find — see store.h.                                */
int
browser_store_bookmark_find(browser_store *s, const char *url, int64_t *id, char **err)
{
    const char *const texts[] = { url, NULL };
    return query_one(s, "SELECT id FROM browser_bookmark WHERE url = ?1 AND url <> '' ORDER BY id LIMIT 1",
                     texts, NULL, 0, id, err);
}

/* ── History ────────────────────────────────────────────────────────────── */

/* The columns every history query reads, in browser_visit order.          */
#define VISIT_COLUMNS "id, url, title, visits, first_visit, last_visit"

/* browser_store_history — see store.h.                                      */
int
browser_store_history(browser_store *s, const char *search, size_t limit,
                      browser_visit_list *out, char **err)
{
    out->items = NULL;
    out->count = 0;
    const char *sql = search != NULL && search[0] != '\0'
        ? "SELECT " VISIT_COLUMNS " FROM browser_history"
          " WHERE url LIKE ?1 ESCAPE '\\' OR title LIKE ?1 ESCAPE '\\'"
          " ORDER BY last_visit DESC, id DESC LIMIT ?2"
        : "SELECT " VISIT_COLUMNS " FROM browser_history"
          " ORDER BY last_visit DESC, id DESC LIMIT ?2";
    sqlite3_stmt *st = NULL;
    if (prepare(s, sql, &st, err) != 0) {
        return -1;
    }
    char *pattern = NULL;
    if (search != NULL && search[0] != '\0') {
        pattern = like_pattern(search);
        sqlite3_bind_text(st, 1, pattern != NULL ? pattern : "%", -1, SQLITE_TRANSIENT);
    }
    sqlite3_bind_int64(st, 2, limit == 0 ? -1 : (int64_t)limit);
    size_t cap = 0;
    int    rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        if (browser_grow((void **)&out->items, &cap, out->count, sizeof *out->items) != 0) {
            rc = SQLITE_NOMEM;
            break;
        }
        browser_visit *v = &out->items[out->count++];
        v->id          = sqlite3_column_int64(st, 0);
        v->url         = dup_text(st, 1);
        v->title       = dup_text(st, 2);
        v->visits      = sqlite3_column_int64(st, 3);
        v->first_visit = sqlite3_column_int64(st, 4);
        v->last_visit  = sqlite3_column_int64(st, 5);
    }
    free(pattern);
    release(s, st);
    if (rc != SQLITE_DONE) {
        browser_visit_list_free(out);
        return browser_set_error(err, "reading history: %s", sqlite3_errmsg(shared_db_handle(s->db)));
    }
    return 0;
}

/* browser_visit_list_free — see store.h.                                    */
void
browser_visit_list_free(browser_visit_list *list)
{
    if (list == NULL) {
        return;
    }
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i].url);
        free(list->items[i].title);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
}

/*
 * completion_add — an entry for a URL at the end of the completion cache,
 * unsorted.
 *
 * Inputs:
 *   s      — the store
 *   url    — the URL; copied
 *   visits — how often it was visited
 *
 * Output:
 *   0, or -1 when out of memory (nothing added).
 */
static int
completion_add(browser_store *s, const char *url, int64_t visits)
{
    if (browser_grow((void **)&s->completions, &s->completion_cap, s->completion_count, sizeof *s->completions) != 0) {
        return -1;
    }
    completion_entry *e = &s->completions[s->completion_count];
    e->url = strdup(url);
    if (e->url == NULL) {
        return -1;
    }
    const char *scheme_end = strstr(e->url, "://");
    e->after_scheme = scheme_end != NULL ? (size_t)(scheme_end + 3 - e->url) : 0;
    e->after_www    = e->after_scheme + (strncmp(e->url + e->after_scheme, "www.", 4) == 0 ? 4 : 0);
    e->visits       = visits;
    s->completion_count++;
    return 0;
}

/*
 * completion_current — is the completion cache that of the table as it is?
 *
 * Inputs:
 *   s — the store
 *
 * Output:
 *   non-zero when it is.
 */
static int
completion_current(browser_store *s)
{
    int64_t rev = 0;
    return s->completion_loaded && shared_db_rev(s->db, SHARED_DB_REV_BROWSER, &rev, NULL) == 0
        && rev == s->completion_rev;
}

/*
 * completion_follow — keep the completion cache through a write of this
 * store's own that changed at most one history row, so that a page visit
 * does not have the whole history read again at the next keystroke.  A
 * revision that moved further is somebody else's write too: the cache is
 * then left as it was, out of date, and read again when it is wanted.
 *
 * Inputs:
 *   s       — the store; the cache was current before the write
 *   visited — the URL a visit was recorded of, or NULL for another write
 */
static void
completion_follow(browser_store *s, const char *visited)
{
    int64_t rev = 0;
    if (shared_db_rev(s->db, SHARED_DB_REV_BROWSER, &rev, NULL) != 0 || rev > s->completion_rev + 1) {
        return;
    }
    if (visited != NULL) {
        size_t at = 0;
        while (at < s->completion_count && strcmp(s->completions[at].url, visited) != 0) {
            at++;
        }
        if (at == s->completion_count && completion_add(s, visited, 0) != 0) {
            return;
        }
        completion_entry e = s->completions[at];
        e.visits++;
        size_t to = at;                    /* the latest visited of its equals */
        while (to > 0 && s->completions[to - 1].visits <= e.visits) {
            to--;
        }
        memmove(&s->completions[to + 1], &s->completions[to], (at - to) * sizeof e);
        s->completions[to] = e;
    }
    s->completion_rev = rev;
}

/* browser_store_history_record — see store.h.                               */
int
browser_store_history_record(browser_store *s, const char *url, const char *title,
                             time_t now, char **err)
{
    int               current = completion_current(s);
    const char *const texts[] = { url, title != NULL ? title : "", NULL };
    const int64_t     ints[]  = { (int64_t)now };
    if (run_write(s, "INSERT INTO browser_history (url, title, visits, first_visit, last_visit)"
                     " VALUES (?1, ?2, 1, ?3, ?3)"
                     " ON CONFLICT(url) DO UPDATE SET visits = visits + 1, last_visit = ?3,"
                     "  title = CASE WHEN excluded.title <> '' THEN excluded.title ELSE title END",
                  texts, ints, 1, NULL, err) != 0) {
        return -1;
    }
    if (current) {
        completion_follow(s, url);
    }
    return 0;
}

/*
 * browser_store_history_import — see store.h.
 */
int
browser_store_history_import(browser_store *s, const char *url, const char *title, int64_t visits,
                             time_t first, time_t last, char **err)
{
    if (url == NULL || url[0] == '\0' || visits < 1) {
        return browser_set_error(err, "a history row needs a URL and a visit");
    }
    const char *const texts[] = { url, title != NULL ? title : "", NULL };
    const int64_t     ints[]  = { visits, (int64_t)first, (int64_t)last };
    return run_write(s, "INSERT INTO browser_history (url, title, visits, first_visit, last_visit)"
                        " VALUES (?1, ?2, ?3, ?4, ?5)"
                        " ON CONFLICT(url) DO UPDATE SET visits = visits + excluded.visits,"
                        "  first_visit = MIN(first_visit, excluded.first_visit),"
                        "  last_visit = MAX(last_visit, excluded.last_visit),"
                        "  title = CASE WHEN title = '' THEN excluded.title ELSE title END",
                     texts, ints, 3, NULL, err);
}

/* browser_store_history_title — see store.h.                                */
int
browser_store_history_title(browser_store *s, const char *url, const char *title, char **err)
{
    if (title == NULL || title[0] == '\0') {
        return 0;
    }
    const char *const texts[] = { title, url, NULL };
    int               current = completion_current(s);
    if (run_write(s, "UPDATE browser_history SET title = ?1 WHERE url = ?2 AND title <> ?1",
                  texts, NULL, 0, NULL, err) != 0) {
        return -1;
    }
    if (current) {
        completion_follow(s, NULL);
    }
    return 0;
}

/* browser_store_history_remove — see store.h.                               */
int
browser_store_history_remove(browser_store *s, int64_t id, char **err)
{
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { id };
    return run_write(s, "DELETE FROM browser_history WHERE id = ?1", texts, ints, 1, NULL, err);
}

/* browser_store_history_clear — see store.h.                                */
int
browser_store_history_clear(browser_store *s, time_t since, char **err)
{
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { (int64_t)since };
    return run_write(s, "DELETE FROM browser_history WHERE last_visit >= ?1", texts, ints, 1, NULL, err);
}

/*
 * completion_load — the history URLs for the address bar's completion,
 * most visited first, read once per browser revision: a keystroke then
 * compares prefixes in memory instead of scanning the table through three
 * LIKEs on computed columns.
 *
 * Inputs:
 *   s   — the store
 *   err — optional error out-param
 *
 * Output:
 *   0 with the cache current, -1 on failure (the cache emptied).
 */
static int
completion_load(browser_store *s, char **err)
{
    int64_t rev = 0;
    if (shared_db_rev(s->db, SHARED_DB_REV_BROWSER, &rev, err) != 0) {
        return -1;
    }
    if (s->completion_loaded && rev == s->completion_rev) {
        return 0;
    }
    completion_free(s);
    sqlite3_stmt *st = NULL;
    if (prepare(s, "SELECT url, visits FROM browser_history ORDER BY visits DESC, last_visit DESC", &st, err) != 0) {
        return -1;
    }
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        const unsigned char *url = sqlite3_column_text(st, 0);
        if (completion_add(s, url != NULL ? (const char *)url : "", sqlite3_column_int64(st, 1)) != 0) {
            rc = SQLITE_NOMEM;
            break;
        }
    }
    release(s, st);
    if (rc != SQLITE_DONE) {
        completion_free(s);
        return browser_set_error(err, "reading history: %s",
                                 rc == SQLITE_NOMEM ? "out of memory" : sqlite3_errmsg(shared_db_handle(s->db)));
    }
    s->completion_rev    = rev;
    s->completion_loaded = 1;
    return 0;
}

/* browser_store_history_complete — see store.h.                             */
int
browser_store_history_complete(browser_store *s, const char *prefix, char **url, char **err)
{
    *url = NULL;
    if (prefix == NULL || prefix[0] == '\0') {
        return 0;
    }
    if (completion_load(s, err) != 0) {
        return -1;
    }
    /* The URL without its scheme and a leading www., compared by prefix,
     * case ignored as LIKE would; a typed scheme matches the whole URL. */
    size_t n = strlen(prefix);
    for (size_t i = 0; i < s->completion_count; i++) {
        const completion_entry *e = &s->completions[i];
        if (strncasecmp(e->url, prefix, n) == 0 || strncasecmp(e->url + e->after_scheme, prefix, n) == 0
            || strncasecmp(e->url + e->after_www, prefix, n) == 0) {
            *url = strdup(e->url);
            return *url != NULL ? 1 : browser_set_error(err, "out of memory");
        }
    }
    return 0;
}

/* ── Autofill: addresses and cards ──────────────────────────────────────── */

/* The address columns, in the order the struct's strings go.               */
static const char *const address_columns =
    "given_name, family_name, organization, street, city, region, postal_code, country, email, phone";

/*
 * address_texts — an address's strings in column order, '' for NULL,
 * NULL-terminated for run_write.
 *
 * Inputs:
 *   a     — the address
 *   texts — receives 11 pointers
 */
static void
address_texts(const browser_address *a, const char *texts[11])
{
    const char *const fields[] = { a->given_name, a->family_name, a->organization, a->street, a->city,
                                   a->region, a->postal_code, a->country, a->email, a->phone };
    for (size_t i = 0; i < 10; i++) {
        texts[i] = fields[i] != NULL ? fields[i] : "";
    }
    texts[10] = NULL;
}

/*
 * address_usable — has the address anything to fill?
 *
 * Inputs:
 *   texts — address_texts's output
 *
 * Output:
 *   1 when a name, street, email or phone is given.
 */
static int
address_usable(const char *texts[11])
{
    return texts[0][0] != '\0' || texts[1][0] != '\0' || texts[3][0] != '\0' || texts[8][0] != '\0'
           || texts[9][0] != '\0';
}

/*
 * browser_store_addresses — see store.h.
 */
int
browser_store_addresses(browser_store *s, browser_address_list *out, char **err)
{
    memset(out, 0, sizeof *out);
    sqlite3_stmt *st = NULL;
    if (prepare(s, "SELECT id, given_name, family_name, organization, street, city, region, postal_code,"
                   " country, email, phone, created_at FROM browser_address ORDER BY id", &st, err) != 0) {
        return -1;
    }
    size_t cap = 0;
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        if (browser_grow((void **)&out->items, &cap, out->count, sizeof *out->items) != 0) {
            break;
        }
        browser_address *a = &out->items[out->count];
        memset(a, 0, sizeof *a);
        a->id           = sqlite3_column_int64(st, 0);
        a->given_name   = dup_text(st, 1);
        a->family_name  = dup_text(st, 2);
        a->organization = dup_text(st, 3);
        a->street       = dup_text(st, 4);
        a->city         = dup_text(st, 5);
        a->region       = dup_text(st, 6);
        a->postal_code  = dup_text(st, 7);
        a->country      = dup_text(st, 8);
        a->email        = dup_text(st, 9);
        a->phone        = dup_text(st, 10);
        a->created_at   = sqlite3_column_int64(st, 11);
        out->count++;
    }
    release(s, st);
    if (rc != SQLITE_DONE) {
        browser_set_error(err, "%s", sqlite3_errmsg(shared_db_handle(s->db)));
        browser_address_list_free(out);
        return -1;
    }
    return 0;
}

/*
 * browser_address_list_free — see store.h.
 */
void
browser_address_list_free(browser_address_list *list)
{
    if (list == NULL) {
        return;
    }
    for (size_t i = 0; i < list->count; i++) {
        browser_address *a = &list->items[i];
        free(a->given_name);
        free(a->family_name);
        free(a->organization);
        free(a->street);
        free(a->city);
        free(a->region);
        free(a->postal_code);
        free(a->country);
        free(a->email);
        free(a->phone);
    }
    free(list->items);
    memset(list, 0, sizeof *list);
}

/*
 * browser_store_address_add — see store.h.
 */
int64_t
browser_store_address_add(browser_store *s, const browser_address *a, char **err)
{
    const char *texts[11];
    address_texts(a, texts);
    if (!address_usable(texts)) {
        return browser_set_error(err, "an address needs a name, street, email or phone");
    }
    const int64_t ints[] = { a->created_at };
    int64_t id = -1;
    char sql[400];
    snprintf(sql, sizeof sql, "INSERT INTO browser_address (%s, created_at)"
                              " VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)", address_columns);
    if (run_write(s, sql, texts, ints, 1, &id, err) != 0) {
        return -1;
    }
    return id;
}

/*
 * browser_store_address_update — see store.h.
 */
int
browser_store_address_update(browser_store *s, const browser_address *a, char **err)
{
    const char *texts[11];
    address_texts(a, texts);
    if (!address_usable(texts)) {
        return browser_set_error(err, "an address needs a name, street, email or phone");
    }
    const int64_t ints[] = { a->id };
    return run_write(s, "UPDATE browser_address SET given_name = ?1, family_name = ?2, organization = ?3,"
                        " street = ?4, city = ?5, region = ?6, postal_code = ?7, country = ?8, email = ?9,"
                        " phone = ?10 WHERE id = ?11", texts, ints, 1, NULL, err);
}

/*
 * browser_store_address_remove — see store.h.
 */
int
browser_store_address_remove(browser_store *s, int64_t id, char **err)
{
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { id };
    return run_write(s, "DELETE FROM browser_address WHERE id = ?1", texts, ints, 1, NULL, err);
}

/*
 * card_valid — are a card's record fields in range?
 *
 * Inputs:
 *   c   — the card
 *   err — optional error out-param
 *
 * Output:
 *   0 when valid, -1 (with err) when not.
 */
static int
card_valid(const browser_card *c, char **err)
{
    if (c->last4 == NULL || strlen(c->last4) != 4 || strspn(c->last4, "0123456789") != 4) {
        return browser_set_error(err, "a card's last four digits are four digits");
    }
    if (c->exp_month < 1 || c->exp_month > 12 || c->exp_year < 2000 || c->exp_year > 2199) {
        return browser_set_error(err, "a card's expiry is a month 1-12 and a four-digit year");
    }
    return 0;
}

/*
 * browser_store_cards — see store.h.
 */
int
browser_store_cards(browser_store *s, browser_card_list *out, char **err)
{
    memset(out, 0, sizeof *out);
    sqlite3_stmt *st = NULL;
    if (prepare(s, "SELECT id, holder, last4, exp_month, exp_year, created_at FROM browser_card ORDER BY id",
                &st, err) != 0) {
        return -1;
    }
    size_t cap = 0;
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        if (browser_grow((void **)&out->items, &cap, out->count, sizeof *out->items) != 0) {
            break;
        }
        browser_card *c = &out->items[out->count];
        c->id         = sqlite3_column_int64(st, 0);
        c->holder     = dup_text(st, 1);
        c->last4      = dup_text(st, 2);
        c->exp_month  = sqlite3_column_int(st, 3);
        c->exp_year   = sqlite3_column_int(st, 4);
        c->created_at = sqlite3_column_int64(st, 5);
        out->count++;
    }
    release(s, st);
    if (rc != SQLITE_DONE) {
        browser_set_error(err, "%s", sqlite3_errmsg(shared_db_handle(s->db)));
        browser_card_list_free(out);
        return -1;
    }
    return 0;
}

/*
 * browser_card_list_free — see store.h.
 */
void
browser_card_list_free(browser_card_list *list)
{
    if (list == NULL) {
        return;
    }
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i].holder);
        free(list->items[i].last4);
    }
    free(list->items);
    memset(list, 0, sizeof *list);
}

/*
 * browser_store_card_add — see store.h.
 */
int64_t
browser_store_card_add(browser_store *s, const browser_card *c, char **err)
{
    if (card_valid(c, err) != 0) {
        return -1;
    }
    const char *const texts[] = { c->holder != NULL ? c->holder : "", c->last4, NULL };
    const int64_t     ints[]  = { c->exp_month, c->exp_year, c->created_at };
    int64_t id = -1;
    if (run_write(s, "INSERT INTO browser_card (holder, last4, exp_month, exp_year, created_at)"
                     " VALUES (?1, ?2, ?3, ?4, ?5)", texts, ints, 3, &id, err) != 0) {
        return -1;
    }
    return id;
}

/*
 * browser_store_card_update — see store.h.
 */
int
browser_store_card_update(browser_store *s, const browser_card *c, char **err)
{
    if (card_valid(c, err) != 0) {
        return -1;
    }
    const char *const texts[] = { c->holder != NULL ? c->holder : "", c->last4, NULL };
    const int64_t     ints[]  = { c->exp_month, c->exp_year, c->id };
    return run_write(s, "UPDATE browser_card SET holder = ?1, last4 = ?2, exp_month = ?3, exp_year = ?4"
                        " WHERE id = ?5", texts, ints, 3, NULL, err);
}

/*
 * browser_store_card_remove — see store.h.
 */
int
browser_store_card_remove(browser_store *s, int64_t id, char **err)
{
    const char *const texts[] = { NULL };
    const int64_t     ints[]  = { id };
    return run_write(s, "DELETE FROM browser_card WHERE id = ?1", texts, ints, 1, NULL, err);
}

/* ── Sites ──────────────────────────────────────────────────────────────── */

/*
 * site_int — one integer column of a host's row, or its default.
 *
 * Inputs:
 *   s      — the store
 *   column — a browser_site column ("block_ads", "zoom", a permission's)
 *   host   — the host
 *   def    — the value with no row
 *   value  — out: the value
 *   err    — optional error out-param
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
site_int(browser_store *s, const char *column, const char *host, int def, int *value, char **err)
{
    char sql[128];
    snprintf(sql, sizeof sql, "SELECT %s FROM browser_site WHERE host = ?1", column);
    const char *const texts[] = { host, NULL };
    int64_t found = 0;
    int rc = query_one(s, sql, texts, NULL, 0, &found, err);
    *value = rc == 1 ? (int)found : def;
    return rc < 0 ? -1 : 0;
}

/*
 * site_set_int — set one integer column of a host's row, making the row
 * when missing and removing it when every column is back at its default.
 *
 * Inputs:
 *   s      — the store
 *   column — a browser_site column ("block_ads", "zoom", a permission's)
 *   host   — the host
 *   value  — the new value
 *   err    — optional error out-param
 *
 * Output:
 *   0 on success, -1 on failure.
 */
static int
site_set_int(browser_store *s, const char *column, const char *host, int value, char **err)
{
    char sql[256];
    snprintf(sql, sizeof sql,
             "INSERT INTO browser_site (host, %s) VALUES (?1, ?2)"
             " ON CONFLICT(host) DO UPDATE SET %s = ?2", column, column);
    const char *const texts[] = { host, NULL };
    const int64_t     ints[]  = { value };
    if (run_write(s, sql, texts, ints, 1, NULL, err) != 0) {
        return -1;
    }
    const char *const host_only[] = { host, NULL };
    return run_write(s, "DELETE FROM browser_site WHERE host = ?1 AND block_ads = 1 AND zoom = 100"
                        " AND camera = 0 AND microphone = 0 AND screen = 0 AND popups = 0",
                     host_only, NULL, 0, NULL, err);
}

/* browser_store_site_block_ads — see store.h.                               */
int
browser_store_site_block_ads(browser_store *s, const char *host, int *block, char **err)
{
    return site_int(s, "block_ads", host, 1, block, err);
}

/* browser_store_site_set_block_ads — see store.h.                           */
int
browser_store_site_set_block_ads(browser_store *s, const char *host, int block, char **err)
{
    return site_set_int(s, "block_ads", host, block ? 1 : 0, err);
}

/* browser_store_site_zoom — see store.h.                                    */
int
browser_store_site_zoom(browser_store *s, const char *host, int *zoom, char **err)
{
    return site_int(s, "zoom", host, 100, zoom, err);
}

/* browser_store_site_set_zoom — see store.h.                                */
int
browser_store_site_set_zoom(browser_store *s, const char *host, int zoom, char **err)
{
    return site_set_int(s, "zoom", host, zoom, err);
}

/* The permissions' browser_site columns and settings keys, in
 * browser_permission order, and the default when the setting is unset.    */
static const struct {
    const char *column;
    const char *setting;
    int         unset;
} permissions[BROWSER_PERMISSION_COUNT] = {
    { "camera",     "browser_permission_camera",     SHARED_DB_SITE_ASK  },
    { "microphone", "browser_permission_microphone", SHARED_DB_SITE_ASK  },
    { "screen",     "browser_permission_screen",     SHARED_DB_SITE_ASK  },
    { "popups",     "browser_permission_popups",     SHARED_DB_SITE_DENY },
};

/* The words a permission default is stored as, by SHARED_DB_SITE_ value.  */
static const char *const permission_words[] = { NULL, "ask", "allow", "deny" };

/* browser_store_site_permission — see store.h.                              */
int
browser_store_site_permission(browser_store *s, const char *host, browser_permission p, int *value, char **err)
{
    return site_int(s, permissions[p].column, host, SHARED_DB_SITE_DEFAULT, value, err);
}

/* browser_store_site_set_permission — see store.h.                          */
int
browser_store_site_set_permission(browser_store *s, const char *host, browser_permission p, int value, char **err)
{
    if (value < SHARED_DB_SITE_DEFAULT || value > SHARED_DB_SITE_DENY) {
        return browser_set_error(err, "no such permission value: %d", value);
    }
    return site_set_int(s, permissions[p].column, host, value, err);
}

/* browser_store_permission_default — see store.h.                           */
int
browser_store_permission_default(browser_store *s, browser_permission p)
{
    char *word  = browser_store_setting(s, permissions[p].setting, NULL);
    int   value = permissions[p].unset;
    for (int v = SHARED_DB_SITE_ASK; word != NULL && v <= SHARED_DB_SITE_DENY; v++) {
        if (strcmp(word, permission_words[v]) == 0) {
            value = v;
        }
    }
    free(word);
    return value;
}

/* browser_store_set_permission_default — see store.h.                       */
int
browser_store_set_permission_default(browser_store *s, browser_permission p, int value, char **err)
{
    if (value < SHARED_DB_SITE_ASK || value > SHARED_DB_SITE_DENY) {
        return browser_set_error(err, "no such permission default: %d", value);
    }
    return browser_store_set_setting(s, permissions[p].setting, permission_words[value], err);
}

/* browser_store_permission — see store.h.                                   */
int
browser_store_permission(browser_store *s, const char *host, browser_permission p)
{
    int own = SHARED_DB_SITE_DEFAULT;
    if (host != NULL && host[0] != '\0') {
        browser_store_site_permission(s, host, p, &own, NULL);
    }
    return own != SHARED_DB_SITE_DEFAULT ? own : browser_store_permission_default(s, p);
}

/* browser_store_sites — see store.h.                                        */
int
browser_store_sites(browser_store *s, browser_site_list *out, char **err)
{
    memset(out, 0, sizeof *out);
    sqlite3_stmt *st = NULL;
    if (prepare(s, "SELECT host, block_ads, zoom, camera, microphone, screen, popups"
                   " FROM browser_site ORDER BY host", &st, err) != 0) {
        return -1;
    }
    size_t cap = 0;
    int rc;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
        if (browser_grow((void **)&out->items, &cap, out->count, sizeof *out->items) != 0) {
            break;
        }
        browser_site *site = &out->items[out->count];
        memset(site, 0, sizeof *site);
        site->host      = dup_text(st, 0);
        site->block_ads = sqlite3_column_int(st, 1);
        site->zoom      = sqlite3_column_int(st, 2);
        for (int p = 0; p < BROWSER_PERMISSION_COUNT; p++) {
            site->permissions[p] = sqlite3_column_int(st, 3 + p);
        }
        out->count++;
    }
    release(s, st);
    if (rc != SQLITE_DONE) {
        browser_set_error(err, "%s", sqlite3_errmsg(shared_db_handle(s->db)));
        browser_site_list_free(out);
        return -1;
    }
    return 0;
}

/* browser_site_list_free — see store.h.                                     */
void
browser_site_list_free(browser_site_list *list)
{
    if (list == NULL) {
        return;
    }
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i].host);
    }
    free(list->items);
    memset(list, 0, sizeof *list);
}

/* ── Settings ───────────────────────────────────────────────────────────── */

/* browser_store_setting — see store.h.                                      */
char *
browser_store_setting(browser_store *s, const char *key, const char *def)
{
    char *value = NULL;
    if (shared_settings_get(s->db, key, &value, NULL) == 1) {
        return value;
    }
    return def != NULL ? strdup(def) : NULL;
}

/* browser_store_set_setting — see store.h.                                  */
int
browser_store_set_setting(browser_store *s, const char *key, const char *value, char **err)
{
    if (shared_db_begin(s->db, err) != 0) {
        return -1;
    }
    if (shared_settings_set(s->db, key, value, err) != 0) {
        shared_db_rollback(s->db);
        return -1;
    }
    return shared_db_commit(s->db, err);
}
