#pragma once

#include <stdint.h>

/*
 * One window's metadata, returned by gf_enumerate_windows.
 * All pointer/string fields are owned by the caller and must be freed:
 *   - title, app_name: free()
 *   - ax_ref: gf_release() (NULL is allowed for unresponsive-app placeholders)
 */
typedef struct {
    int          pid;
    void        *ax_ref;      /* AXUIElementRef, retained (+1); NULL if unresponsive */
    unsigned int window_id;   /* CGWindowID, 0 if unknown */
    char        *title;       /* strdup'd */
    char        *app_name;    /* strdup'd */
    int          minimized;   /* 0 / 1 */
    int          on_screen;   /* 0 / 1 */
    int          z_order;     /* smaller = closer to front */
    int          mru_rank;    /* position in the recency list, 0 = last used;
                               * INT_MAX if never used while go_fish ran */
    int          unresponsive;/* 0 / 1; if 1, ax_ref is NULL and entry is a per-app placeholder */
    int          windowless;  /* 0 / 1; if 1, a running regular app with no windows.
                               * ax_ref is NULL and the entry is a per-app placeholder;
                               * activating just brings the app forward. */
    int          parent;      /* 0 / 1; if 1, the oldest of an app's two or more
                               * windows (lowest CGWindowID), its likely main window */
} gf_window_t;

/* Permissions. */
int  gf_has_accessibility(void);
void gf_prompt_accessibility(void);
int  gf_has_screen_recording(void);
void gf_prompt_screen_recording(void);

/*
 * Lifecycle. The menu-bar icon is the bundle's app_icon.png; without it the
 * status item has no image.
 */
void gf_run(void);

/*
 * Enumeration / release.
 * filter_pid == 0 means all regular apps; otherwise only that pid's windows.
 * Windows on other Spaces are left out; minimized ones and those of hidden
 * apps are listed whichever Space they came from.
 * Both forms must be called on the main thread: the snapshot begins by seeding
 * and reading the MRU list, which is main-thread state.
 *
 * gf_enumerate_windows blocks the caller for the whole AX fan-out. Use it only
 * where blocking is already the shape of the operation (the bulk-arrangement
 * menu actions, which then spend far longer moving windows).
 *
 * gf_enumerate_windows_async runs that fan-out off the main thread and invokes
 * `done` back on the main queue, handing over ownership of the list. Use it on
 * the hotkey path: the hotkey handler and the modifier-release poll both run
 * on the main thread, so blocking it delays the release that signals a quick
 * switch. `list` is NULL and `count` 0 if nothing matched.
 */
typedef void (^gf_enum_done_t)(gf_window_t *list, int count);
gf_window_t *gf_enumerate_windows(int *out_count, int filter_pid);
void         gf_enumerate_windows_async(int filter_pid, gf_enum_done_t done);
void         gf_release(void *ax_ref);

/* PID of the current frontmost application, or 0 if none. */
int          gf_frontmost_pid(void);

/* Panel data builder. gf_show_panel / gf_update_panel_entries take ownership and free it. */
void *gf_new_panel_data(int count);
void  gf_set_panel_entry(void *data, int idx,
                         const char *title, const char *app_name,
                         void *ax_ref, unsigned int window_id,
                         int minimized, int pid, int unresponsive, int windowless,
                         int parent);
void  gf_show_panel(void *data, int selected);
/*
 * In-place entry refresh without resizing/recentering the panel. Used after
 * closing a window so the grid updates without a visible jump.
 */
void  gf_update_panel_entries(void *data, int selected);
void  gf_update_selection(int selected);
void  gf_hide_panel(void);

/*
 * Activation. Brings window + app forward; if on another Space, the system
 * switches Spaces as a side-effect of activating the app. When windowless is 1
 * (a running app with no open windows), also sends the app a reopen Apple event
 * after activating — the same thing a Dock-icon click does — so it creates its
 * default window.
 */
void gf_activate_window(void *ax_ref, int pid, int minimized, int windowless);

/*
 * Close. Presses the target window's AX close button. Caller retains ownership
 * of ax_ref (this function does not release it).
 */
void gf_close_window(void *ax_ref);

/*
 * Quit. Gracefully terminates the app (like Cmd+Q). Used to "close" windowless
 * app placeholders, which have no window to close.
 */
void gf_quit_app(int pid);

/* How gf_focus_app lays out the app's windows. */
typedef enum {
    GF_ARRANGE_CASCADE,   /* overlapping staircase */
    GF_ARRANGE_TILE,      /* side by side, filling the screen */
} gf_arrange_t;

/*
 * Focus app. Minimizes every window not belonging to pid, then unminimizes and
 * arranges pid's windows on the screen under the mouse. Used by the grid's
 * cascade and tile buttons.
 */
void gf_focus_app(int pid, gf_arrange_t arrange);

/*
 * Sort mode for the grid. 0 = MRU (most-recently-used), 1 = alphabetical by app.
 * gf_toggle_sort_mode flips the mode, persists it, and returns the new value.
 */
int gf_get_sort_mode(void);
int gf_toggle_sort_mode(void);

/*
 * Whether "Show minimized windows last in the grid" is enabled. Both sort
 * orders have to honour it, and they read it from different places: MRU order
 * gets it baked into the z_order bands gf_enumerate_windows assigns, while
 * alphabetical order has no z_order to consult and must ask directly.
 */
int gf_get_minimized_last(void);

/*
 * Bulk window arrangement, driven by the menu-bar status item.
 * Both operate on every standard window of every regular app (same filter
 * gf_enumerate_windows uses).
 */
void gf_minimize_all(void);
void gf_cascade_all(void);

/*
 * Login-item management for the "Start at boot" setting. Adds / removes the
 * running binary from the per-user Login Items list (System Settings >
 * General > Login Items) — the same list the "+" button populates. Backed by
 * the LSSharedFileList session list, the only programmatic path that works for
 * a bare binary (SMAppService requires a real .app bundle).
 *   * gf_is_login_item_installed — is the currently-running binary in the list.
 *                               Matches by resolved path, so a stale entry for
 *                               a different binary location (e.g. an old
 *                               dev-build path) reports as not installed; the
 *                               menu reflects whether *this* binary will start
 *                               at boot.
 *   * gf_install_login_item     — add the running binary. Effective on next
 *                               login; we deliberately do not relaunch now.
 *   * gf_uninstall_login_item   — remove the running binary's entry.
 * Return 0 on success, non-zero on failure.
 */
int  gf_is_login_item_installed(void);
int  gf_install_login_item(void);
int  gf_uninstall_login_item(void);
