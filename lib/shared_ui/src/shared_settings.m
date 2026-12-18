/*
 * shared_settings.m — see shared_settings.h.
 */

#import "shared_settings.h"
#import "shared_ui.h"

#include "shared_look.h"

/*
 * shared_settings_text_w — see shared_settings.h.
 */
CGFloat
shared_settings_text_w(void)
{
    return shared_look_settings_w - 2 * shared_look_settings_margin;
}

/*
 * tile_icon — a full-colour settings icon: a white SF Symbol on a rounded
 * square of one colour, the look of System Settings' icons.
 *
 * Inputs:
 *   symbol — the SF Symbol's name
 *   colour — the square's colour
 *
 * Output:
 *   the image, shared_look_settings_icon square.
 */
static NSImage *
tile_icon(NSString *symbol, NSColor *colour)
{
    CGFloat size = shared_look_settings_icon;
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:shared_look_settings_icon_pt
                                                                                         weight:NSFontWeightMedium];
    NSImage *glyph = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:config];
    NSSize   glyph_size = glyph.size;
    /* The glyph in white: drawn alone, then filled through its own alpha. */
    NSImage *white = [NSImage imageWithSize:glyph_size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [glyph drawInRect:rect];
        [NSColor.whiteColor set];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
        return YES;
    }];
    return [NSImage imageWithSize:NSMakeSize(size, size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [colour set];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:shared_look_settings_icon_r yRadius:shared_look_settings_icon_r] fill];
        [white drawInRect:NSMakeRect((size - glyph_size.width) / 2, (size - glyph_size.height) / 2, glyph_size.width, glyph_size.height)];
        return YES;
    }];
}

/*
 * rows_pane — a section's pane from its rows (see shared_settings.h,
 * init_with_ident:label:symbol:colour:rows:).  A table's scroll view spans
 * the pane; the second and later tables are as tall as the first, and a
 * pane with tables fills its height (the tables hug loosest, so they take
 * what the window has beyond the pane's own height).
 *
 * Inputs:
 *   rows      — the rows
 *   stretches — set to whether the pane has a table
 *
 * Output: the pane.
 */
static NSView *
rows_pane(NSArray<NSView *> *rows, BOOL *stretches)
{
    NSStackView *stack = shared_ui_vstack(rows, shared_look_settings_row_gap);
    stack.edgeInsets = NSEdgeInsetsMake(shared_look_settings_margin, shared_look_settings_margin,
                                        shared_look_settings_margin, shared_look_settings_margin);
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *first_table = nil;
    for (NSView *row in stack.arrangedSubviews) {
        if (![row isKindOfClass:NSScrollView.class]) {
            continue;
        }
        [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-2 * shared_look_settings_margin].active = YES;
        if (first_table != nil) {
            [row.heightAnchor constraintEqualToAnchor:first_table.heightAnchor].active = YES;
        }
        first_table = first_table ?: row;
    }
    if (first_table != nil) {
        stack.distribution = NSStackViewDistributionFill;
    }
    *stretches = first_table != nil;
    shared_ui_use_ui_font(stack);
    return stack;
}

@implementation shared_settings_section

/*
 * init_with_ident:label:symbol:colour:rows: — see shared_settings.h.
 */
- (instancetype)
init_with_ident:(NSString *)ident label:(NSString *)label symbol:(NSString *)symbol
         colour:(NSColor *)colour rows:(NSArray<NSView *> *)rows
{
    BOOL stretches = NO;
    NSView *pane = rows_pane(rows, &stretches);
    return [self init_with_ident:ident label:label symbol:symbol colour:colour pane:pane stretches:stretches];
}

/*
 * init_with_ident:label:symbol:colour:pane:stretches: — see shared_settings.h.
 */
- (instancetype)
init_with_ident:(NSString *)ident label:(NSString *)label symbol:(NSString *)symbol
         colour:(NSColor *)colour pane:(NSView *)pane stretches:(BOOL)stretches
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _ident     = [ident copy];
    _label     = [label copy];
    _tile      = tile_icon(symbol, colour);
    _pane      = pane;
    _stretches = stretches;
    pane.translatesAutoresizingMaskIntoConstraints = NO;
    return self;
}

@end

/*
 * shared_settings_tab — one section in the row under the title: its tile
 * over its label, on a rounded highlight when it is the chosen section or
 * the mouse is over it (pressed, darker), as Mail's settings.  The spacing
 * is the look's, not a toolbar's.  Every tab is as wide as the others, so
 * the icons are evenly spaced; a label wider than that wraps between its
 * words.  To VoiceOver it is a button.
 */
@interface shared_settings_tab : NSView
@property (nonatomic, copy)   NSString *ident;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, weak)   id   target;
@property (nonatomic, assign) SEL  action;
@property (nonatomic, strong) NSImageView *icon;
@property (nonatomic, strong) NSTextField *label;
@end

@implementation shared_settings_tab

/*
 * init_with_section:width: — build the tab.
 *
 * Inputs:
 *   section — the section it chooses
 *   width   — the label's width, every tab's (tab_label_width)
 *
 * Output:
 *   the tab, the label's width plus the highlight's padding wide.
 */
- (instancetype)
init_with_section:(shared_settings_section *)section width:(CGFloat)width
{
    if ((self = [super initWithFrame:NSZeroRect]) == nil) {
        return nil;
    }
    _ident = [section.ident copy];
    _icon  = [NSImageView imageViewWithImage:section.tile];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _label = [NSTextField wrappingLabelWithString:section.label];
    _label.font      = [NSFont systemFontOfSize:NSFont.systemFontSize];
    _label.alignment = NSTextAlignmentCenter;
    _label.preferredMaxLayoutWidth = width;
    _label.translatesAutoresizingMaskIntoConstraints = NO;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_icon];
    [self addSubview:_label];
    [NSLayoutConstraint activateConstraints:@[
        [_icon.topAnchor constraintEqualToAnchor:self.topAnchor constant:shared_look_settings_tab_pad_top],
        [_icon.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_icon.widthAnchor constraintEqualToConstant:shared_look_settings_icon],
        [_icon.heightAnchor constraintEqualToConstant:shared_look_settings_icon],
        [_label.topAnchor constraintEqualToAnchor:_icon.bottomAnchor constant:shared_look_settings_tab_gap],
        [_label.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:shared_look_settings_tab_pad_x],
        [_label.widthAnchor constraintEqualToConstant:width],
        [self.bottomAnchor constraintEqualToAnchor:_label.bottomAnchor constant:shared_look_settings_tab_pad_bottom],
    ]];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    return self;
}

/*
 * setSelected: — the chosen look: the highlight and the accent-coloured
 * label.
 *
 * Inputs:
 *   selected — whether this tab's section is shown
 */
- (void)
setSelected:(BOOL)selected
{
    _selected = selected;
    self.label.textColor = selected ? NSColor.controlAccentColor : NSColor.labelColor;
    self.needsDisplay = YES;
}

/*
 * mouseEntered: — the hover look.
 *
 * Inputs:
 *   event — the event (unused)
 */
- (void)
mouseEntered:(NSEvent *)event
{
    self.hovered = YES;
    self.needsDisplay = YES;
}

/*
 * mouseExited: — back to plain.
 *
 * Inputs:
 *   event — the event (unused)
 */
- (void)
mouseExited:(NSEvent *)event
{
    self.hovered = NO;
    self.needsDisplay = YES;
}

/*
 * mouseDown: — press, and choose the section when the mouse comes up
 * inside, as a button does.
 *
 * Inputs:
 *   event — the mouse-down (unused: the release is read from the queue)
 */
- (void)
mouseDown:(NSEvent *)event
{
    self.pressed = YES;
    self.needsDisplay = YES;
    NSEvent *up = [self.window nextEventMatchingMask:NSEventMaskLeftMouseUp];
    self.pressed = NO;
    self.needsDisplay = YES;
    if (up != nil && NSPointInRect([self convertPoint:up.locationInWindow fromView:nil], self.bounds)) {
        [NSApp sendAction:self.action to:self.target from:self];
    }
}

/*
 * drawRect: — the highlight: faint for the chosen section, stronger under
 * the mouse, strongest pressed; in the label colour, so it suits light and
 * dark.
 *
 * Inputs:
 *   dirty — the area to draw (unused: the whole tab is drawn)
 */
- (void)
drawRect:(NSRect)dirty
{
    CGFloat alpha = self.pressed ? 0.16 : self.hovered ? 0.1 : self.selected ? 0.07 : 0;
    if (alpha > 0) {
        [[NSColor.labelColor colorWithAlphaComponent:alpha] set];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:shared_look_settings_tab_r yRadius:shared_look_settings_tab_r] fill];
    }
}

/*
 * isAccessibilityElement — the tab is one element: a button.
 *
 * Output: YES.
 */
- (BOOL)
isAccessibilityElement
{
    return YES;
}

/*
 * accessibilityRole — a button.
 *
 * Output: NSAccessibilityButtonRole.
 */
- (NSAccessibilityRole)
accessibilityRole
{
    return NSAccessibilityButtonRole;
}

/*
 * accessibilityLabel — the section's label.
 *
 * Output: the label's text.
 */
- (NSString *)
accessibilityLabel
{
    return self.label.stringValue;
}

/*
 * accessibilityPerformPress — choose the section, as a click does.
 *
 * Output: YES.
 */
- (BOOL)
accessibilityPerformPress
{
    [NSApp sendAction:self.action to:self.target from:self];
    return YES;
}

@end

@interface shared_settings_window ()
@property (nonatomic, copy)   NSArray<shared_settings_section *> *sections;
@property (nonatomic, strong) NSArray<shared_settings_tab *> *tabs;     /* the row under the title */
@property (nonatomic, strong) NSView *header;                           /* the row and the line under it */
@property (nonatomic, strong) shared_settings_section *shown;           /* the section in the window */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *pane_heights;   /* a stretching section's content height, as the user last sized it */
@property (nonatomic, assign) CGFloat least_w;                          /* the window's least content width */
@end

@implementation shared_settings_window

/*
 * init — see shared_settings.h.
 */
- (instancetype)
init
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, shared_look_settings_w, 100)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    if ((self = [super initWithWindow:window]) == nil) {
        return nil;
    }
    _pane_heights = [NSMutableDictionary dictionary];
    window.delegate           = self;
    window.tabbingMode        = NSWindowTabbingModeDisallowed;
    window.releasedWhenClosed = NO;
    return self;
}

/*
 * shown_section — see shared_settings.h.
 *
 * Output: the shown section's identifier, or nil.
 */
- (NSString *)
shown_section
{
    return self.shown.ident;
}

/*
 * tab_label_width — every tab's label width: its widest word, so a label
 * wraps only between words, and never narrower than the tile.  Measured
 * as a label (with its own inset), in the tabs' font.
 *
 * Inputs:
 *   sections — the sections
 *
 * Output:
 *   the width in points.
 */
static CGFloat
tab_label_width(NSArray<shared_settings_section *> *sections)
{
    CGFloat width = shared_look_settings_icon;
    for (shared_settings_section *section in sections) {
        for (NSString *word in [section.label componentsSeparatedByString:@" "]) {
            NSTextField *probe = [NSTextField labelWithString:word];
            probe.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
            width = MAX(width, ceil(probe.fittingSize.width));
        }
    }
    return width;
}

/*
 * install_sections: — see shared_settings.h.  The row is centred under the
 * title with a separator beneath, as Mail's settings row is.  NSToolbar's
 * preference style lays its items out from a 32 pt image box with the
 * label overlapping it and a 5 pt highlight, which no API changes, and a
 * title-bar accessory is capped at 36 pt (measured); so the row is the
 * top of the content view, laid out from the look's own metrics.
 */
- (void)
install_sections:(NSArray<shared_settings_section *> *)sections
{
    self.sections = sections;
    NSMutableArray<shared_settings_tab *> *tabs = [NSMutableArray array];
    CGFloat label_w = tab_label_width(sections);
    for (shared_settings_section *section in sections) {
        shared_settings_tab *tab = [[shared_settings_tab alloc] init_with_section:section width:label_w];
        tab.target = self;
        tab.action = @selector(section_chosen:);
        [tabs addObject:tab];
    }
    self.tabs = tabs;
    NSStackView *row = [NSStackView stackViewWithViews:tabs];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment   = NSLayoutAttributeTop;
    row.spacing     = shared_look_settings_tabs_gap;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:row];
    [header addSubview:line];
    NSView *root = self.window.contentView;
    [root addSubview:header];
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:header.topAnchor constant:shared_look_settings_bar_pad],
        [row.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [line.topAnchor constraintEqualToAnchor:row.bottomAnchor constant:shared_look_settings_bar_pad],
        [line.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [header.bottomAnchor constraintEqualToAnchor:line.bottomAnchor],
    ]];
    self.header = header;

    CGFloat least = MAX(shared_look_settings_w, row.fittingSize.width + 2 * shared_look_settings_margin);
    for (shared_settings_section *section in sections) {
        least = MAX(least, section.pane.fittingSize.width);
    }
    self.least_w = ceil(least);
    [self.window setContentSize:NSMakeSize(self.least_w, NSHeight([self.window.contentView frame]))];
    [self show_section:sections.firstObject.ident];
    [self.window center];
}

/*
 * section_chosen: — a tab was clicked: show its section.
 *
 * Inputs:
 *   sender — the tab
 */
- (void)
section_chosen:(shared_settings_tab *)sender
{
    [self show_section:sender.ident];
}

/*
 * show_section: — see shared_settings.h.  The title names the section and
 * its tab is the chosen one.
 */
- (void)
show_section:(NSString *)ident
{
    shared_settings_section *section = nil;
    for (shared_settings_section *candidate in self.sections) {
        if ([candidate.ident isEqualToString:ident]) {
            section = candidate;
        }
    }
    if (section == nil || section == self.shown) {
        return;
    }
    [self.shown.pane removeFromSuperview];
    self.shown = section;
    self.window.title = section.label;
    for (shared_settings_tab *tab in self.tabs) {
        tab.selected = [tab.ident isEqualToString:ident];
    }
    [self fit];

    NSView *root = self.window.contentView;
    NSView *pane = section.pane;
    [root addSubview:pane];
    [NSLayoutConstraint activateConstraints:@[
        [pane.topAnchor constraintEqualToAnchor:self.header.bottomAnchor],
        [pane.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [pane.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        section.stretches ? [pane.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
                          : [pane.bottomAnchor constraintLessThanOrEqualToAnchor:root.bottomAnchor],
    ]];
    [self section_shown:ident];
}

/*
 * fit — see shared_settings.h.  The width stays as the user left it.  A
 * stretching section gets the height the user last gave it (pane_heights),
 * never less than it needs, and can be made taller; any other gets just
 * its own height, and only the window's width can change.  The top edge
 * stays put, as Mail's settings do.
 */
- (void)
fit
{
    shared_settings_section *section = self.shown;
    if (section == nil) {
        return;
    }
    CGFloat least = self.header.fittingSize.height + section.pane.fittingSize.height;
    self.window.contentMinSize = NSMakeSize(self.least_w, least);
    self.window.contentMaxSize = NSMakeSize(CGFLOAT_MAX, section.stretches ? CGFLOAT_MAX : least);
    NSRect frame   = self.window.frame;
    NSRect content = [self.window contentRectForFrameRect:frame];
    content.size.height = section.stretches ? MAX(least, self.pane_heights[section.ident].doubleValue) : least;
    NSRect target = [self.window frameRectForContentRect:content];
    target.origin.y = NSMaxY(frame) - target.size.height;
    [self.window setFrame:target display:YES animate:self.window.visible];
}

/*
 * section_shown: — see shared_settings.h.
 */
- (void)
section_shown:(NSString *)ident
{
}

/*
 * windowDidEndLiveResize: — the user sized the window: a stretching
 * section keeps that height for the next time it is shown.
 *
 * Inputs:
 *   note — the window's notification (unused)
 */
- (void)
windowDidEndLiveResize:(NSNotification *)note
{
    if (self.shown.stretches) {
        self.pane_heights[self.shown.ident] = @([self.window contentRectForFrameRect:self.window.frame].size.height);
    }
}

@end
