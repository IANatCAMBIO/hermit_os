/* ===========================================================================
 * app_lifecycle.c — database open policy, service start and shutdown
 * (see app_lifecycle.h)
 * =========================================================================== */

#include "app_lifecycle.h"
#include "action_sync.h"
#include "identity.h"
#include "serialize.h"
#include "shared_lock.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* How often, and how far apart, a busy app lock is tried again before
 * on_app_lock_take answers "busy": long enough for a copy that is quitting
 * to let go of it.                                                         */
#define LOCK_TRIES    10
#define LOCK_RETRY_US (100 * 1000)

/* The app lock's descriptor while this process holds it, or -1.           */
static int app_lock_fd = -1;

/*
 * on_app_lock_take — see app_lifecycle.h.
 */
on_app_lock_result_t
on_app_lock_take(void)
{
    if (app_lock_fd >= 0) {
        return on_app_lock_held;
    }
    char *path = on_paths_data_file(ON_LOCK_FILENAME);
    int   lock = -1;
    for (int i = 0; i < LOCK_TRIES && lock < 0; i++) {
        lock = shared_lock_take(path);
        if (lock < 0 && errno != EWOULDBLOCK) {
            fprintf(stderr, "notes: cannot take the app lock: %s\n",
                    strerror(errno));
            free(path);
            return on_app_lock_failed;
        }
        if (lock < 0) {
            usleep(LOCK_RETRY_US);
        }
    }
    free(path);
    if (lock < 0) {
        return on_app_lock_busy;
    }
    app_lock_fd = lock;
    return on_app_lock_held;
}

/*
 * on_app_db_path — see app_lifecycle.h.
 */
gchar *
on_app_db_path(gchar **err)
{
    char  *module_err = NULL;        /* the shared module's message         */
    char  *path       = shared_db_path(&module_err);
    gchar *out        = g_strdup(path);
    if (path == NULL && err != NULL) {
        *err = g_strdup(module_err != NULL ? module_err : "unknown error");
    }
    free(module_err);
    free(path);
    return out;
}

/*
 * on_app_open_db — see app_lifecycle.h.
 */
gboolean
on_app_open_db(OnApp *app, gchar **err)
{
    gchar *why = NULL;               /* the reason it did not open          */
    app->db = on_db_open_existing(NULL, &why);
    if (app->db == NULL) {
        fprintf(stderr, "notes: could not open the shared database: %s\n",
                why != NULL ? why : "?");
        if (err != NULL) {
            *err = why;
            why  = NULL;
        }
    }
    g_free(why);
    return app->db != NULL;
}

/* The launch check for files no note names: the context, the database it
 * reads and the notes it finds.                                             */
typedef struct {
    OnApp  *app;
    gchar  *path;
    GArray *notes;
} StrayCheck;

/*
 * stray_files_found — back on the main thread: delete the rows no note names
 * (left by a crash), except of a note open by now, whose own close does it.
 *
 * Inputs:
 *   data — the StrayCheck, freed here
 */
static void
stray_files_found(void *data)
{
    StrayCheck *check = data;
    OnApp      *app   = check->app;
    for (guint i = 0; app->db != NULL && i < check->notes->len; i++) {
        gint64 id = g_array_index(check->notes, gint64, i);
        if (app->live_document == NULL || app->live_document(app, id) == NULL)
            on_note_files_sweep(app->db, id);
    }
    g_array_unref(check->notes);
    g_free(check->path);
    g_free(check);
}

/*
 * stray_files_find — on a worker: which notes have such rows.
 *
 * Inputs:
 *   data — the StrayCheck
 */
static void
stray_files_find(void *data)
{
    StrayCheck *check = data;
    OnDatabase *db    = on_db_open_existing(check->path, NULL);
    check->notes = db != NULL ? on_notes_with_stray_files(db) : g_array_new(FALSE, FALSE, sizeof(gint64));
    on_db_close(db);
    shared_main_async(stray_files_found, check);
}

/*
 * on_app_start_services — see app_lifecycle.h.
 */
void
on_app_start_services(OnApp *app)
{
    on_app_status(app, "DB at %s loaded", app->db->path);
    on_note_images_to_files(app->db); /* notes from before version 9, once */
    StrayCheck *check = g_new0(StrayCheck, 1);
    check->app  = app;
    check->path = g_strdup(app->db->path);
    shared_background(stray_files_find, check);
    on_action_sync_start(app);
}

/*
 * on_app_shutdown — see app_lifecycle.h.
 */
gboolean
on_app_shutdown(OnApp *app)
{
    /* Editors first: one that cannot save stops the shutdown with nothing
     * else torn down.                                                      */
    if (app->flush_editors != NULL && !app->flush_editors(app)) {
        return FALSE;
    }
    shared_timer_cancel(app->sync_timer);
    app->sync_timer = 0;
    on_db_close(app->db);            /* NULL-safe                            */
    app->db = NULL;
    if (app_lock_fd >= 0) {          /* last: the database is closed         */
        close(app_lock_fd);
        app_lock_fd = -1;
    }
    return TRUE;
}
