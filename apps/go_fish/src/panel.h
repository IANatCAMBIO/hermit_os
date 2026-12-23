/* panel.h — the grid's window: its entries, showing it, updating it, hiding it. */
#pragma once

#import <Cocoa/Cocoa.h>
#include <stdatomic.h>

@class gf_panel_view;

/* 1 while the grid is on screen. */
extern atomic_int g_active;

/* The grid's view; nil before the first show. Main thread only. */
extern gf_panel_view *g_panel_view;
