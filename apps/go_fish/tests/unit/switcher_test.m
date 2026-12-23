/*
 * switcher_test.m — event-ordering tests for the switcher state machine.
 *
 * Links the real src/switcher.m against stub gf_* backend functions, so the
 * state machine can be driven through orderings that are hard to produce by
 * hand on a live desktop. The stubs record what the switcher asked for and let
 * the test decide when an in-flight window snapshot "arrives".
 *
 * The cases that matter are the ones that only became reachable when
 * enumeration moved off the main thread: before that, gf_on_hotkey did not return
 * until the grid was open, so nothing could land between the two.
 *
 * Build and run: make test
 */

#include "../../src/backend.h"
#include "../../src/switcher.h"
#import "test_check.h"

#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * =========================================================================
 * Stub backend — records calls, never touches AX or the UI
 * =========================================================================
 */

static int   g_show_panel_calls    = 0;
static int   g_show_panel_selected = -1;
static int   g_hide_panel_calls    = 0;
static int   g_activate_calls      = 0;
static int   g_activated_pid       = -1;
static int   g_update_sel_calls    = 0;
static int   g_last_update_sel     = -1;
static int   g_release_calls       = 0;
static int   g_focused_pid         = -1;
static int   g_focus_arrange       = -1;

/*
 * The pending snapshot: gf_enumerate_windows_async parks its completion here
 * instead of dispatching, so a test can interleave events before firing it.
 */
static gf_enum_done_t g_pending_done    = nil;
static int            g_enum_calls      = 0;
static int            g_enum_filter_pid = -1;

/*
 * Grid preferences, settable per test. Defaults match a fresh install: MRU
 * order, minimized windows sunk to the end.
 */
static int g_stub_sort_mode      = 0;   /* 0 = MRU, 1 = alphabetical by app */
static int g_stub_minimized_last = 1;

static void
reset_stubs(void)
{
    g_show_panel_calls = 0; g_show_panel_selected = -1;
    g_hide_panel_calls = 0;
    g_activate_calls   = 0; g_activated_pid = -1;
    g_update_sel_calls = 0; g_last_update_sel = -1;
    g_release_calls    = 0;
    g_focused_pid      = -1; g_focus_arrange = -1;
    g_pending_done     = nil;
    g_enum_calls       = 0; g_enum_filter_pid = -1;
    g_stub_sort_mode      = 0;
    g_stub_minimized_last = 1;
}

/*
 * Build a synthetic window list of `n` entries, pid 100+i, as enumeration
 * would hand it back: malloc'd array, strdup'd strings, non-NULL ax_ref so the
 * test can prove the refs are released exactly once.
 */
static gf_window_t *
make_list(int n)
{
    gf_window_t *l = (gf_window_t *)calloc((size_t)n, sizeof(gf_window_t));
    for (int i = 0; i < n; i++) {
        char buf[32];
        snprintf(buf, sizeof buf, "win%d", i);
        l[i].title     = strdup(buf);
        l[i].app_name  = strdup(buf);
        l[i].pid       = 100 + i;
        l[i].window_id = (unsigned int)(1000 + i);
        l[i].z_order   = i;
        l[i].ax_ref    = (void *)(intptr_t)(0x1000 + i); /* opaque, never dereferenced */
    }
    return l;
}

/*
 * A window to synthesize. pid is assigned as 100 + position in the spec array,
 * so a test can identify where an entry landed after sorting by committing on
 * an index and reading back which pid was activated.
 */
typedef struct {
    const char *app;
    const char *title;
    int         minimized;
} spec_t;

static gf_window_t *
make_spec_list(const spec_t *specs, int n)
{
    gf_window_t *l = (gf_window_t *)calloc((size_t)n, sizeof(gf_window_t));
    for (int i = 0; i < n; i++) {
        l[i].title     = strdup(specs[i].title);
        l[i].app_name  = strdup(specs[i].app);
        l[i].pid       = 100 + i;
        l[i].window_id = (unsigned int)(1000 + i);
        l[i].z_order   = i;
        l[i].minimized = specs[i].minimized;
        l[i].ax_ref    = (void *)(intptr_t)(0x1000 + i);
    }
    return l;
}

static void
deliver_specs(const spec_t *specs, int n)
{
    gf_enum_done_t done = g_pending_done;
    g_pending_done = nil;
    if (!done) {
        fprintf(stderr, "  !! deliver_specs() with no snapshot in flight\n");
        exit(1);
    }
    done(make_spec_list(specs, n), n);
}

/* Which pid ended up at `idx` after sorting: select it, commit, read it back. */
static int
pid_at(int idx)
{
    gf_set_selection(idx);
    gf_on_commit();
    return g_activated_pid;
}

/* Fire the parked completion with a fresh n-entry list. */
static void
deliver(int n)
{
    gf_enum_done_t done = g_pending_done;
    g_pending_done = nil;
    if (!done) {
        fprintf(stderr, "  !! deliver() with no snapshot in flight\n");
        exit(1);
    }
    done(make_list(n), n);
}

void
gf_enumerate_windows_async(int filter_pid, gf_enum_done_t done)
{
    g_enum_calls++;
    g_enum_filter_pid = filter_pid;
    g_pending_done = [done copy];
}

gf_window_t *
gf_enumerate_windows(int *out_count, int filter_pid)
{
    (void)filter_pid;
    *out_count = 0;
    return NULL;
}

void
gf_show_panel(void *data, int selected)
{
    g_show_panel_calls++; g_show_panel_selected = selected; free(data);
}
void
gf_update_panel_entries(void *data, int selected)
{
    (void)selected; free(data);
}
void  gf_update_selection(int selected) { g_update_sel_calls++; g_last_update_sel = selected; }
void  gf_hide_panel(void)               { g_hide_panel_calls++; }
void  gf_release(void *ax_ref)          { (void)ax_ref; g_release_calls++; }

void
gf_activate_window(void *ax_ref, int pid, int minimized, int windowless)
{
    (void)ax_ref; (void)minimized; (void)windowless;
    g_activate_calls++; g_activated_pid = pid;
}

/* Panel data is an opaque blob to the switcher; a single malloc suffices. */
void *gf_new_panel_data(int count) { (void)count; return malloc(1); }
void
gf_set_panel_entry(void *data, int idx, const char *title, const char *app_name,
                   void *ax_ref, unsigned int window_id, int minimized, int pid,
                   int unresponsive, int windowless, int parent)
{
    (void)data; (void)idx; (void)title; (void)app_name; (void)ax_ref; (void)window_id;
    (void)minimized; (void)pid; (void)unresponsive; (void)windowless; (void)parent;
}

int  gf_frontmost_pid(void)   { return 4242; }

int  gf_get_sort_mode(void)     { return g_stub_sort_mode; }
int  gf_get_minimized_last(void){ return g_stub_minimized_last; }
int  gf_toggle_sort_mode(void)  { g_stub_sort_mode = !g_stub_sort_mode; return g_stub_sort_mode; }
void gf_close_window(void *ax_ref) { (void)ax_ref; }
void gf_quit_app(int pid)         { (void)pid; }
void gf_focus_app(int pid, gf_arrange_t arrange) { g_focused_pid = pid; g_focus_arrange = arrange; }

/*
 * =========================================================================
 * Assertions
 * =========================================================================
 */

#define CASE(name) do { reset_stubs(); printf("%s\n", (name)); } while (0)

/* Return the switcher to closed state between cases without asserting on it. */
static void
close_switcher(void)
{
    gf_on_cancel();
    if (g_pending_done) { deliver(0); }
    g_pending_done = nil;
}

/*
 * =========================================================================
 * Cases
 * =========================================================================
 */

/* Baseline: the ordinary open. Nothing lands between press and arrival. */
static void
test_plain_open(void)
{
    CASE("open: snapshot arrives with no interleaved events");
    check(gf_on_hotkey(0, 0) == 1, "hotkey is handled");
    check(g_enum_calls == 1, "one snapshot requested");
    check(g_enum_filter_pid == 0, "scope 0 asks for all apps");
    check(g_show_panel_calls == 0, "grid not shown before the list arrives");
    deliver(5);
    check(g_show_panel_calls == 1, "grid shown once on arrival");
    check(g_show_panel_selected == 1, "selection defaults to entry 1");
    close_switcher();
}

/* Cmd+` scopes to the frontmost app; the pid must reach enumeration. */
static void
test_scoped_open(void)
{
    CASE("open: scope 1 passes the frontmost pid through");
    gf_on_hotkey(0, 1);
    check(g_enum_filter_pid == 4242, "frontmost pid forwarded as the filter");
    deliver(3);
    check(g_show_panel_calls == 1, "grid shown");
    close_switcher();
}

/*
 * The regression this whole pending-state block exists to prevent: releasing
 * the hotkey before the snapshot lands used to hit `if (!g_sw_open) return 0`
 * and silently drop the switch.
 */
static void
test_commit_before_arrival(void)
{
    CASE("quick switch: hotkey released before the snapshot arrives");
    gf_on_hotkey(0, 0);
    check(gf_on_commit() == 1, "release is handled, not dropped");
    check(g_activate_calls == 0, "activation deferred until the list exists");
    deliver(5);
    check(g_activate_calls == 1, "window activated on arrival");
    check(g_activated_pid == 101, "activated entry 1 (previously-used window)");
    check(g_show_panel_calls == 0, "grid never shown for a quick switch");
    check(g_hide_panel_calls == 1, "teardown still ran");
    close_switcher();
}

/* A second Tab inside the pending window must move the selection, not vanish. */
static void
test_extra_presses_before_arrival(void)
{
    CASE("open: further Tab presses while the snapshot is in flight");
    gf_on_hotkey(0, 0);
    check(gf_on_hotkey(0, 0) == 1, "second press handled");
    check(gf_on_hotkey(0, 0) == 1, "third press handled");
    check(g_enum_calls == 1, "no duplicate snapshot requested");
    deliver(5);
    check(g_show_panel_selected == 3, "selection advanced 1 -> 3");
    close_switcher();
}

/*
 * Shift+Tab while pending reverses, and the index wraps rather than going
 * negative.
 */
static void
test_shift_press_before_arrival(void)
{
    CASE("open: Shift+Tab while pending reverses and wraps");
    gf_on_hotkey(0, 0);
    gf_on_hotkey(1, 0);   /* back one from entry 1 -> entry 0 */
    gf_on_hotkey(1, 0);   /* back one more -> wraps to the last entry */
    deliver(5);
    check(g_show_panel_selected == 4, "selection wrapped to the last entry");
    close_switcher();
}

/* Escape during the pending window must abandon the snapshot outright. */
static void
test_cancel_before_arrival(void)
{
    CASE("cancel: Escape before the snapshot arrives");
    gf_on_hotkey(0, 0);
    check(gf_on_cancel() == 1, "cancel is handled while pending");
    deliver(5);
    check(g_show_panel_calls == 0, "abandoned snapshot does not open a grid");
    check(g_activate_calls == 0, "and does not activate anything");
    check(g_release_calls == 5, "every AX ref in the dropped list was released");
    close_switcher();
}

/*
 * A cancel followed by a fresh press means two completions are outstanding.
 * Only the newer one may install itself.
 */
static void
test_superseded_snapshot(void)
{
    CASE("generation: a stale completion is dropped, the current one wins");
    gf_on_hotkey(0, 0);
    gf_enum_done_t stale = g_pending_done;
    g_pending_done = nil;
    gf_on_cancel();               /* abandons the first request */

    gf_on_hotkey(0, 0);           /* second request, new generation */
    check(g_enum_calls == 2, "a second snapshot was requested");
    stale(make_list(5), 5);     /* the abandoned one lands late */
    check(g_show_panel_calls == 0, "stale completion ignored");
    deliver(3);
    check(g_show_panel_calls == 1, "current completion still opens the grid");
    check(g_show_panel_selected == 1, "with its own default selection");
    close_switcher();
}

/*
 * An empty desktop: enumeration finds nothing, so no grid and no stuck
 * pending flag — a following press must be able to start over.
 */
static void
test_empty_snapshot(void)
{
    CASE("open: empty snapshot leaves the switcher closed and reusable");
    gf_on_hotkey(0, 0);
    deliver(0);
    check(g_show_panel_calls == 0, "no grid for an empty list");
    check(gf_on_hotkey(0, 0) == 1, "a later press starts a fresh snapshot");
    check(g_enum_calls == 2, "pending flag was cleared, not latched");
    close_switcher();
}

/* Once open, cycling and committing must behave exactly as before the split. */
static void
test_cycle_and_commit_when_open(void)
{
    CASE("open grid: cycle then commit");
    gf_on_hotkey(0, 0);
    deliver(5);
    check(gf_on_hotkey(0, 0) == 1, "Tab while open is handled");
    check(g_update_sel_calls == 1, "selection update pushed to the panel");
    check(g_last_update_sel == 2, "advanced 1 -> 2");
    check(g_enum_calls == 1, "no re-enumeration while open");
    check(gf_on_commit() == 1, "commit handled");
    check(g_activated_pid == 102, "activated the cycled-to window");
    close_switcher();
}

/*
 * The grid's cascade and tile buttons: each closes the grid and focuses the
 * clicked entry's app, not the selected one's, with its own arrangement.
 */
static void
test_focus_buttons(void)
{
    const gf_arrange_t arrangements[] = {GF_ARRANGE_CASCADE, GF_ARRANGE_TILE};
    for (int i = 0; i < 2; i++) {
        CASE("open: cascade / tile button");
        gf_on_hotkey(0, 0);
        deliver(5);
        gf_on_focus(3, arrangements[i]);
        check(g_focused_pid == 103, "clicked entry's app focused");
        check(g_focus_arrange == (int)arrangements[i], "arrangement forwarded");
        check(g_hide_panel_calls == 1, "grid closed");
        check(gf_on_commit() == 0, "a later hotkey release does nothing");
    }
}

/* Nothing in flight and nothing open: these must stay no-ops. */
static void
test_idle_events(void)
{
    CASE("idle: commit and cancel with nothing open");
    check(gf_on_commit() == 0, "commit is a no-op");
    check(gf_on_cancel() == 0, "cancel is a no-op");
    check(g_activate_calls == 0, "nothing activated");
}

/*
 * The "Show minimized windows last" preference was honoured only in MRU order,
 * where it is baked into z_order. Alphabetical order sorts on name alone, so a
 * minimized window kept its alphabetical slot and appeared early in the grid.
 */
static void
test_by_app_sinks_minimized(void)
{
    CASE("sort by app: minimized sinks below live windows when enabled");
    g_stub_sort_mode = 1;
    g_stub_minimized_last = 1;
    /* Alpha would sort first by name; minimized, it must end up last. */
    const spec_t specs[] = {
        { "Alpha", "a", 1 },   /* pid 100, minimized */
        { "Zulu",  "z", 0 },   /* pid 101, live */
    };
    gf_on_hotkey(0, 0);
    deliver_specs(specs, 2);
    check(g_show_panel_calls == 1, "grid shown");
    check(pid_at(0) == 101, "live Zulu takes the first slot");
    close_switcher();

    CASE("sort by app: minimized keeps its alphabetical slot when disabled");
    g_stub_sort_mode = 1;
    g_stub_minimized_last = 0;
    gf_on_hotkey(0, 0);
    deliver_specs(specs, 2);
    check(pid_at(0) == 100, "minimized Alpha sorts by name as before");
    close_switcher();
}

/*
 * Minimized sinks below live windows but stays ahead of the placeholder
 * groups, and ties still fall back to name order.
 */
static void
test_by_app_rank_order(void)
{
    CASE("sort by app: live < minimized < windowless < unresponsive");
    g_stub_sort_mode = 1;
    g_stub_minimized_last = 1;
    const spec_t specs[] = {
        { "Zulu",  "z", 0 },   /* pid 100 live */
        { "Alpha", "a", 1 },   /* pid 101 minimized */
        { "Bravo", "b", 0 },   /* pid 102 live */
        { "Delta", "d", 1 },   /* pid 103 minimized */
    };
    gf_on_hotkey(0, 0);
    deliver_specs(specs, 4);
    check(pid_at(0) == 102, "live Bravo first");
    close_switcher();

    gf_on_hotkey(0, 0);
    deliver_specs(specs, 4);
    check(pid_at(1) == 100, "live Zulu second");
    close_switcher();

    gf_on_hotkey(0, 0);
    deliver_specs(specs, 4);
    check(pid_at(2) == 101, "minimized Alpha third, sunk below both live");
    close_switcher();

    gf_on_hotkey(0, 0);
    deliver_specs(specs, 4);
    check(pid_at(3) == 103, "minimized Delta last, name order within the group");
    close_switcher();
}

/* MRU order must keep working off z_order, untouched by the new rank helper. */
static void
test_mru_sort_uses_zorder(void)
{
    CASE("sort by MRU: order still follows zOrder");
    g_stub_sort_mode = 0;
    g_stub_minimized_last = 1;
    /* z_order is assigned in spec order, so pid 100 stays frontmost regardless
     * of name or minimized state. */
    const spec_t specs[] = {
        { "Zulu",  "z", 1 },   /* pid 100, minimized but z_order 0 */
        { "Alpha", "a", 0 },   /* pid 101 */
    };
    gf_on_hotkey(0, 0);
    deliver_specs(specs, 2);
    check(pid_at(0) == 100, "zOrder wins in MRU mode, not name or minimized");
    close_switcher();
}

int
main(void)
{
    @autoreleasepool {
        test_plain_open();
        test_scoped_open();
        test_commit_before_arrival();
        test_extra_presses_before_arrival();
        test_shift_press_before_arrival();
        test_cancel_before_arrival();
        test_superseded_snapshot();
        test_empty_snapshot();
        test_cycle_and_commit_when_open();
        test_focus_buttons();
        test_idle_events();
        test_by_app_sinks_minimized();
        test_by_app_rank_order();
        test_mru_sort_uses_zorder();

        return check_result();
    }
}
