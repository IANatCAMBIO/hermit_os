// prefs.h — the settings, as the running switcher reads them.
#pragma once

#include <stdatomic.h>

// The settings, as the running switcher reads them; prefs.m says what each
// one does. Settings (settings_window.m) writes them and the user defaults.
extern atomic_int gHotkeyModifier;
extern atomic_int gQuickSwitchDelayMs;
extern atomic_int gShowFocusButton;
extern atomic_int gShowTileButton;
extern atomic_int gShowWindowlessApps;
extern atomic_int gMinimizedLast;
extern atomic_int gSortByApp;
extern atomic_int gOverridesEnabled;

// Read them all from the user defaults, and the override rules with them.
void gf_loadPrefs(void);
