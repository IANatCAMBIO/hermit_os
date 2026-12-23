/* panel_view.m — the grid's layout, drawing and mouse. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "panel_view.h"
#import "prefs.h"
#import "switcher.h"

@implementation gf_entry @end

/*
 * Heights of a cell's bands, top to bottom: the close/focus buttons, the window
 * title, the thumbnail (sized by the layout), then the application name.
 */
static const CGFloat button_band_h = 20;
static const CGFloat title_band_h  = 18;
static const CGFloat app_band_h    = 20;
/* App icon in the application-name band, and the gap between it and the name. */
static const CGFloat app_icon_side = 16;
static const CGFloat app_icon_gap  = 4;
/* Gap between the buttons and the window title below them. */
static const CGFloat button_pad   = 4;
/* Gap between the thumbnail and the band directly above or below it. */
static const CGFloat thumb_pad    = 2;
/* Gap between a cell's buttons, wide enough to prevent misclicks. */
static const CGFloat button_gap   = 14;
/* Everything in a cell's height except the thumbnail itself. */
static const CGFloat cell_bands_h  = button_band_h + button_pad + title_band_h
                                   + app_band_h + 2 * thumb_pad;

/*
 * Sort-toggle geometry. The toggle is a two-segment pill pinned to the panel's
 * bottom-right corner; sort_toggle_inset is its gap from the bottom edge.
 */
static const CGFloat sort_toggle_seg_w = 58;
static const CGFloat sort_toggle_h     = 16;
static const CGFloat sort_toggle_seg_gap = 1;
static const CGFloat sort_toggle_inset = 8;
static const CGFloat sort_toggle_right_inset = 14;

/*
 * How far the selected cell's highlight is outset beyond the cell itself. The
 * halo is the lowest thing a bottom-row tile draws, so it — not the cell edge —
 * is what has to clear the sort toggle.
 */
static const CGFloat selection_halo = 6;

/*
 * gf_grid_bottom_inset — space between the panel's bottom edge and the bottom of
 * the last row of cells.
 *
 * Larger than the plain margin used on the other three sides because the sort
 * toggle lives in this band. Reserves the toggle's own height and inset, the
 * halo the bottom row can draw below its cells, and the same amount again as
 * visual separation between the two.
 *
 * Output:
 *   points to reserve below the grid.
 */
static CGFloat
gf_grid_bottom_inset(void)
{
    return sort_toggle_inset + sort_toggle_h + 2 * selection_halo;
}

/*
 * Full tile width as a share of the screen, and its floor. The shares work out
 * to 240pt on a 1440x900 laptop display. Taking the smaller of the two keeps
 * tiles sensible on ultrawide and portrait displays.
 */
static const CGFloat tiles_per_screen_w = 6;
static const CGFloat tiles_per_screen_h = 3.75;

/*
 * gf_full_tile_width — width of a thumbnail when the grid has room to spare.
 *
 * Inputs:
 *   screen — display the grid opens on; nil gives the minimum
 *
 * Output:
 *   width in points, at least min_full_tile_w.
 */
CGFloat
gf_full_tile_width(NSScreen *screen)
{
    if (!screen) return min_full_tile_w;
    NSSize size = screen.frame.size;
    CGFloat w = floor(MIN(size.width / tiles_per_screen_w,
                          size.height / tiles_per_screen_h));
    return MAX(w, min_full_tile_w);
}

/*
 * gf_grid_layout — lay out an n-entry grid for a screen.
 *
 * Tries every column count and keeps the one with the largest tiles, so a
 * crowded grid spreads across the screen instead of growing tall. Between
 * counts that give the same tile size, the one closest to a slightly landscape
 * grid (about 1.5 columns per row) wins.
 *
 * Inputs:
 *   n      — number of entries
 *   screen — display the grid opens on
 *
 * Output:
 *   the layout, including the panel size that fits it. Tiles are never wider
 *   than gf_full_tile_width, nor narrower than 60pt.
 */
gf_layout_t
gf_grid_layout(NSInteger n, NSScreen *screen)
{
    n = MAX(n, (NSInteger)1);
    gf_layout_t L = { .margin = 24, .gap = 14 };
    NSSize visible  = screen.visibleFrame.size;
    CGFloat inset_h = L.margin + gf_grid_bottom_inset();
    CGFloat avail_w = visible.width  * 0.9  - 2*L.margin;
    CGFloat avail_h = visible.height * 0.85 - inset_h;
    CGFloat full    = gf_full_tile_width(screen);
    NSInteger landscape = MIN(n, (NSInteger)ceil(sqrt((double)n * 1.5)));

    for (NSInteger cols = 1; cols <= n; cols++) {
        NSInteger rows = (n + cols - 1) / cols;
        /* The tighter of the two constraints, so that every row and column
         * fits. tile_h = tile_w * 0.65. */
        CGFloat by_width  = (avail_w - L.gap*(cols-1)) / cols;
        CGFloat by_height = ((avail_h - L.gap*(rows-1)) / rows - cell_bands_h) / 0.65;
        CGFloat tile_w = MAX(floor(MIN(full, MIN(by_width, by_height))), (CGFloat)60);
        if (tile_w > L.tile_w ||
            (tile_w == L.tile_w && labs(cols - landscape) < labs(L.cols - landscape))) {
            L.tile_w = tile_w;
            L.cols   = cols;
        }
    }

    NSInteger rows = (n + L.cols - 1) / L.cols;
    L.tile_h = L.tile_w * 0.65;
    L.cell_h = L.tile_h + cell_bands_h;
    L.panel  = NSMakeSize(2*L.margin + L.cols*L.tile_w + (L.cols-1)*L.gap,
                          inset_h + rows*L.cell_h + (rows-1)*L.gap);
    /* Top-anchored: the first row's top sits at the top margin and rows grow
     * downward. Keeps the grid pinned up-and-left so closing tiles never
     * recenters the survivors. */
    L.top_y = L.panel.height - L.margin;
    return L;
}

@implementation gf_panel_view

- (BOOL)isFlipped { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

/*
 * Image rect for tile i. The app-name band sits below it, the title and button
 * bands above; cell_rect_for_index: covers all of them.
 */
- (NSRect)
image_rect_for_index:(NSInteger)i layout:(gf_layout_t)L
{
    NSInteger row = i / L.cols;
    NSInteger col = i % L.cols;
    CGFloat x = L.margin + col*(L.tile_w + L.gap);
    CGFloat y = L.top_y - (row+1)*L.cell_h - row*L.gap;
    return NSMakeRect(x, y + app_band_h + thumb_pad, L.tile_w, L.tile_h);
}

- (NSRect)
cell_rect_for_index:(NSInteger)i layout:(gf_layout_t)L
{
    NSRect r = [self image_rect_for_index:i layout:L];
    return NSMakeRect(r.origin.x, r.origin.y - app_band_h - thumb_pad,
                      r.size.width, r.size.height + cell_bands_h);
}

/*
 * gf_button_shown — whether cells show a button, per the user's settings.
 *
 * Inputs:
 *   button — the button to ask about
 *
 * Output:
 *   YES if it is drawn and clickable. Close always is.
 */
static BOOL
gf_button_shown(gf_button_t button)
{
    switch (button) {
    case GF_BUTTON_CLOSE:   return YES;
    case GF_BUTTON_TILE:    return atomic_load(&g_show_tile_button) != 0;
    case GF_BUTTON_CASCADE: return atomic_load(&g_show_focus_button) != 0;
    default:                return NO;
    }
}

/*
 * rect_for_button:index:layout: — one button's rect in a cell's button band.
 *
 * Inputs:
 *   button — a button that is shown
 *   i      — cell index
 *   L      — layout the cell is drawn with
 *
 * Output:
 *   The button's square. The gap between buttons narrows on very small cells
 *   so that all of them still fit across the thumbnail.
 */
- (NSRect)
rect_for_button:(gf_button_t)button index:(NSInteger)i layout:(gf_layout_t)L
{
    int slot = 0;
    for (int k = 0; k < (int)button; k++) {
        if (gf_button_shown((gf_button_t)k)) slot++;
    }
    NSRect r = [self image_rect_for_index:i layout:L];
    CGFloat d   = button_band_h - 4;
    CGFloat gap = MIN(button_gap, (L.tile_w - GF_BUTTON_COUNT * d) / (GF_BUTTON_COUNT - 1));
    CGFloat band_y = NSMaxY(r) + thumb_pad + title_band_h + button_pad;
    return NSMakeRect(NSMinX(r) + slot * (d + gap),
                      band_y + (button_band_h - d) / 2, d, d);
}

/*
 * button_at_point:index:layout: — the button of one cell under a point.
 *
 * Inputs:
 *   p — point in view coordinates
 *   i — cell index, or -1 for no cell
 *   L — layout the cell is drawn with
 *
 * Output:
 *   The button, or GF_BUTTON_NONE. Unresponsive placeholders have no buttons.
 */
- (gf_button_t)
button_at_point:(NSPoint)p index:(NSInteger)i layout:(gf_layout_t)L
{
    if (i < 0 || self.entries[i].unresponsive) return GF_BUTTON_NONE;
    for (int k = 0; k < GF_BUTTON_COUNT; k++) {
        gf_button_t button = (gf_button_t)k;
        if (gf_button_shown(button) &&
            NSPointInRect(p, [self rect_for_button:button index:i layout:L])) {
            return button;
        }
    }
    return GF_BUTTON_NONE;
}

/*
 * Bottom-right sort toggle: two segments "Recent" | "By App".
 * 58pt each with 1pt gap; 14pt from right edge (inside corner radius), 8pt from bottom.
 */
static NSRect
gf_sort_toggle_rect(NSRect bounds)
{
    CGFloat total_w = sort_toggle_seg_w * 2 + sort_toggle_seg_gap;
    return NSMakeRect(NSMaxX(bounds) - total_w - sort_toggle_right_inset,
                      sort_toggle_inset, total_w, sort_toggle_h);
}

- (NSInteger)
index_at_point:(NSPoint)p layout:(gf_layout_t)L
{
    NSInteger n = self.entries.count;
    for (NSInteger i = 0; i < n; i++) {
        if (NSPointInRect(p, [self cell_rect_for_index:i layout:L])) return i;
    }
    return -1;
}

- (NSInteger)
index_at_point:(NSPoint)p
{
    return [self index_at_point:p layout:self.grid_layout];
}

/*
 * Dirty just the previous-selected and new-selected cells (plus highlight
 * outset) instead of the whole panel. Cuts hover-driven CPU significantly.
 */
- (void)
update_selection:(NSInteger)idx
{
    NSInteger prev = self.selected;
    if (prev == idx) return;
    self.selected = idx;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.grid_layout;
    if (prev >= 0 && prev < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cell_rect_for_index:prev layout:L], -selection_halo, -selection_halo)];
    }
    if (idx >= 0 && idx < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cell_rect_for_index:idx layout:L], -selection_halo, -selection_halo)];
    }
}

/*
 * Cached drawing attributes — these dictionaries are immutable and used on
 * every draw, so allocating them per frame (with mouseMoved hammering
 * drawRect:) wastes a lot of autoreleased objects.
 */
static NSDictionary *g_title_attrs = nil;
static NSDictionary *g_app_attrs   = nil;
static NSDictionary *g_badge_attrs = nil;
static NSDictionary *g_warn_attrs  = nil;
static void
gf_init_draw_attrs(void)
{
    if (g_title_attrs) return;
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    para.alignment = NSTextAlignmentCenter;
    /* Window titles lose their middle instead: what tells two windows of one
     * app apart is often at the end. */
    NSMutableParagraphStyle *title_para = [para mutableCopy];
    title_para.lineBreakMode = NSLineBreakByTruncatingMiddle;
    g_title_attrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName: [NSColor labelColor],
        NSParagraphStyleAttributeName:  title_para,
    };
    g_app_attrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:11],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
        NSParagraphStyleAttributeName:  para,
    };
    g_badge_attrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
    };
    g_warn_attrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor systemRedColor],
    };
}

/*
 * gf_draw_glyph_button — draw a round dark button with a glyph in it.
 *
 * Inputs:
 *   glyph — the symbol to center in the button
 *   r     — the button's square
 *   color — glyph color
 */
static void
gf_draw_glyph_button(NSString *glyph, NSRect r, NSColor *color)
{
    [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:r.size.width * 0.62],
        (id)kCTForegroundColorAttributeName: (id)color.CGColor,
    };
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
        [[NSAttributedString alloc] initWithString:glyph attributes:attrs]);
    /* Center the shape itself. Its line box has uneven space around it, by an
     * amount that differs from glyph to glyph. */
    CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSaveGState(ctx);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx, NSMidX(r) - CGRectGetMidX(ink),
                                  NSMidY(r) - CGRectGetMidY(ink));
    CTLineDraw(line, ctx);
    CGContextRestoreGState(ctx);
    CFRelease(line);
}

/*
 * color_for_button:index: — symbol color for one button: white, or the button's
 * own color while the pointer is over it.
 *
 * Inputs:
 *   button — the button being drawn
 *   i      — cell index
 *
 * Output:
 *   The color to draw its symbol in.
 */
- (NSColor *)
color_for_button:(gf_button_t)button index:(NSInteger)i
{
    if (button == self.hover_button && i == self.hover_index) {
        switch (button) {
        case GF_BUTTON_CLOSE:   return [NSColor systemRedColor];
        case GF_BUTTON_TILE:    return [NSColor systemBlueColor];
        case GF_BUTTON_CASCADE: return [NSColor systemGreenColor];
        default:                break;
        }
    }
    return [NSColor colorWithWhite:1.0 alpha:0.95];
}

/*
 * gf_draw_app_band — draw the app's icon and name, centered together in the band
 * below a thumbnail. A name too long for the band is truncated; the icon keeps
 * its size.
 *
 * Inputs:
 *   name — application name, may be empty
 *   icon — application icon, or nil to draw the name alone
 *   band — the band's rect
 */
static void
gf_draw_app_band(NSString *name, NSImage *icon, NSRect band)
{
    CGFloat icon_w = icon ? app_icon_side + app_icon_gap : 0;
    NSSize text = [name sizeWithAttributes:g_app_attrs];
    CGFloat text_w = MIN(ceil(text.width), band.size.width - icon_w);
    CGFloat x = round(NSMidX(band) - (icon_w + text_w) / 2);
    if (icon) {
        [icon drawInRect:NSMakeRect(x, NSMidY(band) - app_icon_side / 2,
                                    app_icon_side, app_icon_side)
                fromRect:NSZeroRect
               operation:NSCompositingOperationSourceOver
                fraction:1.0];
    }
    CGFloat text_h = ceil(text.height);
    [name drawInRect:NSMakeRect(x + icon_w, round(NSMidY(band) - text_h / 2), text_w, text_h)
      withAttributes:g_app_attrs];
}

- (void)
drawRect:(NSRect)dirty
{
    NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:14 yRadius:14];
    [[[NSColor windowBackgroundColor] colorWithAlphaComponent:0.92] setFill];
    [bg fill];

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.grid_layout;
    gf_init_draw_attrs();

    for (NSInteger i = 0; i < n; i++) {
        /* Skip cells outside the dirty rect. Combined with cell-scoped dirty
         * marking in update_selection:, this keeps mouseMoved redraws cheap. */
        NSRect outset_cell = NSInsetRect([self cell_rect_for_index:i layout:L], -selection_halo, -selection_halo);
        if (!NSIntersectsRect(outset_cell, dirty)) continue;

        NSRect img_r = [self image_rect_for_index:i layout:L];
        NSRect app_r = NSMakeRect(img_r.origin.x, img_r.origin.y - app_band_h - thumb_pad,
                                  img_r.size.width, app_band_h);
        NSRect title_r = NSMakeRect(img_r.origin.x, NSMaxY(img_r) + thumb_pad,
                                    img_r.size.width, title_band_h);

        gf_entry *e = self.entries[i];

        if (i == self.selected) {
            NSRect hi = NSInsetRect([self cell_rect_for_index:i layout:L], -selection_halo, -selection_halo);
            NSBezierPath *h = [NSBezierPath bezierPathWithRoundedRect:hi xRadius:10 yRadius:10];
            [[[NSColor controlAccentColor] colorWithAlphaComponent:0.55] setFill];
            [h fill];
        }

        if (e.image) {
            NSSize is = e.image.size;
            NSSize ds;
            if (e.thumb_loaded) {
                CGFloat scale = MIN(img_r.size.width/is.width, img_r.size.height/is.height);
                ds = NSMakeSize(is.width*scale, is.height*scale);
            } else {
                CGFloat side = MIN(64.0, MIN(img_r.size.width, img_r.size.height) - 8);
                if (side < 16) side = 16;
                ds = NSMakeSize(side, side);
            }
            NSRect dr = NSMakeRect(img_r.origin.x + (img_r.size.width - ds.width)/2,
                                   img_r.origin.y + (img_r.size.height - ds.height)/2,
                                   ds.width, ds.height);
            [e.image drawInRect:dr fromRect:NSZeroRect
                      operation:NSCompositingOperationSourceOver fraction:e.unresponsive ? 0.7 : 1.0];
            if (e.unresponsive) {
                [@"not responding"
                    drawAtPoint:NSMakePoint(img_r.origin.x+4, img_r.origin.y+4)
                 withAttributes:g_warn_attrs];
            } else if (e.minimized) {
                [@"minimized"
                    drawAtPoint:NSMakePoint(img_r.origin.x+4, img_r.origin.y+4)
                 withAttributes:g_badge_attrs];
            }
        }

        NSString *label = e.title.length > 0 ? e.title : e.app_name;
        if (e.parent) label = [@"★ " stringByAppendingString:label];
        [label drawInRect:title_r withAttributes:g_title_attrs];
        gf_draw_app_band(e.app_name, e.app_icon, app_r);

        /* Buttons: drawn for everything except unresponsive placeholders. */
        if (!e.unresponsive) {
            NSRect close_r = [self rect_for_button:GF_BUTTON_CLOSE index:i layout:L];
            NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:close_r];
            [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
            [circle fill];
            [[self color_for_button:GF_BUTTON_CLOSE index:i] setStroke];
            NSBezierPath *cross = [NSBezierPath bezierPath];
            cross.lineWidth = 1.5;
            cross.lineCapStyle = NSLineCapStyleRound;
            CGFloat pad = close_r.size.width * 0.30;
            [cross moveToPoint:NSMakePoint(NSMinX(close_r) + pad, NSMinY(close_r) + pad)];
            [cross lineToPoint:NSMakePoint(NSMaxX(close_r) - pad, NSMaxY(close_r) - pad)];
            [cross moveToPoint:NSMakePoint(NSMaxX(close_r) - pad, NSMinY(close_r) + pad)];
            [cross lineToPoint:NSMakePoint(NSMinX(close_r) + pad, NSMaxY(close_r) - pad)];
            [cross stroke];

            if (gf_button_shown(GF_BUTTON_TILE)) {
                gf_draw_glyph_button(@"⊞",
                    [self rect_for_button:GF_BUTTON_TILE index:i layout:L],
                    [self color_for_button:GF_BUTTON_TILE index:i]);
            }
            if (gf_button_shown(GF_BUTTON_CASCADE)) {
                gf_draw_glyph_button(@"⧉",
                    [self rect_for_button:GF_BUTTON_CASCADE index:i layout:L],
                    [self color_for_button:GF_BUTTON_CASCADE index:i]);
            }
        }
    }

    /* Sort toggle — bottom-right corner, two segments: "Recent" | "By App". */
    {
        NSRect tr = gf_sort_toggle_rect(b);
        CGFloat seg_w = (tr.size.width - 1) / 2;
        int sort_mode = gf_get_sort_mode();

        /* Outer pill background */
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:tr
                                                             xRadius:tr.size.height / 2
                                                             yRadius:tr.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.12] setFill];
        [pill fill];

        /* Active segment highlight */
        NSRect active_r = NSMakeRect(tr.origin.x + sort_mode * (seg_w + 1),
                                     tr.origin.y, seg_w, tr.size.height);
        NSBezierPath *active_pill = [NSBezierPath bezierPathWithRoundedRect:active_r
                                                                    xRadius:active_r.size.height / 2
                                                                    yRadius:active_r.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.30] setFill];
        [active_pill fill];

        NSString *seg_labels[2] = {@"Recent", @"By App"};
        for (int s = 0; s < 2; s++) {
            NSRect seg_r = NSMakeRect(tr.origin.x + s * (seg_w + 1),
                                      tr.origin.y, seg_w, tr.size.height);
            BOOL isActive = (s == sort_mode);
            NSDictionary *ta = @{
                NSFontAttributeName: [NSFont systemFontOfSize:10],
                NSForegroundColorAttributeName: isActive
                    ? [NSColor secondaryLabelColor]
                    : [NSColor tertiaryLabelColor],
            };
            NSSize ts = [seg_labels[s] sizeWithAttributes:ta];
            [seg_labels[s] drawAtPoint:NSMakePoint(NSMidX(seg_r) - ts.width  / 2,
                                                   NSMidY(seg_r) - ts.height / 2 + 0.5)
                        withAttributes:ta];
        }
    }
}

- (void)
updateTrackingAreas
{
    [super updateTrackingAreas];
    if (self.tracking_area) [self removeTrackingArea:self.tracking_area];
    NSTrackingAreaOptions opts = NSTrackingMouseMoved
                               | NSTrackingMouseEnteredAndExited
                               | NSTrackingActiveAlways
                               | NSTrackingInVisibleRect;
    self.tracking_area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                      options:opts
                                                        owner:self
                                                     userInfo:nil];
    [self addTrackingArea:self.tracking_area];
}

/*
 * move_hover_to:index: — change which button is drawn as hovered, and redraw
 * only the buttons whose look changed.
 *
 * Inputs:
 *   button — button under the pointer, or GF_BUTTON_NONE
 *   i      — the cell it is in; ignored for GF_BUTTON_NONE
 */
- (void)
move_hover_to:(gf_button_t)button index:(NSInteger)i
{
    gf_button_t prev = self.hover_button;
    NSInteger prev_index = self.hover_index;
    if (prev == button && (button == GF_BUTTON_NONE || prev_index == i)) return;
    self.hover_button = button;
    self.hover_index  = i;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.grid_layout;
    if (prev != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rect_for_button:prev index:prev_index layout:L]];
    }
    if (button != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rect_for_button:button index:i layout:L]];
    }
}

/*
 * mouseExited: — clear the button hover when the pointer leaves the panel.
 *
 * Inputs:
 *   e — the exit event (unused)
 */
- (void)
mouseExited:(NSEvent *)e
{
    [self move_hover_to:GF_BUTTON_NONE index:-1];
}

- (void)
mouseMoved:(NSEvent *)e
{
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger idx = [self index_at_point:p];
    [self move_hover_to:[self button_at_point:p index:idx layout:self.grid_layout]
                  index:idx];
    if (idx >= 0 && idx != self.selected) {
        /* Drive selection through the switcher so state stays consistent;
         * it calls back into gf_update_selection to redraw. */
        gf_set_selection((int)idx);
    }
}

- (void)
mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];

    /* Sort toggle hit-test: check before tiles so clicks on the toggle
     * don't fall through to whatever tile happens to be at that position. */
    {
        NSRect tr = gf_sort_toggle_rect(self.bounds);
        if (NSPointInRect(p, tr)) {
            CGFloat seg_w = (tr.size.width - 1) / 2;
            NSRect seg1_r = NSMakeRect(tr.origin.x + seg_w + 1, tr.origin.y, seg_w, tr.size.height);
            int clicked = NSPointInRect(p, seg1_r) ? 1 : 0;
            if (clicked != gf_get_sort_mode()) {
                gf_toggle_sort();
            }
            return;
        }
    }

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.grid_layout;
    NSInteger idx = [self index_at_point:p layout:L];
    if (idx < 0) return;
    /* A click on a button acts on the window; anywhere else commits to it. */
    switch ([self button_at_point:p index:idx layout:L]) {
    case GF_BUTTON_CLOSE:   gf_on_close((int)idx);                     return;
    case GF_BUTTON_TILE:    gf_on_focus((int)idx, GF_ARRANGE_TILE);    return;
    case GF_BUTTON_CASCADE: gf_on_focus((int)idx, GF_ARRANGE_CASCADE); return;
    default:                break;
    }
    gf_set_selection((int)idx);
    gf_on_commit();
}

@end
