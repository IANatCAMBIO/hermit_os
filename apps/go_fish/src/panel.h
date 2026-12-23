// panel.h — the grid's window: its entries, showing it, updating it, hiding it.
#pragma once

#import <Cocoa/Cocoa.h>
#include <stdatomic.h>

@class GFPanelView;

// 1 while the grid is on screen.
extern atomic_int gActive;

// The grid's view; nil before the first show. Main thread only.
extern GFPanelView *gPanelView;
