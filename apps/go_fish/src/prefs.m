// prefs.m — the settings, as the running switcher reads them.

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "overrides.h"
#import "prefs.h"

// 0 = Cmd+Tab (default), 1 = Ctrl+Tab. See gf_hotkey_modifiers.
atomic_int gHotkeyModifier = 0;

// Quick-switch delay in milliseconds: 75, 100 (default), or 150.
atomic_int gQuickSwitchDelayMs = 100;

// 1 = show the focus (eyeball) button on each grid tile (default on).
atomic_int gShowFocusButton = 1;

// 1 = show the ⊞ tile button on each grid tile (default on).
atomic_int gShowTileButton = 1;

// 1 = running regular apps that have no windows get a tile too (default off).
atomic_int gShowWindowlessApps = 0;

// 1 = minimized windows sort behind every live window in the grid, however
// recently they were used (default on). A minimized window is not something
// the user is looking at, so letting it hold a front rank pushes the windows
// they can actually see off the first row. Off restores the raw recency rank.
atomic_int gMinimizedLast = 1;

// Sort mode for the grid thumbnail display. 0 = MRU (most-recently-used),
// 1 = alphabetical by application name.
atomic_int gSortByApp = 0;

// 1 = the title and icon overrides are applied (default off).
atomic_int gOverridesEnabled = 0;

int gf_getSortMode(void) {
    return atomic_load(&gSortByApp);
}

int gf_getMinimizedLast(void) {
    return atomic_load(&gMinimizedLast);
}

int gf_toggleSortMode(void) {
    int next = atomic_load(&gSortByApp) ? 0 : 1;
    atomic_store(&gSortByApp, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO) forKey:@"SortByApp"];
    return next;
}

void gf_loadPrefs(void) {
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
    atomic_store(&gOverridesEnabled, [defaults boolForKey:@"OverridesEnabled"] ? 1 : 0);
    gf_reloadOverrideRules();
    atomic_store(&gShowWindowlessApps,
                 [defaults boolForKey:@"ShowWindowlessApps"] ? 1 : 0);
    atomic_store(&gMinimizedLast,
                 [defaults boolForKey:@"MinimizedLast"] ? 1 : 0);
    atomic_store(&gShowFocusButton,
                 [defaults boolForKey:@"ShowFocusButton"] ? 1 : 0);
    atomic_store(&gShowTileButton,
                 [defaults boolForKey:@"ShowTileButton"] ? 1 : 0);
    atomic_store(&gHotkeyModifier, (int)[defaults integerForKey:@"HotkeyModifier"]);
    atomic_store(&gQuickSwitchDelayMs, (int)[defaults integerForKey:@"QuickSwitchDelayMs"]);
    atomic_store(&gSortByApp, [defaults boolForKey:@"SortByApp"] ? 1 : 0);
}
