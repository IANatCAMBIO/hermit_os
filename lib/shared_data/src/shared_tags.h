/*
 * shared_tags.h — the tags Notes and Tasks share: one table, with a
 * favorite flag for each app.
 */

#ifndef SHARED_TAGS_H
#define SHARED_TAGS_H

#include <stdbool.h>
#include <stdint.h>

#include "shared_query.h"

/* Whose tags are asked for: decides which favorite flag is read and
 * written, and which tags count as carried.                                */
typedef enum {
    SHARED_TAGS_OF_NOTES,
    SHARED_TAGS_OF_TASKS
} shared_tags_app;

/* Which tags shared_tags_query lists.                                      */
typedef enum {
    SHARED_TAGS_CARRIED,             /* those one of the app's items
                                      * carries (a note outside the Trash,
                                      * a live task): what the app shows    */
    SHARED_TAGS_ALL                  /* every tag, the other app's too: what
                                      * it offers wherever one is chosen    */
} shared_tags_scope;

/* One tag; owns its strings (shared_tag_free).                             */
typedef struct {
    int64_t id;
    char   *name;                    /* without a leading '#'; never
                                      * renamed, compared case-insensitively */
    char   *emoji;                   /* display prefix, "" for none         */
    int     favorite;                /* in this app's Favorites             */
    int     in_field;                /* where a note carries it, read by    */
    int     in_text;                 /* Notes' on_db_note_tags only: its
                                      * Tags field, a #word in its text     */
} shared_tag;

/* The columns shared_tag_read reads, for a query of an app's own over the
 * tags table aliased g; `app` is the word notes or tasks.                  */
#define SHARED_TAG_COLUMNS(app) "g.id, g.name, g.emoji, g.favorite_" #app

/*
 * shared_tag_read — the tag in a query's current row.
 *
 * Inputs:
 *   st — a query whose first four columns are SHARED_TAG_COLUMNS
 *
 * Output:
 *   a new tag (shared_tag_free).
 */
shared_tag *shared_tag_read(sqlite3_stmt *st);

/*
 * shared_tag_next — step a query of tags (shared_db_next_row) and read one.
 *
 * Inputs:
 *   st — as for shared_tag_read; NULL gives no tags
 *
 * Output:
 *   the next tag (shared_tag_free), or NULL after the last one.
 */
shared_tag *shared_tag_next(sqlite3_stmt *st);

/*
 * shared_tag_free — free a tag and its strings.
 *
 * Inputs:
 *   tag — the tag, or NULL
 */
void shared_tag_free(shared_tag *tag);

/*
 * shared_tags_query — the query for an app's tags, alphabetical.
 *
 * Inputs:
 *   db    — open connection
 *   app   — whose
 *   scope — which
 *
 * Output:
 *   the query, for shared_tag_next (sqlite3_finalize); NULL on a failure.
 */
sqlite3_stmt *shared_tags_query(shared_db *db, shared_tags_app app, shared_tags_scope scope);

/*
 * shared_tag_get — one tag.
 *
 * Inputs:
 *   db  — open connection
 *   app — whose favorite flag to read
 *   id  — the tag's id
 *
 * Output:
 *   the tag (shared_tag_free), or NULL when there is none.
 */
shared_tag *shared_tag_get(shared_db *db, shared_tags_app app, int64_t id);

/*
 * shared_tag_find — the tag of a name.
 *
 * Inputs:
 *   db   — open connection
 *   app  — whose favorite flag to read
 *   name — the name, in any case; spaces round it are ignored
 *
 * Output:
 *   the tag (shared_tag_free), or NULL when no tag has that name.
 */
shared_tag *shared_tag_find(shared_db *db, shared_tags_app app, const char *name);

/*
 * shared_tag_set_emoji — give a tag its display prefix, in both apps.
 *
 * Inputs:
 *   db    — open connection
 *   id    — the tag
 *   emoji — the emoji; spaces round it are dropped; NULL or "" for none
 *
 * Output:
 *   whether it was written.
 */
bool shared_tag_set_emoji(shared_db *db, int64_t id, const char *emoji);

/*
 * shared_tag_set_favorite — put a tag in an app's favorites or take it out.
 *
 * Inputs:
 *   db       — open connection
 *   app      — whose favorites
 *   id       — the tag
 *   favorite — the new flag
 *
 * Output:
 *   whether it was written.
 */
bool shared_tag_set_favorite(shared_db *db, shared_tags_app app, int64_t id, bool favorite);

#endif /* SHARED_TAGS_H */
