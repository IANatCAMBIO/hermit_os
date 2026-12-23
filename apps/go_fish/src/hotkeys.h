/* hotkeys.h — Cmd+Tab, Cmd+` and Escape. */
#pragma once

#import <Cocoa/Cocoa.h>
#include <stdatomic.h>

/*
 * The press the current activation began with, and whether its modifier was let
 * go before the grid was drawn; hotkeys.m says how they are used.
 */
extern atomic_int    g_quick_switch;
extern atomic_ullong g_hotkey_press_ns;

/* Monotonic nanoseconds, not counting time asleep. */
uint64_t gf_now_ns(void);

/* Register the switch hotkeys. Once, at launch. */
void gf_install_hotkeys(void);

/* Register them again after the modifier setting changed. */
void gf_register_switch_hotkeys(void);

/* The modifier setting as an index into the choices. */
int gf_hotkey_modifier_index(void);

/* Take Escape while the grid is on screen, and give it back. */
void gf_set_escape_hotkeys(bool on);
