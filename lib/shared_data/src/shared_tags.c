/*
 * shared_tags.c — see shared_tags.h.
 */

#include "shared_tags.h"

#include <stdlib.h>
#include <string.h>

#define NOTES_TAGS "SELECT " SHARED_TAG_COLUMNS(notes) " FROM tags g"
#define TASKS_TAGS "SELECT " SHARED_TAG_COLUMNS(tasks) " FROM tags g"
#define BY_NAME    " ORDER BY g.name COLLATE NOCASE, g.id"

/*
 * column_dup — a copy of a text column.
 *
 * Inputs:
 *   st  — the row being read
 *   col — the column
 *
 * Output:
 *   the text, "" for NULL (free).
 */
static char *
column_dup(sqlite3_stmt *st, int col)
{
    const char *text = (const char *)sqlite3_column_text(st, col);
    char       *copy = strdup(text != NULL ? text : "");
    if (copy == NULL) {
        abort();
    }
    return copy;
}

/*
 * bind_trimmed — bind a text without the spaces round it.
 *
 * Inputs:
 *   st    — the statement, or NULL (nothing is done)
 *   param — the parameter
 *   text  — the text, NULL for ""; must outlive the statement's run
 */
static void
bind_trimmed(sqlite3_stmt *st, int param, const char *text)
{
    static const char *const spaces = " \t\n\v\f\r";

    if (st == NULL) {
        return;
    }
    text = text != NULL ? text + strspn(text, spaces) : "";
    size_t len = strlen(text);
    while (len > 0 && strchr(spaces, text[len - 1]) != NULL) {
        len--;
    }
    sqlite3_bind_text(st, param, text, (int)len, SQLITE_STATIC);
}

/*
 * only_tag — the one tag a query finds.
 *
 * Inputs:
 *   st — the bound query, finalized here; or NULL
 *
 * Output:
 *   the tag, or NULL when it finds none.
 */
static shared_tag *
only_tag(sqlite3_stmt *st)
{
    shared_tag *tag = shared_tag_next(st);
    sqlite3_finalize(st);
    return tag;
}

/* shared_tag_read — documented in shared_tags.h.                           */
shared_tag *
shared_tag_read(sqlite3_stmt *st)
{
    shared_tag *tag = calloc(1, sizeof *tag);
    if (tag == NULL) {
        abort();
    }
    tag->id       = sqlite3_column_int64(st, 0);
    tag->name     = column_dup(st, 1);
    tag->emoji    = column_dup(st, 2);
    tag->favorite = sqlite3_column_int(st, 3) != 0;
    return tag;
}

/* shared_tag_next — documented in shared_tags.h.                           */
shared_tag *
shared_tag_next(sqlite3_stmt *st)
{
    return st != NULL && shared_db_next_row(st, NULL) ? shared_tag_read(st) : NULL;
}

/* shared_tag_free — documented in shared_tags.h.                           */
void
shared_tag_free(shared_tag *tag)
{
    if (tag == NULL) {
        return;
    }
    free(tag->name);
    free(tag->emoji);
    free(tag);
}

/* shared_tags_query — documented in shared_tags.h.  A task's task_tags rows
 * go when it is deleted, so a row there names a live task.                 */
sqlite3_stmt *
shared_tags_query(shared_db *db, shared_tags_app app, shared_tags_scope scope)
{
    if (app == SHARED_TAGS_OF_NOTES) {
        return shared_db_prepare(db, scope == SHARED_TAGS_ALL
            ? NOTES_TAGS BY_NAME
            : NOTES_TAGS " WHERE EXISTS (SELECT 1 FROM note_tags nt JOIN notes n ON n.id = nt.note_id"
              " WHERE nt.tag_id = g.id AND n." SHARED_DB_NOTE_VISIBLE_SQL ")" BY_NAME);
    }
    return shared_db_prepare(db, scope == SHARED_TAGS_ALL
        ? TASKS_TAGS BY_NAME
        : TASKS_TAGS " WHERE EXISTS (SELECT 1 FROM task_tags tt WHERE tt.tag_id = g.id)" BY_NAME);
}

/* shared_tag_get — documented in shared_tags.h.                            */
shared_tag *
shared_tag_get(shared_db *db, shared_tags_app app, int64_t id)
{
    sqlite3_stmt *st = shared_db_prepare(db, app == SHARED_TAGS_OF_NOTES ? NOTES_TAGS " WHERE g.id = ?"
                                                                         : TASKS_TAGS " WHERE g.id = ?");
    if (st != NULL) {
        sqlite3_bind_int64(st, 1, id);
    }
    return only_tag(st);
}

/* shared_tag_find — documented in shared_tags.h.                           */
shared_tag *
shared_tag_find(shared_db *db, shared_tags_app app, const char *name)
{
    sqlite3_stmt *st = shared_db_prepare(db, app == SHARED_TAGS_OF_NOTES ? NOTES_TAGS " WHERE g.name = ?"
                                                                         : TASKS_TAGS " WHERE g.name = ?");
    bind_trimmed(st, 1, name);
    return only_tag(st);
}

/* shared_tag_set_emoji — documented in shared_tags.h.                      */
bool
shared_tag_set_emoji(shared_db *db, int64_t id, const char *emoji)
{
    sqlite3_stmt *st = shared_db_prepare(db, "UPDATE tags SET emoji = ?1 WHERE id = ?2");
    bind_trimmed(st, 1, emoji);
    if (st != NULL) {
        sqlite3_bind_int64(st, 2, id);
    }
    return shared_db_finish(db, st);
}

/* shared_tag_set_favorite — documented in shared_tags.h.                   */
bool
shared_tag_set_favorite(shared_db *db, shared_tags_app app, int64_t id, bool favorite)
{
    sqlite3_stmt *st = shared_db_prepare(db, app == SHARED_TAGS_OF_NOTES
        ? "UPDATE tags SET favorite_notes = ?1 WHERE id = ?2"
        : "UPDATE tags SET favorite_tasks = ?1 WHERE id = ?2");
    if (st != NULL) {
        sqlite3_bind_int(st, 1, favorite);
        sqlite3_bind_int64(st, 2, id);
    }
    return shared_db_finish(db, st);
}
