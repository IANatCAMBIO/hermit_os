/* panel_view.h — the grid's layout, drawing and mouse. */
#pragma once

#import <Cocoa/Cocoa.h>

/* One window in the grid. */
@interface gf_entry : NSObject
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *app_name;
@property (nonatomic, strong) NSImage  *image;
@property (nonatomic, strong) NSImage  *app_icon;   /* drawn beside app_name */
@property (nonatomic, assign) unsigned int window_id;
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, assign) BOOL thumb_loaded;
@property (nonatomic, assign) BOOL unresponsive;
@property (nonatomic, assign) BOOL windowless;
@property (nonatomic, assign) BOOL parent;
@end

/*
 * The buttons a cell can show, left to right. A hidden one leaves no hole: the
 * buttons after it move up.
 */
typedef enum {
    GF_BUTTON_NONE = -1,
    GF_BUTTON_CLOSE,
    GF_BUTTON_TILE,
    GF_BUTTON_CASCADE,
    GF_BUTTON_COUNT,
} gf_button_t;

/* Layout values. Kept as a single struct so drawing and hit-testing agree. */
typedef struct {
    CGFloat margin, gap;
    NSInteger cols;
    CGFloat tile_w, tile_h, cell_h;
    CGFloat top_y;
    NSSize panel;       /* panel size that exactly fits the grid */
} gf_layout_t;

@interface gf_panel_view : NSView
@property (nonatomic, assign) NSInteger selected;
@property (nonatomic, strong) NSArray<gf_entry *> *entries;
@property (nonatomic, strong) NSTrackingArea *tracking_area;
/*
 * Button under the pointer, drawn in its hover color, and the cell it is in.
 * GF_BUTTON_NONE when the pointer is not on a button.
 */
@property (nonatomic, assign) gf_button_t hover_button;
@property (nonatomic, assign) NSInteger hover_index;
/*
 * Layout frozen at show time. Column count and tile size stay fixed for the
 * panel's lifetime so closing a thumbnail reflows the rest up-and-left without
 * recentering or resizing. Replaced on each show.
 */
@property (nonatomic, assign) gf_layout_t grid_layout;
- (void)update_selection:(NSInteger)idx;
@end

/* The least width of a full-size tile, in points; see gf_full_tile_width. */
static const CGFloat min_full_tile_w    = 240;

/* Full tile width on a screen, and the layout of n cells on it. */
CGFloat gf_full_tile_width(NSScreen *screen);
gf_layout_t gf_grid_layout(NSInteger n, NSScreen *screen);
