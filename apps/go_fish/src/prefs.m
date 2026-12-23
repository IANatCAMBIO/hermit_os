/* prefs.m — the settings, as the running switcher reads them. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "overrides.h"
#import "prefs.h"

/* 0 = Cmd+Tab (default), 1 = Ctrl+Tab. See gf_hotkey_modifiers. */
atomic_int g_hotkey_modifier = 0;

/* Quick-switch delay in milliseconds: 75, 100 (default), or 150. */
atomic_int g_quick_switch_delay_ms = 100;

/* 1 = show the focus (eyeball) button on each grid tile (default on). */
atomic_int g_show_focus_button = 1;

/* 1 = show the ⊞ tile button on each grid tile (default on). */
atomic_int g_show_tile_button = 1;

/* 1 = running regular apps that have no windows get a tile too (default off). */
atomic_int g_show_windowless_apps = 0;

/*
 * 1 = minimized windows sort behind every live window in the grid, however
 * recently they were used (default on). A minimized window is not something
 * the user is looking at, so letting it hold a front rank pushes the windows
 * they can actually see off the first row. Off restores the raw recency rank.
 */
atomic_int g_minimized_last = 1;

/*
 * Sort mode for the grid thumbnail display. 0 = MRU (most-recently-used),
 * 1 = alphabetical by application name.
 */
atomic_int g_sort_by_app = 0;

/* 1 = the title and icon overrides are applied (default off). */
atomic_int g_overrides_enabled = 0;

int
gf_get_sort_mode(void)
{
    return atomic_load(&g_sort_by_app);
}

int
gf_get_minimized_last(void)
{
    return atomic_load(&g_minimized_last);
}

int
gf_toggle_sort_mode(void)
{
    int next = atomic_load(&g_sort_by_app) ? 0 : 1;
    atomic_store(&g_sort_by_app, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO) forKey:@"SortByApp"];
    return next;
}

void
gf_load_prefs(void)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults registerDefaults:@{@"ShowWindowlessApps": @NO,
                                 @"MinimizedLast": @YES,
                                 @"ShowFocusButton": @YES,
                                 @"ShowTileButton": @YES,
                                 @"HotkeyModifier": @0,
                                 @"QuickSwitchDelayMs": @100,
                                 @"OverridesEnabled": @NO,
                                 @"OverrideRules": @[],
                                 @"SortByApp": @NO}];
    atomic_store(&g_overrides_enabled, [defaults boolForKey:@"OverridesEnabled"] ? 1 : 0);
    gf_reload_override_rules();
    atomic_store(&g_show_windowless_apps,
                 [defaults boolForKey:@"ShowWindowlessApps"] ? 1 : 0);
    atomic_store(&g_minimized_last,
                 [defaults boolForKey:@"MinimizedLast"] ? 1 : 0);
    atomic_store(&g_show_focus_button,
                 [defaults boolForKey:@"ShowFocusButton"] ? 1 : 0);
    atomic_store(&g_show_tile_button,
                 [defaults boolForKey:@"ShowTileButton"] ? 1 : 0);
    atomic_store(&g_hotkey_modifier, (int)[defaults integerForKey:@"HotkeyModifier"]);
    atomic_store(&g_quick_switch_delay_ms, (int)[defaults integerForKey:@"QuickSwitchDelayMs"]);
    atomic_store(&g_sort_by_app, [defaults boolForKey:@"SortByApp"] ? 1 : 0);
}
