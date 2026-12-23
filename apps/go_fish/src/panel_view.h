// panel_view.h — the grid's layout, drawing and mouse.
#pragma once

#import <Cocoa/Cocoa.h>

// One window in the grid.
@interface GFEntry : NSObject
@property (nonatomic, copy)   NSString *title;
@property (nonatomic, copy)   NSString *appName;
@property (nonatomic, strong) NSImage  *image;
@property (nonatomic, strong) NSImage  *appIcon;   // drawn beside appName
@property (nonatomic, assign) unsigned int windowID;
@property (nonatomic, assign) int pid;
@property (nonatomic, assign) BOOL minimized;
@property (nonatomic, assign) BOOL thumbLoaded;
@property (nonatomic, assign) BOOL unresponsive;
@property (nonatomic, assign) BOOL windowless;
@property (nonatomic, assign) BOOL parent;
@end

// The buttons a cell can show, left to right. A hidden one leaves no hole: the
// buttons after it move up.
typedef enum {
    GF_BUTTON_NONE = -1,
    GF_BUTTON_CLOSE,
    GF_BUTTON_TILE,
    GF_BUTTON_CASCADE,
    GF_BUTTON_COUNT,
} gf_button_t;

// Layout values. Kept as a single struct so drawing and hit-testing agree.
typedef struct {
    CGFloat margin, gap;
    NSInteger cols;
    CGFloat tileW, tileH, cellH;
    CGFloat topY;
    NSSize panel;       // panel size that exactly fits the grid
} gf_layout_t;

@interface GFPanelView : NSView
@property (nonatomic, assign) NSInteger selected;
@property (nonatomic, strong) NSArray<GFEntry *> *entries;
@property (nonatomic, strong) NSTrackingArea *trackingArea;
// Button under the pointer, drawn in its hover color, and the cell it is in.
// GF_BUTTON_NONE when the pointer is not on a button.
@property (nonatomic, assign) gf_button_t hoverButton;
@property (nonatomic, assign) NSInteger hoverIndex;
// Layout frozen at show time. Column count and tile size stay fixed for the
// panel's lifetime so closing a thumbnail reflows the rest up-and-left without
// recentering or resizing. Replaced on each show.
@property (nonatomic, assign) gf_layout_t gridLayout;
- (void)updateSelection:(NSInteger)idx;
@end

// The least width of a full-size tile, in points; see gf_fullTileWidth.
static const CGFloat kMinFullTileW    = 240;

// Full tile width on a screen, and the layout of n cells on it.
CGFloat gf_fullTileWidth(NSScreen *screen);
gf_layout_t gf_gridLayout(NSInteger n, NSScreen *screen);
