/* ===========================================================================
 * export.h — export all notes to HTML or Markdown
 *
 * The exporter walks every note in the database, loads its BNBF blob into
 * an OnDocument (document.h — no GTK, no image decoded), and renders that
 * to either an .html or a .md file, all in one folder (notes have tags,
 * not folders), each starting with its tags — a "tags: Work, Clients"
 * line in Markdown, a paragraph in HTML:
 *
 *     <dest>/Project ideas.html
 *     <dest>/Packing list.html
 *
 * Images are embedded as base64 data URIs in HTML; for Markdown they are
 * written as PNG files next to the note and referenced relatively.
 * =========================================================================== */

#ifndef BLUE_EXPORT_H
#define BLUE_EXPORT_H

#include "app_core.h"

/* Output formats supported by on_export_notes().                            */
typedef enum {
    ON_EXPORT_HTML,                  /* one .html file per note             */
    ON_EXPORT_MARKDOWN,              /* one .md file per note (+ .png files)*/
} OnExportFormat;

/* Told before each note is exported, on the thread that exports: how many
 * are done, of how many, and the caller's data.                             */
typedef void (*on_export_progress_t)(guint done, guint total, gpointer data);

/* ---------------------------------------------------------------------------
 * on_export_notes() — export notes into one folder, each to a file of its
 * own: two with the same title become "Title" and "Title (2)".
 *   db       — the database: a worker's own connection, for more than a few.
 *   ids      — the notes, or NULL for every note not in the Trash.
 *   n_ids    — how many ids.
 *   dest_dir — directory to export into (created if missing).
 *   format   — ON_EXPORT_HTML or ON_EXPORT_MARKDOWN.
 *   progress — optional; told of each note.
 *   data     — handed to progress.
 *   failed   — optional; receives the title (newly allocated) of each note
 *              that could not be read or written, or whose pictures could
 *              not all be written.
 *   out_err  — optional; receives a human-readable error message
 *              (g_free() it) when the return value is < 0.
 * Returns the number of notes exported whole, or -1 on a fatal error.
 * ------------------------------------------------------------------------- */
gint on_export_notes(OnDatabase *db, const gint64 *ids, gsize n_ids,
                     const gchar *dest_dir, OnExportFormat format,
                     on_export_progress_t progress, gpointer data,
                     GPtrArray *failed, gchar **out_err);

#endif /* BLUE_EXPORT_H */
