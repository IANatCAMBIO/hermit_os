/*
 * switcher.m — the switcher state machine.
 *
 * Owns the window list for the current activation, the selected index, and
 * the open/closed flag. The hotkey handler (Cmd+Tab / Cmd+` / Esc / modifier
 * release) and the panel's mouse handlers call the gf_on_* / gf_set_selection functions
 * declared in switcher.h; those drive the panel through the gf_* functions
 * declared in backend.h.
 *
 * Threading: every entry point runs on the main thread, but we hold g_sw_mu
 * across each one anyway: it is free
 * under no contention. None of the gf_* calls re-enter the switcher, so
 * there's no recursion on the lock.
 *
 * Opening the switcher is the one two-step operation. gf_on_hotkey starts the
 * window snapshot and returns; the list arrives later, on the main thread, via
 * snapshot_arrived. g_sw_open is false for that interval, so the pending-state
 * block below exists to hold the events that land inside it. gf_on_hotkey drops
 * the lock before starting the snapshot, so the completion never contends with
 * the call that scheduled it.
 */

#include "backend.h"
#include "switcher.h"

#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

/*
 * =========================================================================
 * State (guarded by g_sw_mu)
 * =========================================================================
 */

static pthread_mutex_t g_sw_mu = PTHREAD_MUTEX_INITIALIZER;

/*
 * The window list for the live activation. We hold onto the gf_window_t array
 * gf_enumerate_windows hands back (sorted by z_order) rather than copying it
 * into a parallel struct — it already carries everything the switcher needs
 * (ax_ref, pid, window_id, title, app_name, minimized, unresponsive). We own its
 * malloc'd title/app_name strings and its retained axRefs until tear_down.
 */
static gf_window_t *g_sw_list     = NULL;
static int          g_sw_count    = 0;
static int          g_sw_selected = 0;
static bool         g_sw_open     = false;   /* panel is up (mirrors panel.m's g_active) */

/*
 * Pending-snapshot state. Enumeration no longer blocks the main thread, so
 * there is now a window between the opening hotkey press and the list arriving
 * in which the switcher is neither closed nor open. Events that land in it must
 * be remembered rather than dropped: before the split they could not occur at
 * all, because gf_on_hotkey did not return until g_sw_open was true.
 */
static bool         g_sw_pending   = false;   /* snapshot in flight */
static unsigned long long g_sw_gen = 0;       /* bumped to abandon an in-flight snapshot */
static int          g_sw_pend_adv  = 0;       /* net Tab / Shift+Tab presses while pending */
static bool         g_sw_pend_commit = false; /* hotkey released while pending */

/*
 * =========================================================================
 * Helpers (caller holds g_sw_mu)
 * =========================================================================
 */

/*
 * Ascending by z_order — frontmost (smallest) first. z_order values are unique
 * per entry (gf_enumerate_windows increments a counter for every window), so a
 * non-stable sort is fine.
 */
static int
cmp_z_order(const void *a, const void *b)
{
    int za = ((const gf_window_t *)a)->z_order;
    int zb = ((const gf_window_t *)b)->z_order;
    return (za > zb) - (za < zb);
}

/*
 * Rank of the groups that are pinned to the end of the alphabetical grid,
 * ahead of any name comparison. Minimized windows join them only while "Show
 * minimized windows last in the grid" is enabled — the MRU comparator gets
 * that behaviour for free from the z_order bands gf_enumerate_windows assigns,
 * but z_order is exactly what this comparator does not look at, so the
 * preference has to be read directly or it is silently ignored here.
 */
static int
app_sort_rank(const gf_window_t *w)
{
    if (w->unresponsive) return 3;
    if (w->windowless)   return 2;
    if (w->minimized && gf_get_minimized_last()) return 1;
    return 0;
}

/*
 * Alphabetical by app name (case-insensitive), then window title within each
 * app. Pinned-to-the-end groups (see app_sort_rank) come after everything named,
 * in the order minimized, windowless, unresponsive.
 */
static int
cmp_app_name(const void *a, const void *b)
{
    const gf_window_t *wa = (const gf_window_t *)a;
    const gf_window_t *wb = (const gf_window_t *)b;
    int rank_a = app_sort_rank(wa), rank_b = app_sort_rank(wb);
    if (rank_a != rank_b) return rank_a - rank_b;
    int app_cmp = strcasecmp(wa->app_name ? wa->app_name : "", wb->app_name ? wb->app_name : "");
    if (app_cmp != 0) return app_cmp;
    return strcasecmp(wa->title ? wa->title : "", wb->title ? wb->title : "");
}

/*
 * Build the C panel-data blob from the current list. gf_show_panel /
 * gf_update_panel_entries take ownership and free it. gf_set_panel_entry strdup's
 * the strings, so passing our owned pointers is safe.
 */
static void *
build_panel_data(void)
{
    void *data = gf_new_panel_data(g_sw_count);
    for (int i = 0; i < g_sw_count; i++) {
        gf_window_t *w = &g_sw_list[i];
        gf_set_panel_entry(data, i, w->title, w->app_name, w->ax_ref, w->window_id,
                           w->minimized, w->pid, w->unresponsive, w->windowless,
                           w->parent);
    }
    return data;
}

static void
show_panel(void)
{
    if (g_sw_count == 0) return;
    gf_show_panel(build_panel_data(), g_sw_selected);
}

/*
 * In-place entry refresh without resizing/recentering — used after closing a
 * window so the grid doesn't jump.
 */
static void
refresh_panel(void)
{
    if (g_sw_count == 0) return;
    gf_update_panel_entries(build_panel_data(), g_sw_selected);
}

/*
 * Release a window list handed back by enumeration: the retained AX refs and
 * the malloc'd strings, then the array itself. A NULL ax_ref (unresponsive or
 * windowless placeholder, or an entry whose ownership was transferred away on
 * commit) is skipped.
 */
static void
free_window_list(gf_window_t *list, int count)
{
    if (!list) return;
    for (int i = 0; i < count; i++) {
        free(list[i].title);
        free(list[i].app_name);
        if (list[i].ax_ref) gf_release(list[i].ax_ref);
    }
    free(list);
}

/*
 * Release the live list and clear state. The chosen window's ax_ref (on commit)
 * is zeroed by the caller beforehand so it survives into gf_activate_window,
 * which releases it later.
 */
static void
tear_down(void)
{
    gf_hide_panel();
    free_window_list(g_sw_list, g_sw_count);
    g_sw_list  = NULL;
    g_sw_count = 0;
    g_sw_open  = false;
}

/*
 * Activate the selected window and close the switcher. Caller holds g_sw_mu and
 * has checked g_sw_open.
 */
static void
commit_selection(void)
{
    /* Copy the chosen entry, then zero its ax_ref in the list so tear_down
     * doesn't release it — ownership transfers to gf_activate_window, which
     * CFReleases after activating. (tear_down still frees the strings; that's
     * fine, gf_activate_window doesn't touch them.) */
    gf_window_t chosen = g_sw_list[g_sw_selected];
    g_sw_list[g_sw_selected].ax_ref = NULL;
    tear_down();
    gf_activate_window(chosen.ax_ref, chosen.pid, chosen.minimized, chosen.windowless);
}

/*
 * Completion for gf_enumerate_windows_async — runs on the main thread and takes
 * ownership of `list`. `gen` identifies the request; anything but the current
 * generation was abandoned while in flight (cancelled, or superseded by a newer
 * press) and is dropped rather than installed.
 */
static void
snapshot_arrived(unsigned long long gen, gf_window_t *list, int count)
{
    pthread_mutex_lock(&g_sw_mu);
    if (gen != g_sw_gen) {
        free_window_list(list, count);
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    g_sw_pending = false;
    int adv = g_sw_pend_adv, want_commit = g_sw_pend_commit;
    g_sw_pend_adv = 0;
    g_sw_pend_commit = false;

    if (!list || count == 0) {
        free_window_list(list, count);
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    qsort(list, (size_t)count, sizeof(gf_window_t),
          gf_get_sort_mode() ? cmp_app_name : cmp_z_order);
    g_sw_list  = list;
    g_sw_count = count;
    g_sw_open  = true;

    /* The opening press selects entry 1 (the previously-used window); any
     * further presses that arrived while the snapshot was in flight advance
     * from there, so a fast double-Tab lands where the user aimed. */
    int base = (count > 1) ? 1 : 0;
    g_sw_selected = ((base + adv) % count + count) % count;

    if (want_commit) {
        /* Hotkey released before the list arrived: a quick switch. Activate
         * without ever showing the grid — the same outcome the blocking path
         * produced via gf_show_panel's g_quick_switch bail-out. */
        commit_selection();
    } else {
        show_panel();
    }
    pthread_mutex_unlock(&g_sw_mu);
}

/*
 * =========================================================================
 * Event entry points (switcher.h)
 * =========================================================================
 */

int
gf_on_hotkey(int shift, int scope)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open) {
        if (g_sw_pending) {
            /* Snapshot still in flight. Bank the cycle instead of dropping the
             * press; snapshot_arrived applies it to the initial selection. */
            g_sw_pend_adv += shift ? -1 : 1;
            pthread_mutex_unlock(&g_sw_mu);
            return 1;
        }
        int filter_pid = 0;
        if (scope == 1) {
            filter_pid = gf_frontmost_pid();
            if (filter_pid == 0) {
                pthread_mutex_unlock(&g_sw_mu);
                return 0;
            }
        }
        /* The opening press does not cycle — it selects entry 1 — so shift is
         * deliberately ignored here, matching the pre-async behaviour. */
        g_sw_pending     = true;
        g_sw_pend_adv    = 0;
        g_sw_pend_commit = false;
        unsigned long long gen = ++g_sw_gen;
        pthread_mutex_unlock(&g_sw_mu);
        gf_enumerate_windows_async(filter_pid, ^(gf_window_t *list, int count) {
            snapshot_arrived(gen, list, count);
        });
        return 1;
    }
    if (shift) {
        g_sw_selected = (g_sw_selected - 1 + g_sw_count) % g_sw_count;
    } else {
        g_sw_selected = (g_sw_selected + 1) % g_sw_count;
    }
    gf_update_selection(g_sw_selected);
    pthread_mutex_unlock(&g_sw_mu);
    return 1;
}

int
gf_on_commit(void)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open) {
        if (g_sw_pending) {
            /* Released before the list arrived. Defer rather than drop: while
             * enumeration blocked the main thread this ordering was impossible,
             * so returning 0 here would silently swallow every quick switch
             * that beat the snapshot. */
            g_sw_pend_commit = true;
            pthread_mutex_unlock(&g_sw_mu);
            return 1;
        }
        pthread_mutex_unlock(&g_sw_mu);
        return 0;
    }
    commit_selection();
    pthread_mutex_unlock(&g_sw_mu);
    return 1;
}

void
gf_set_selection(int idx)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open) {
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    if (idx < 0 || idx >= g_sw_count || idx == g_sw_selected) {
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    g_sw_selected = idx;
    gf_update_selection(g_sw_selected);
    pthread_mutex_unlock(&g_sw_mu);
}

int
gf_on_cancel(void)
{
    pthread_mutex_lock(&g_sw_mu);
    if (g_sw_pending) {
        /* Abandon the in-flight snapshot: bumping the generation makes
         * snapshot_arrived free the list instead of opening a grid the user
         * has already dismissed. */
        g_sw_gen++;
        g_sw_pending     = false;
        g_sw_pend_adv    = 0;
        g_sw_pend_commit = false;
        pthread_mutex_unlock(&g_sw_mu);
        return 1;
    }
    if (!g_sw_open) {
        pthread_mutex_unlock(&g_sw_mu);
        return 0;
    }
    tear_down();
    pthread_mutex_unlock(&g_sw_mu);
    return 1;
}

void
gf_on_focus(int idx, gf_arrange_t arrange)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open || idx < 0 || idx >= g_sw_count) {
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    int pid = g_sw_list[idx].pid;
    tear_down();
    gf_focus_app(pid, arrange);
    pthread_mutex_unlock(&g_sw_mu);
}

void
gf_toggle_sort(void)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open || g_sw_count == 0) {
        pthread_mutex_unlock(&g_sw_mu);
        return;
    }
    gf_toggle_sort_mode();
    qsort(g_sw_list, (size_t)g_sw_count, sizeof(gf_window_t),
          gf_get_sort_mode() ? cmp_app_name : cmp_z_order);
    g_sw_selected = 0;
    refresh_panel();
    pthread_mutex_unlock(&g_sw_mu);
}

int
gf_on_close(int idx)
{
    pthread_mutex_lock(&g_sw_mu);
    if (!g_sw_open) {
        pthread_mutex_unlock(&g_sw_mu);
        return 0;
    }
    if (idx < 0 || idx >= g_sw_count) {
        pthread_mutex_unlock(&g_sw_mu);
        return 0;
    }
    /* Windowless app placeholders have no window to close, so "closing" one
     * quits the app (like Cmd+Q). Real windows fire the AX close button;
     * gf_close_window retains internally so it's safe to release our reference
     * immediately afterwards. Then free the strings and splice the entry out. */
    if (g_sw_list[idx].windowless) {
        gf_quit_app(g_sw_list[idx].pid);
    } else {
        gf_close_window(g_sw_list[idx].ax_ref);
        gf_release(g_sw_list[idx].ax_ref);
    }
    free(g_sw_list[idx].title);
    free(g_sw_list[idx].app_name);
    memmove(&g_sw_list[idx], &g_sw_list[idx + 1],
            (size_t)(g_sw_count - idx - 1) * sizeof(gf_window_t));
    g_sw_count--;

    if (g_sw_count == 0) {
        tear_down();
        pthread_mutex_unlock(&g_sw_mu);
        return 1;
    }
    if (g_sw_selected > idx) {
        g_sw_selected--;
    } else if (g_sw_selected == idx && g_sw_selected >= g_sw_count) {
        g_sw_selected = g_sw_count - 1;
    }
    refresh_panel();
    pthread_mutex_unlock(&g_sw_mu);
    return 1;
}
