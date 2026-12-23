// panel_view.m — the grid's layout, drawing and mouse.

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "panel_view.h"
#import "prefs.h"
#import "switcher.h"

@implementation GFEntry @end

// Heights of a cell's bands, top to bottom: the close/focus buttons, the window
// title, the thumbnail (sized by the layout), then the application name.
static const CGFloat kButtonBandH = 20;
static const CGFloat kTitleBandH  = 18;
static const CGFloat kAppBandH    = 20;
// App icon in the application-name band, and the gap between it and the name.
static const CGFloat kAppIconSide = 16;
static const CGFloat kAppIconGap  = 4;
// Gap between the buttons and the window title below them.
static const CGFloat kButtonPad   = 4;
// Gap between the thumbnail and the band directly above or below it.
static const CGFloat kThumbPad    = 2;
// Gap between a cell's buttons, wide enough to prevent misclicks.
static const CGFloat kButtonGap   = 14;
// Everything in a cell's height except the thumbnail itself.
static const CGFloat kCellBandsH  = kButtonBandH + kButtonPad + kTitleBandH
                                  + kAppBandH + 2 * kThumbPad;

// Sort-toggle geometry. The toggle is a two-segment pill pinned to the panel's
// bottom-right corner; kSortToggleInset is its gap from the bottom edge.
static const CGFloat kSortToggleSegW  = 58;
static const CGFloat kSortToggleH     = 16;
static const CGFloat kSortToggleSegGap = 1;
static const CGFloat kSortToggleInset = 8;
static const CGFloat kSortToggleRightInset = 14;

// How far the selected cell's highlight is outset beyond the cell itself. The
// halo is the lowest thing a bottom-row tile draws, so it — not the cell edge —
// is what has to clear the sort toggle.
static const CGFloat kSelectionHalo = 6;

/*
 * gf_gridBottomInset — space between the panel's bottom edge and the bottom of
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
static CGFloat gf_gridBottomInset(void) {
    return kSortToggleInset + kSortToggleH + 2 * kSelectionHalo;
}

// Full tile width as a share of the screen, and its floor. The shares work out
// to 240pt on a 1440x900 laptop display. Taking the smaller of the two keeps
// tiles sensible on ultrawide and portrait displays.
static const CGFloat kTilesPerScreenW = 6;
static const CGFloat kTilesPerScreenH = 3.75;

/*
 * gf_fullTileWidth — width of a thumbnail when the grid has room to spare.
 *
 * Inputs:
 *   screen — display the grid opens on; nil gives the minimum
 *
 * Output:
 *   width in points, at least kMinFullTileW.
 */
CGFloat gf_fullTileWidth(NSScreen *screen) {
    if (!screen) return kMinFullTileW;
    NSSize size = screen.frame.size;
    CGFloat w = floor(MIN(size.width / kTilesPerScreenW,
                          size.height / kTilesPerScreenH));
    return MAX(w, kMinFullTileW);
}

/*
 * gf_gridLayout — lay out an n-entry grid for a screen.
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
 *   than gf_fullTileWidth, nor narrower than 60pt.
 */
gf_layout_t gf_gridLayout(NSInteger n, NSScreen *screen) {
    n = MAX(n, (NSInteger)1);
    gf_layout_t L = { .margin = 24, .gap = 14 };
    NSSize visible = screen.visibleFrame.size;
    CGFloat insetH = L.margin + gf_gridBottomInset();
    CGFloat availW = visible.width  * 0.9  - 2*L.margin;
    CGFloat availH = visible.height * 0.85 - insetH;
    CGFloat full   = gf_fullTileWidth(screen);
    NSInteger landscape = MIN(n, (NSInteger)ceil(sqrt((double)n * 1.5)));

    for (NSInteger cols = 1; cols <= n; cols++) {
        NSInteger rows = (n + cols - 1) / cols;
        // The tighter of the two constraints, so that every row and column
        // fits. tileH = tileW * 0.65.
        CGFloat byWidth  = (availW - L.gap*(cols-1)) / cols;
        CGFloat byHeight = ((availH - L.gap*(rows-1)) / rows - kCellBandsH) / 0.65;
        CGFloat tileW = MAX(floor(MIN(full, MIN(byWidth, byHeight))), (CGFloat)60);
        if (tileW > L.tileW ||
            (tileW == L.tileW && labs(cols - landscape) < labs(L.cols - landscape))) {
            L.tileW = tileW;
            L.cols  = cols;
        }
    }

    NSInteger rows = (n + L.cols - 1) / L.cols;
    L.tileH = L.tileW * 0.65;
    L.cellH = L.tileH + kCellBandsH;
    L.panel = NSMakeSize(2*L.margin + L.cols*L.tileW + (L.cols-1)*L.gap,
                         insetH + rows*L.cellH + (rows-1)*L.gap);
    // Top-anchored: the first row's top sits at the top margin and rows grow
    // downward. Keeps the grid pinned up-and-left so closing tiles never
    // recenters the survivors.
    L.topY = L.panel.height - L.margin;
    return L;
}

@implementation GFPanelView

- (BOOL)isFlipped { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }

// Image rect for tile i. The app-name band sits below it, the title and button
// bands above; cellRectForIndex: covers all of them.
- (NSRect)imageRectForIndex:(NSInteger)i layout:(gf_layout_t)L {
    NSInteger row = i / L.cols;
    NSInteger col = i % L.cols;
    CGFloat x = L.margin + col*(L.tileW + L.gap);
    CGFloat y = L.topY - (row+1)*L.cellH - row*L.gap;
    return NSMakeRect(x, y + kAppBandH + kThumbPad, L.tileW, L.tileH);
}

- (NSRect)cellRectForIndex:(NSInteger)i layout:(gf_layout_t)L {
    NSRect r = [self imageRectForIndex:i layout:L];
    return NSMakeRect(r.origin.x, r.origin.y - kAppBandH - kThumbPad,
                      r.size.width, r.size.height + kCellBandsH);
}

/*
 * gf_buttonShown — whether cells show a button, per the user's settings.
 *
 * Inputs:
 *   button — the button to ask about
 *
 * Output:
 *   YES if it is drawn and clickable. Close always is.
 */
static BOOL gf_buttonShown(gf_button_t button) {
    switch (button) {
    case GF_BUTTON_CLOSE:   return YES;
    case GF_BUTTON_TILE:    return atomic_load(&gShowTileButton) != 0;
    case GF_BUTTON_CASCADE: return atomic_load(&gShowFocusButton) != 0;
    default:                return NO;
    }
}

/*
 * rectForButton:index:layout: — one button's rect in a cell's button band.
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
- (NSRect)rectForButton:(gf_button_t)button index:(NSInteger)i layout:(gf_layout_t)L {
    int slot = 0;
    for (int k = 0; k < (int)button; k++) {
        if (gf_buttonShown((gf_button_t)k)) slot++;
    }
    NSRect r = [self imageRectForIndex:i layout:L];
    CGFloat d   = kButtonBandH - 4;
    CGFloat gap = MIN(kButtonGap, (L.tileW - GF_BUTTON_COUNT * d) / (GF_BUTTON_COUNT - 1));
    CGFloat bandY = NSMaxY(r) + kThumbPad + kTitleBandH + kButtonPad;
    return NSMakeRect(NSMinX(r) + slot * (d + gap),
                      bandY + (kButtonBandH - d) / 2, d, d);
}

/*
 * buttonAtPoint:index:layout: — the button of one cell under a point.
 *
 * Inputs:
 *   p — point in view coordinates
 *   i — cell index, or -1 for no cell
 *   L — layout the cell is drawn with
 *
 * Output:
 *   The button, or GF_BUTTON_NONE. Unresponsive placeholders have no buttons.
 */
- (gf_button_t)buttonAtPoint:(NSPoint)p index:(NSInteger)i layout:(gf_layout_t)L {
    if (i < 0 || self.entries[i].unresponsive) return GF_BUTTON_NONE;
    for (int k = 0; k < GF_BUTTON_COUNT; k++) {
        gf_button_t button = (gf_button_t)k;
        if (gf_buttonShown(button) &&
            NSPointInRect(p, [self rectForButton:button index:i layout:L])) {
            return button;
        }
    }
    return GF_BUTTON_NONE;
}

// Bottom-right sort toggle: two segments "Recent" | "By App".
// 58pt each with 1pt gap; 14pt from right edge (inside corner radius), 8pt from bottom.
static NSRect gf_sortToggleRect(NSRect bounds) {
    CGFloat totalW = kSortToggleSegW * 2 + kSortToggleSegGap;
    return NSMakeRect(NSMaxX(bounds) - totalW - kSortToggleRightInset,
                      kSortToggleInset, totalW, kSortToggleH);
}

- (NSInteger)indexAtPoint:(NSPoint)p layout:(gf_layout_t)L {
    NSInteger n = self.entries.count;
    for (NSInteger i = 0; i < n; i++) {
        if (NSPointInRect(p, [self cellRectForIndex:i layout:L])) return i;
    }
    return -1;
}

- (NSInteger)indexAtPoint:(NSPoint)p {
    return [self indexAtPoint:p layout:self.gridLayout];
}

// Dirty just the previous-selected and new-selected cells (plus highlight
// outset) instead of the whole panel. Cuts hover-driven CPU significantly.
- (void)updateSelection:(NSInteger)idx {
    NSInteger prev = self.selected;
    if (prev == idx) return;
    self.selected = idx;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    if (prev >= 0 && prev < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cellRectForIndex:prev layout:L], -kSelectionHalo, -kSelectionHalo)];
    }
    if (idx >= 0 && idx < n) {
        [self setNeedsDisplayInRect:
            NSInsetRect([self cellRectForIndex:idx layout:L], -kSelectionHalo, -kSelectionHalo)];
    }
}

// Cached drawing attributes — these dictionaries are immutable and used on
// every draw, so allocating them per frame (with mouseMoved hammering
// drawRect:) wastes a lot of autoreleased objects.
static NSDictionary *gTitleAttrs    = nil;
static NSDictionary *gAppAttrs      = nil;
static NSDictionary *gBadgeAttrs    = nil;
static NSDictionary *gWarnAttrs     = nil;
static void gf_initDrawAttrs(void) {
    if (gTitleAttrs) return;
    NSMutableParagraphStyle *para = [NSMutableParagraphStyle new];
    para.lineBreakMode = NSLineBreakByTruncatingTail;
    para.alignment = NSTextAlignmentCenter;
    // Window titles lose their middle instead: what tells two windows of one
    // app apart is often at the end.
    NSMutableParagraphStyle *titlePara = [para mutableCopy];
    titlePara.lineBreakMode = NSLineBreakByTruncatingMiddle;
    gTitleAttrs = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName: [NSColor labelColor],
        NSParagraphStyleAttributeName:  titlePara,
    };
    gAppAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:11],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
        NSParagraphStyleAttributeName:  para,
    };
    gBadgeAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
    };
    gWarnAttrs = @{
        NSFontAttributeName:            [NSFont boldSystemFontOfSize:10],
        NSForegroundColorAttributeName: [NSColor systemRedColor],
    };
}

/*
 * gf_drawGlyphButton — draw a round dark button with a glyph in it.
 *
 * Inputs:
 *   glyph — the symbol to center in the button
 *   r     — the button's square
 *   color — glyph color
 */
static void gf_drawGlyphButton(NSString *glyph, NSRect r, NSColor *color) {
    [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:r.size.width * 0.62],
        (id)kCTForegroundColorAttributeName: (id)color.CGColor,
    };
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)
        [[NSAttributedString alloc] initWithString:glyph attributes:attrs]);
    // Center the shape itself. Its line box has uneven space around it, by an
    // amount that differs from glyph to glyph.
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
 * colorForButton:index: — symbol color for one button: white, or the button's
 * own color while the pointer is over it.
 *
 * Inputs:
 *   button — the button being drawn
 *   i      — cell index
 *
 * Output:
 *   The color to draw its symbol in.
 */
- (NSColor *)colorForButton:(gf_button_t)button index:(NSInteger)i {
    if (button == self.hoverButton && i == self.hoverIndex) {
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
 * gf_drawAppBand — draw the app's icon and name, centered together in the band
 * below a thumbnail. A name too long for the band is truncated; the icon keeps
 * its size.
 *
 * Inputs:
 *   name — application name, may be empty
 *   icon — application icon, or nil to draw the name alone
 *   band — the band's rect
 */
static void gf_drawAppBand(NSString *name, NSImage *icon, NSRect band) {
    CGFloat iconW = icon ? kAppIconSide + kAppIconGap : 0;
    NSSize text = [name sizeWithAttributes:gAppAttrs];
    CGFloat textW = MIN(ceil(text.width), band.size.width - iconW);
    CGFloat x = round(NSMidX(band) - (iconW + textW) / 2);
    if (icon) {
        [icon drawInRect:NSMakeRect(x, NSMidY(band) - kAppIconSide / 2,
                                    kAppIconSide, kAppIconSide)
                fromRect:NSZeroRect
               operation:NSCompositingOperationSourceOver
                fraction:1.0];
    }
    CGFloat textH = ceil(text.height);
    [name drawInRect:NSMakeRect(x + iconW, round(NSMidY(band) - textH / 2), textW, textH)
      withAttributes:gAppAttrs];
}

- (void)drawRect:(NSRect)dirty {
    NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:14 yRadius:14];
    [[[NSColor windowBackgroundColor] colorWithAlphaComponent:0.92] setFill];
    [bg fill];

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    gf_initDrawAttrs();

    for (NSInteger i = 0; i < n; i++) {
        // Skip cells outside the dirty rect. Combined with cell-scoped dirty
        // marking in updateSelection:, this keeps mouseMoved redraws cheap.
        NSRect outsetCell = NSInsetRect([self cellRectForIndex:i layout:L], -kSelectionHalo, -kSelectionHalo);
        if (!NSIntersectsRect(outsetCell, dirty)) continue;

        NSRect imgR   = [self imageRectForIndex:i layout:L];
        NSRect appR   = NSMakeRect(imgR.origin.x, imgR.origin.y - kAppBandH - kThumbPad,
                                   imgR.size.width, kAppBandH);
        NSRect titleR = NSMakeRect(imgR.origin.x, NSMaxY(imgR) + kThumbPad,
                                   imgR.size.width, kTitleBandH);

        GFEntry *e = self.entries[i];

        if (i == self.selected) {
            NSRect hi = NSInsetRect([self cellRectForIndex:i layout:L], -kSelectionHalo, -kSelectionHalo);
            NSBezierPath *h = [NSBezierPath bezierPathWithRoundedRect:hi xRadius:10 yRadius:10];
            [[[NSColor controlAccentColor] colorWithAlphaComponent:0.55] setFill];
            [h fill];
        }

        if (e.image) {
            NSSize is = e.image.size;
            NSSize ds;
            if (e.thumbLoaded) {
                CGFloat scale = MIN(imgR.size.width/is.width, imgR.size.height/is.height);
                ds = NSMakeSize(is.width*scale, is.height*scale);
            } else {
                CGFloat side = MIN(64.0, MIN(imgR.size.width, imgR.size.height) - 8);
                if (side < 16) side = 16;
                ds = NSMakeSize(side, side);
            }
            NSRect dr = NSMakeRect(imgR.origin.x + (imgR.size.width - ds.width)/2,
                                   imgR.origin.y + (imgR.size.height - ds.height)/2,
                                   ds.width, ds.height);
            [e.image drawInRect:dr fromRect:NSZeroRect
                      operation:NSCompositingOperationSourceOver fraction:e.unresponsive ? 0.7 : 1.0];
            if (e.unresponsive) {
                [@"not responding"
                    drawAtPoint:NSMakePoint(imgR.origin.x+4, imgR.origin.y+4)
                 withAttributes:gWarnAttrs];
            } else if (e.minimized) {
                [@"minimized"
                    drawAtPoint:NSMakePoint(imgR.origin.x+4, imgR.origin.y+4)
                 withAttributes:gBadgeAttrs];
            }
        }

        NSString *label = e.title.length > 0 ? e.title : e.appName;
        if (e.parent) label = [@"★ " stringByAppendingString:label];
        [label drawInRect:titleR withAttributes:gTitleAttrs];
        gf_drawAppBand(e.appName, e.appIcon, appR);

        // Buttons: drawn for everything except unresponsive placeholders.
        if (!e.unresponsive) {
            NSRect closeR = [self rectForButton:GF_BUTTON_CLOSE index:i layout:L];
            NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:closeR];
            [[NSColor colorWithWhite:0.0 alpha:0.60] setFill];
            [circle fill];
            [[self colorForButton:GF_BUTTON_CLOSE index:i] setStroke];
            NSBezierPath *cross = [NSBezierPath bezierPath];
            cross.lineWidth = 1.5;
            cross.lineCapStyle = NSLineCapStyleRound;
            CGFloat pad = closeR.size.width * 0.30;
            [cross moveToPoint:NSMakePoint(NSMinX(closeR) + pad, NSMinY(closeR) + pad)];
            [cross lineToPoint:NSMakePoint(NSMaxX(closeR) - pad, NSMaxY(closeR) - pad)];
            [cross moveToPoint:NSMakePoint(NSMaxX(closeR) - pad, NSMinY(closeR) + pad)];
            [cross lineToPoint:NSMakePoint(NSMinX(closeR) + pad, NSMaxY(closeR) - pad)];
            [cross stroke];

            if (gf_buttonShown(GF_BUTTON_TILE)) {
                gf_drawGlyphButton(@"⊞",
                    [self rectForButton:GF_BUTTON_TILE index:i layout:L],
                    [self colorForButton:GF_BUTTON_TILE index:i]);
            }
            if (gf_buttonShown(GF_BUTTON_CASCADE)) {
                gf_drawGlyphButton(@"⧉",
                    [self rectForButton:GF_BUTTON_CASCADE index:i layout:L],
                    [self colorForButton:GF_BUTTON_CASCADE index:i]);
            }
        }
    }

    // Sort toggle — bottom-right corner, two segments: "Recent" | "By App".
    {
        NSRect tr = gf_sortToggleRect(b);
        CGFloat segW = (tr.size.width - 1) / 2;
        int sortMode = gf_getSortMode();

        // Outer pill background
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:tr
                                                             xRadius:tr.size.height / 2
                                                             yRadius:tr.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.12] setFill];
        [pill fill];

        // Active segment highlight
        NSRect activeR = NSMakeRect(tr.origin.x + sortMode * (segW + 1),
                                    tr.origin.y, segW, tr.size.height);
        NSBezierPath *activePill = [NSBezierPath bezierPathWithRoundedRect:activeR
                                                                   xRadius:activeR.size.height / 2
                                                                   yRadius:activeR.size.height / 2];
        [[NSColor colorWithWhite:0.5 alpha:0.30] setFill];
        [activePill fill];

        NSString *segLabels[2] = {@"Recent", @"By App"};
        for (int s = 0; s < 2; s++) {
            NSRect segR = NSMakeRect(tr.origin.x + s * (segW + 1),
                                     tr.origin.y, segW, tr.size.height);
            BOOL isActive = (s == sortMode);
            NSDictionary *ta = @{
                NSFontAttributeName: [NSFont systemFontOfSize:10],
                NSForegroundColorAttributeName: isActive
                    ? [NSColor secondaryLabelColor]
                    : [NSColor tertiaryLabelColor],
            };
            NSSize ts = [segLabels[s] sizeWithAttributes:ta];
            [segLabels[s] drawAtPoint:NSMakePoint(NSMidX(segR) - ts.width  / 2,
                                                   NSMidY(segR) - ts.height / 2 + 0.5)
                       withAttributes:ta];
        }
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.trackingArea) [self removeTrackingArea:self.trackingArea];
    NSTrackingAreaOptions opts = NSTrackingMouseMoved
                               | NSTrackingMouseEnteredAndExited
                               | NSTrackingActiveAlways
                               | NSTrackingInVisibleRect;
    self.trackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                     options:opts
                                                       owner:self
                                                    userInfo:nil];
    [self addTrackingArea:self.trackingArea];
}

/*
 * moveHoverTo:index: — change which button is drawn as hovered, and redraw
 * only the buttons whose look changed.
 *
 * Inputs:
 *   button — button under the pointer, or GF_BUTTON_NONE
 *   i      — the cell it is in; ignored for GF_BUTTON_NONE
 */
- (void)moveHoverTo:(gf_button_t)button index:(NSInteger)i {
    gf_button_t prev = self.hoverButton;
    NSInteger prevIndex = self.hoverIndex;
    if (prev == button && (button == GF_BUTTON_NONE || prevIndex == i)) return;
    self.hoverButton = button;
    self.hoverIndex  = i;
    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    if (prev != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rectForButton:prev index:prevIndex layout:L]];
    }
    if (button != GF_BUTTON_NONE) {
        [self setNeedsDisplayInRect:[self rectForButton:button index:i layout:L]];
    }
}

/*
 * mouseExited: — clear the button hover when the pointer leaves the panel.
 *
 * Inputs:
 *   e — the exit event (unused)
 */
- (void)mouseExited:(NSEvent *)e {
    [self moveHoverTo:GF_BUTTON_NONE index:-1];
}

- (void)mouseMoved:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    NSInteger idx = [self indexAtPoint:p];
    [self moveHoverTo:[self buttonAtPoint:p index:idx layout:self.gridLayout]
                index:idx];
    if (idx >= 0 && idx != self.selected) {
        // Drive selection through the switcher so state stays consistent;
        // it calls back into gf_updateSelection to redraw.
        gfSetSelection((int)idx);
    }
}

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];

    // Sort toggle hit-test: check before tiles so clicks on the toggle
    // don't fall through to whatever tile happens to be at that position.
    {
        NSRect tr = gf_sortToggleRect(self.bounds);
        if (NSPointInRect(p, tr)) {
            CGFloat segW = (tr.size.width - 1) / 2;
            NSRect seg1R = NSMakeRect(tr.origin.x + segW + 1, tr.origin.y, segW, tr.size.height);
            int clicked = NSPointInRect(p, seg1R) ? 1 : 0;
            if (clicked != gf_getSortMode()) {
                gfToggleSort();
            }
            return;
        }
    }

    NSInteger n = self.entries.count;
    if (n == 0) return;
    gf_layout_t L = self.gridLayout;
    NSInteger idx = [self indexAtPoint:p layout:L];
    if (idx < 0) return;
    // A click on a button acts on the window; anywhere else commits to it.
    switch ([self buttonAtPoint:p index:idx layout:L]) {
    case GF_BUTTON_CLOSE:   gfOnClose((int)idx);                     return;
    case GF_BUTTON_TILE:    gfOnFocus((int)idx, GF_ARRANGE_TILE);    return;
    case GF_BUTTON_CASCADE: gfOnFocus((int)idx, GF_ARRANGE_CASCADE); return;
    default:                break;
    }
    gfSetSelection((int)idx);
    gfOnCommit();
}

@end
