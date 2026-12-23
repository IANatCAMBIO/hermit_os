/* prefs.h — the settings, as the running switcher reads them. */
#pragma once

#include <stdatomic.h>

/*
 * The settings, as the running switcher reads them; prefs.m says what each
 * one does. Settings (settings_window.m) writes them and the user defaults.
 */
extern atomic_int g_hotkey_modifier;
extern atomic_int g_quick_switch_delay_ms;
extern atomic_int g_show_focus_button;
extern atomic_int g_show_tile_button;
extern atomic_int g_show_windowless_apps;
extern atomic_int g_minimized_last;
extern atomic_int g_sort_by_app;
extern atomic_int g_overrides_enabled;

/* Read them all from the user defaults, and the override rules with them. */
void gf_load_prefs(void);
