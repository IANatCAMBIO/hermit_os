/*
 * shared_ui.m — see shared_ui.h.  Most of these are the Files app's
 * util.m helpers, as Notes and Tasks carried them under their own
 * prefixes before they were made one.
 */

#import "shared_ui.h"
#import "shared_tool_panel.h"

/* The app icon is rendered at this many pixels per point: sharp on a Retina
 * display, and still small on a 1x one. */
static const CGFloat icon_scale = 2.0;

/* ── The app ────────────────────────────────────────────────────────────── */

/*
 * shared_ui_app_name — the bundle's name, else the process's.
 * Inputs/output are documented in shared_ui.h.
 */
NSString *
shared_ui_app_name(void)
{
    NSString *name = NSBundle.mainBundle.infoDictionary[@"CFBundleName"];
    return name.length > 0 ? name : NSProcessInfo.processInfo.processName;
}

/* ── Appearance ─────────────────────────────────────────────────────────── */

/*
 * shared_ui_is_dark — dark appearance test.
 * Inputs/output are documented in shared_ui.h.
 */
BOOL
shared_ui_is_dark(NSView *view)
{
    NSAppearanceName match = [view.effectiveAppearance
        bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    return [match isEqualToString:NSAppearanceNameDarkAqua];
}

/*
 * fixed_color — one appearance's colour as an sRGB NSColor.
 *
 * Inputs:
 *   c — the colour
 *
 * Output: the colour.
 */
static NSColor *
fixed_color(shared_rgba_t c)
{
    return [NSColor colorWithSRGBRed:c.r green:c.g blue:c.b alpha:c.a];
}

/*
 * shared_ui_color — appearance-following NSColor for a look colour, one
 * per value.
 * Inputs/output are documented in shared_ui.h.
 */
NSColor *
shared_ui_color(shared_color_t color)
{
    static NSMutableDictionary<NSString *, NSColor *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });

    NSString *key = [NSString stringWithFormat:@"%g,%g,%g,%g/%g,%g,%g,%g",
                     color.light.r, color.light.g, color.light.b, color.light.a,
                     color.dark.r, color.dark.g, color.dark.b, color.dark.a];
    NSColor *known = cache[key];
    if (known) return known;

    NSColor *light = fixed_color(color.light);
    NSColor *dark  = fixed_color(color.dark);
    NSColor *made  = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        NSAppearanceName match = [appearance
            bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
        return [match isEqualToString:NSAppearanceNameDarkAqua] ? dark : light;
    }];
    cache[key] = made;
    return made;
}

/*
 * shared_ui_color_dimmed — a base colour at a strength, kept per pair.
 * Inputs/output are documented in shared_ui.h.
 */
NSColor *
shared_ui_color_dimmed(NSColor *base, int alpha_pct)
{
    if (alpha_pct >= 100) return base;

    static NSMapTable<NSColor *, NSMutableDictionary<NSNumber *, NSColor *> *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMapTable strongToStrongObjectsMapTable]; });

    NSMutableDictionary<NSNumber *, NSColor *> *by_alpha = [cache objectForKey:base];
    if (by_alpha == nil) {
        by_alpha = [NSMutableDictionary dictionary];
        [cache setObject:by_alpha forKey:base];
    }
    NSColor *known = by_alpha[@(alpha_pct)];
    if (known != nil) return known;

    CGFloat strength = alpha_pct / 100.0;
    NSColor *made = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        __block NSColor *resolved = nil;
        [appearance performAsCurrentDrawingAppearance:^{
            NSColor *now = [base colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            resolved = [now colorWithAlphaComponent:now.alphaComponent * strength];
        }];
        return resolved;
    }];
    by_alpha[@(alpha_pct)] = made;
    return made;
}

/* ── Images ─────────────────────────────────────────────────────────────── */

/*
 * cached_image — the image kept under a name and size, made on first use.
 * Glyphs are asked for on every toolbar validation, so each is built once.
 * Bounded by construction: a few dozen names, a handful of sizes.
 *
 * Inputs:
 *   name — the image's name (a symbol name, or the app icon's file name)
 *   size — its size in points
 *   make — builds the image when it is not cached yet; may return nil,
 *          which is not cached
 *
 * Output: the shared image, or nil when `make` could not build it.
 */
static NSImage *
cached_image(NSString *name, CGFloat size, NSImage *(^make)(void))
{
    static NSMutableDictionary<NSString *, NSImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });

    NSString *key   = [NSString stringWithFormat:@"%@@%g", name, size];
    NSImage  *image = cache[key];
    if (!image) {
        image = make();
        if (image) cache[key] = image;
    }
    return image;
}

/*
 * shared_ui_symbol — SF Symbol template image, cached.
 * Inputs/output are documented in shared_ui.h.
 */
NSImage *
shared_ui_symbol(NSString *name, CGFloat points)
{
    return cached_image(name, points, ^NSImage *{
        NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
        if (image && points > 0.0) {
            image = [image imageWithSymbolConfiguration:
                        [NSImageSymbolConfiguration configurationWithPointSize:points
                                                                        weight:NSFontWeightRegular]];
        }
        return image;
    });
}

/*
 * scaled_bitmap — a copy of an image holding ONE bitmap of size x size
 * points at icon_scale, so the full-size source can be let go.
 *
 * Inputs:
 *   source — the image as loaded from the bundle
 *   size   — edge length in points
 *
 * Output: new NSImage, or nil if the bitmap cannot be created.
 */
static NSImage *
scaled_bitmap(NSImage *source, CGFloat size)
{
    NSInteger pixels = (NSInteger)ceil(size * icon_scale);
    NSBitmapImageRep *rep =
        [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                pixelsWide:pixels
                                                pixelsHigh:pixels
                                             bitsPerSample:8
                                           samplesPerPixel:4
                                                  hasAlpha:YES
                                                  isPlanar:NO
                                            colorSpaceName:NSCalibratedRGBColorSpace
                                               bytesPerRow:0
                                              bitsPerPixel:0];
    if (!rep) return nil;
    rep.size = NSMakeSize(size, size);

    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    ctx.imageInterpolation = NSImageInterpolationHigh;
    NSGraphicsContext.currentContext = ctx;
    [source drawInRect:NSMakeRect(0, 0, size, size)
              fromRect:NSZeroRect
             operation:NSCompositingOperationCopy
              fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];

    NSImage *icon = [[NSImage alloc] initWithSize:NSMakeSize(size, size)];
    [icon addRepresentation:rep];
    return icon;
}

/*
 * shared_ui_app_icon — the app's artwork, scaled once and cached.
 * Inputs/output are documented in shared_ui.h.
 */
NSImage *
shared_ui_app_icon(NSString *resource, CGFloat size)
{
    return cached_image(resource, size, ^NSImage *{
        /* Loaded from its file rather than with imageNamed:, which would
         * keep the full-size image in AppKit's named-image cache for good. */
        NSString *path   = [NSBundle.mainBundle pathForResource:resource ofType:nil];
        NSImage  *source = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
        return source ? scaled_bitmap(source, size) : nil;
    });
}

/*
 * shared_ui_image_view — image view created at its final size.
 * Inputs/output are documented in shared_ui.h.
 */
NSImageView *
shared_ui_image_view(NSImage *image, CGFloat width, CGFloat height)
{
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, width, height)];
    view.imageScaling = NSImageScaleProportionallyDown;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view.widthAnchor constraintEqualToConstant:width].active   = YES;
    [view.heightAnchor constraintEqualToConstant:height].active = YES;
    view.image = image;              /* last: the view already has its frame */
    return view;
}

/* ── Dialogs ────────────────────────────────────────────────────────────── */

/*
 * swallow_signal — a signal handler that does nothing: the dispatch source
 * sees the signal.  Not SIG_IGN, which the programs the app starts would
 * inherit.
 *
 * Inputs:
 *   number — the signal (unused)
 */
static void
swallow_signal(int number)
{
    (void)number;
}

/* shared_ui_quit_on_signals — see shared_ui.h.                             */
void
shared_ui_quit_on_signals(void (^quit)(void))
{
    static const int signals[] = { SIGTERM, SIGINT, SIGHUP };
    static dispatch_source_t sources[sizeof signals / sizeof signals[0]];

    for (size_t i = 0; i < sizeof signals / sizeof signals[0]; i++) {
        signal(signals[i], swallow_signal);
        sources[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)signals[i], 0,
                                            dispatch_get_main_queue());
        dispatch_source_set_event_handler(sources[i], quit != nil ? quit : ^{ [NSApp terminate:nil]; });
        dispatch_resume(sources[i]);
    }
}

/*
 * shared_ui_notice — an OK tool panel.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_notice(NSWindow *parent, NSString *title, NSString *message, void (^done)(void))
{
    [SharedToolPanel show_message:title message:message symbol:@"info.circle.fill"
                          buttons:@[@"OK"] destructive:-1 over:parent
                          handler:^(NSInteger index) { (void)index; if (done) done(); }];
}

/*
 * shared_ui_confirm — a Cancel (default) / action tool panel.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_confirm(NSWindow *parent, NSString *title, NSString *message, NSString *action,
                  BOOL destructive, void (^done)(BOOL confirmed))
{
    if (message == nil && destructive) message = @"This cannot be undone.";
    [SharedToolPanel show_message:title message:message
                           symbol:destructive ? @"exclamationmark.triangle.fill"
                                              : @"questionmark.circle.fill"
                          buttons:@[@"Cancel", action]   /* [0] = default (Return) */
                      destructive:destructive ? 1 : -1
                             over:parent
                          handler:^(NSInteger index) { done(index == 1); }];
}

/*
 * shared_ui_pick_path — open or save panel.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_pick_path(SharedPickKind kind, NSString *message, NSString *prompt,
                    NSArray<UTType *> *types, NSString *start_dir, NSString *name, void (^done)(NSString *path))
{
    NSSavePanel *panel;
    if (kind == SharedPickSaveFile) {
        panel = [NSSavePanel savePanel];
    } else {
        NSOpenPanel *open            = [NSOpenPanel openPanel];
        open.canChooseFiles          = kind == SharedPickOpenFile;
        open.canChooseDirectories    = kind == SharedPickFolder;
        open.canCreateDirectories    = kind == SharedPickFolder;
        open.allowsMultipleSelection = NO;
        panel = open;
    }
    panel.message = message;
    panel.prompt  = prompt;
    if (types) panel.allowedContentTypes = types;
    if (start_dir) panel.directoryURL = [NSURL fileURLWithPath:start_dir isDirectory:YES];
    if (name && kind == SharedPickSaveFile) panel.nameFieldStringValue = name;

    done([panel runModal] == NSModalResponseOK ? panel.URL.path : nil);
}

/* ── Windows ────────────────────────────────────────────────────────────── */

/*
 * shared_ui_place_lower_right — a window to a screen's lower-right corner.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_place_lower_right(NSWindow *window, NSScreen *screen)
{
    if (screen == nil) return;

    NSRect area = screen.visibleFrame;
    NSSize size = window.frame.size;
    [window setFrameOrigin:NSMakePoint(
        MAX(NSMaxX(area) - size.width - shared_look_screen_margin, NSMinX(area)),
        MIN(NSMinY(area) + shared_look_screen_margin, NSMaxY(area) - size.height))];
}

/* ── Tag suggestions ────────────────────────────────────────────────────── */

/* The shortest tag name offered by a name inside the title (a shorter one
 * is inside nearly every title), and the shortest title word offered by a
 * tag name containing it.                                                  */
static const NSUInteger tag_match_min_name = 3;
static const NSUInteger tag_match_min_word = 4;

/*
 * title_words — the distinct words of a case-folded title: runs of letters,
 * digits, '_' and '-' at least tag_match_min_word long.
 *
 * Inputs:
 *   folded — the title, case-folded
 *
 * Output: the words.
 */
static NSArray<NSString *> *
title_words(NSString *folded)
{
    NSMutableCharacterSet *word_chars = [NSMutableCharacterSet alphanumericCharacterSet];
    [word_chars addCharactersInString:@"_-"];
    NSMutableOrderedSet<NSString *> *words = [NSMutableOrderedSet orderedSet];
    for (NSString *piece in [folded componentsSeparatedByCharactersInSet:word_chars.invertedSet]) {
        if (piece.length >= tag_match_min_word) [words addObject:piece];
    }
    return words.array;
}

/*
 * shared_ui_title_tag_matches — see shared_ui.h.
 */
NSArray<NSString *> *
shared_ui_title_tag_matches(NSString *title, NSArray<NSString *> *tag_names)
{
    NSString *folded = [title stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil];
    NSArray<NSString *> *words = title_words(folded);
    NSMutableArray<NSString *> *found = [NSMutableArray array];

    for (NSString *name in tag_names) {
        if (found.count >= (NSUInteger)shared_look_tag_suggestions_max) break;
        if (name.length < tag_match_min_name) continue;
        NSString *name_folded = [name stringByFoldingWithOptions:NSCaseInsensitiveSearch locale:nil];
        BOOL match = [folded containsString:name_folded];
        for (NSString *word in words) {
            if (match) break;
            match = [name_folded containsString:word];
        }
        if (match) [found addObject:name];
    }
    return found;
}

/*
 * shared_ui_offer_tags — see shared_ui.h.
 */
void
shared_ui_offer_tags(NSWindow *parent, NSArray<NSString *> *names,
                     void (^done)(NSArray<NSString *> *chosen))
{
    NSStackView *list = [NSStackView stackViewWithViews:@[]];
    list.orientation = NSUserInterfaceLayoutOrientationVertical;
    list.alignment   = NSLayoutAttributeLeading;
    list.spacing     = 6;
    NSMutableArray<NSButton *> *boxes = [NSMutableArray array];
    for (NSString *name in names) {
        NSButton *box = [NSButton checkboxWithTitle:[@"#" stringByAppendingString:name]
                                             target:nil action:NULL];
        box.state = NSControlStateValueOn;
        [list addArrangedSubview:box];
        [boxes addObject:box];
    }

    SharedToolPanel *panel = [SharedToolPanel
        panel_with_title:@"Add Tags" headline:@"Tag this?"
                subtitle:@"Its title matches these existing tags." symbol:@"tag"
                 content:list
                 buttons:@[@"Add Tags", @"Close Without Tags"] destructive:-1
                 handler:^NSString *(NSInteger index) {
        NSMutableArray<NSString *> *chosen = [NSMutableArray array];
        for (NSUInteger i = 0; index == 0 && i < boxes.count; i++) {
            if (boxes[i].state == NSControlStateValueOn) [chosen addObject:names[i]];
        }
        if (done) done(chosen);
        return nil;
    }];
    [panel show_over:parent];
}

/*
 * shared_ui_pane_item — a split-view item around a view.
 * Inputs/output are documented in shared_ui.h.
 */
NSSplitViewItem *
shared_ui_pane_item(NSView *view, CGFloat min_width)
{
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = view;
    NSSplitViewItem *item = [NSSplitViewItem splitViewItemWithViewController:controller];
    item.minimumThickness = min_width;
    return item;
}

@implementation SharedSplitController

/*
 * splitViewDidResizeSubviews: — a divider moved: report each side pane's
 * width, unless it is collapsed (its width is then no width) or narrower
 * than its least width (a layout pass before the window has its size).
 *
 * Inputs:
 *   note — the notification
 */
- (void)
splitViewDidResizeSubviews:(NSNotification *)note
{
    [super splitViewDidResizeSubviews:note];
    if (!self.width_changed) return;
    NSSplitViewItem *fill = nil;              /* the pane that absorbs resizes */
    for (NSSplitViewItem *item in self.splitViewItems) {
        if (fill == nil || item.holdingPriority < fill.holdingPriority) fill = item;
    }
    [self.splitViewItems enumerateObjectsUsingBlock:^(NSSplitViewItem *item, NSUInteger i, BOOL *stop) {
        if (item == fill || item.collapsed) return;
        NSInteger width = (NSInteger)round(NSWidth(item.viewController.view.frame));
        if (width >= item.minimumThickness) self.width_changed((NSInteger)i, width);
    }];
}

@end

/* ── Controls ───────────────────────────────────────────────────────────── */

/*
 * SharedStatusLabel — a status bar's label (shared_ui_status_label): its
 * own class so that shared_ui_use_ui_font can tell it apart, and so it can
 * count its messages for shared_ui_status_show.
 */
@interface SharedStatusLabel : NSTextField
@property (nonatomic, assign) NSUInteger message_id;   /* bumped by every message: only the latest one's fade clears the label */
@end

@implementation SharedStatusLabel
@end

/*
 * shared_ui_status_label — a status bar label, centred on its capitals.
 * Inputs/output are documented in shared_ui.h.
 */
NSTextField *
shared_ui_status_label(NSView *bar, NSLayoutYAxisAnchor *middle, NSTextAlignment alignment)
{
    SharedStatusLabel *label = [SharedStatusLabel labelWithString:@""];
    label.font          = [NSFont systemFontOfSize:shared_look_status_font];
    label.textColor     = NSColor.secondaryLabelColor;
    label.alignment     = alignment;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [bar addSubview:label];
    /* y grows downward for anchors: the baseline sits half a cap height
     * below the middle, so the capitals straddle it. */
    [label.firstBaselineAnchor constraintEqualToAnchor:middle
                                              constant:round(label.font.capHeight / 2.0)].active = YES;
    return label;
}

/*
 * shared_ui_status_show — a status message, steady or passing.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_status_show(NSTextField *label, NSString *message, BOOL fade)
{
    label.stringValue = message ?: @"";
    /* Through the animator even at once: a value set so replaces a fade in
     * progress, where a plain assignment would be drawn over by the fade's
     * remaining frames. */
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.0;
        label.animator.alphaValue = 1.0;
    } completionHandler:nil];
    if (![label isKindOfClass:SharedStatusLabel.class]) return;
    SharedStatusLabel *status     = (SharedStatusLabel *)label;
    NSUInteger         message_id = ++status.message_id;
    if (!fade || label.stringValue.length == 0) return;
    __weak SharedStatusLabel *weak_label = status;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(shared_look_status_hold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SharedStatusLabel *held = weak_label;
        if (held == nil || held.message_id != message_id) return;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = shared_look_status_fade;
            held.animator.alphaValue = 0.0;
        } completionHandler:^{
            SharedStatusLabel *faded = weak_label;
            if (faded == nil || faded.message_id != message_id) return;
            faded.stringValue = @"";
            faded.alphaValue  = 1.0;
        }];
    });
}

/*
 * shared_ui_use_ui_font — the apps' text size under a view.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_use_ui_font(NSView *root)
{
    if ([root isKindOfClass:NSTableView.class]) return;         /* cells set their own fonts */
    if ([root isKindOfClass:SharedStatusLabel.class]) return;   /* so do the status bars     */
    NSFontManager *fm = NSFontManager.sharedFontManager;
    if ([root isKindOfClass:NSControl.class]) {
        NSControl *c = (NSControl *)root;
        if (c.font) c.font = [fm convertFont:c.font toSize:shared_look_ui_font];
        BOOL labelled = [c isKindOfClass:NSButton.class] && ((NSButton *)c).title.length > 0;
        BOOL editable = [c isKindOfClass:NSTextField.class] && ((NSTextField *)c).editable;
        if (labelled || editable || [c isKindOfClass:NSPopUpButton.class] || [c isKindOfClass:NSStepper.class])
            c.controlSize = NSControlSizeSmall;
    } else if ([root isKindOfClass:NSTextView.class]) {
        NSTextView *t = (NSTextView *)root;
        if (t.font) t.font = [fm convertFont:t.font toSize:shared_look_ui_font];
    }
    for (NSView *v in root.subviews) shared_ui_use_ui_font(v);
}

/*
 * vetted_selection — the selection a click on one row would make, after
 * the delegate's say.
 *
 * Inputs:
 *   table — the table
 *   row   — the clicked row, >= 0
 *
 * Output: the rows to select; empty when the delegate refuses.
 */
static NSIndexSet *
vetted_selection(NSTableView *table, NSInteger row)
{
    NSIndexSet *rows = [NSIndexSet indexSetWithIndex:(NSUInteger)row];
    id          d    = table.delegate;
    if ([d respondsToSelector:@selector(selectionShouldChangeInTableView:)] &&
        ![d selectionShouldChangeInTableView:table]) return [NSIndexSet indexSet];
    if ([d respondsToSelector:@selector(tableView:selectionIndexesForProposedSelection:)])
        return [d tableView:table selectionIndexesForProposedSelection:rows];
    if ([d respondsToSelector:@selector(tableView:shouldSelectRow:)] &&
        ![d tableView:table shouldSelectRow:row]) return [NSIndexSet indexSet];
    return rows;
}

/*
 * shared_ui_select_on_mouse_down — select the clicked row before super
 * tracks.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_select_on_mouse_down(NSTableView *table, NSEvent *event)
{
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand |
                                                       NSEventModifierFlagShift |
                                                       NSEventModifierFlagControl);
    NSInteger row = [table rowAtPoint:[table convertPoint:event.locationInWindow fromView:nil]];
    if (mods != 0 || event.clickCount != 1 || row < 0 || [table isRowSelected:row]) return;
    NSView *hit = [table hitTest:[table.superview convertPoint:event.locationInWindow fromView:nil]];
    if ([hit isKindOfClass:NSButton.class]) return;
    NSIndexSet *rows = vetted_selection(table, row);
    if (rows.count > 0) [table selectRowIndexes:rows byExtendingSelection:NO];
}

/*
 * shared_ui_reload_keeping_selection — reload, then select the same items.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_reload_keeping_selection(NSTableView *table, NSArray *before, NSArray *after)
{
    NSMutableSet *selected = [NSMutableSet set];
    [table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        if (row < before.count) [selected addObject:before[row]];
    }];
    [table reloadData];
    [table selectRowIndexes:[after indexesOfObjectsPassingTest:^BOOL(id key, NSUInteger row, BOOL *stop) {
        return [selected containsObject:key];
    }] byExtendingSelection:NO];
}

/*
 * activation_is_key — is this key event Return or keypad Enter, with no
 * Command, Option or Control?
 *
 * Inputs:
 *   event — a key-down event
 *
 * Output: YES for an activating key.
 */
static BOOL
activation_is_key(NSEvent *event)
{
    NSEventModifierFlags mods = event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl);
    NSString *chars = event.charactersIgnoringModifiers;
    if (mods != 0 || chars.length != 1) return NO;
    unichar c = [chars characterAtIndex:0];
    return c == '\r' || c == NSEnterCharacter;
}

@implementation SharedTable

/*
 * viewDidMoveToSuperview — in a scroll view, watch the clip view's bounds:
 * a pane resized under a table wider than it places the fill column
 * again.
 */
- (void)
viewDidMoveToSuperview
{
    [super viewDidMoveToSuperview];
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSViewBoundsDidChangeNotification object:nil];
    if ([self.superview isKindOfClass:NSClipView.class]) {
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(clip_changed:)
                                                   name:NSViewBoundsDidChangeNotification
                                                 object:self.superview];
    }
}

/*
 * clip_changed: — the clip view scrolled or was resized: a table now wider
 * than the pane is fitted to it again.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
clip_changed:(NSNotification *)note
{
    if (NSWidth(self.frame) > NSWidth(self.superview.bounds) + 0.5) shared_ui_place_fill_column(self);
}

/*
 * dealloc — stop watching the clip view.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * mouseDown: — a plain click selects its row at once
 * (shared_ui_select_on_mouse_down); NSTableView then tracks the click as
 * usual (drags, double-clicks).
 *
 * Inputs:
 *   event — the mouse event
 */
- (void)
mouseDown:(NSEvent *)event
{
    shared_ui_select_on_mouse_down(self, event);
    [super mouseDown:event];
}

/*
 * keyDown: — Return or Enter with a selection sends the doubleAction;
 * every other key goes to NSTableView.
 *
 * Inputs:
 *   event — the key event
 */
- (void)
keyDown:(NSEvent *)event
{
    if (activation_is_key(event) && self.selectedRowIndexes.count > 0 && self.doubleAction) {
        _by_key = YES;
        [self sendAction:self.doubleAction to:self.target];
        _by_key = NO;
        return;
    }
    [super keyDown:event];
}

@end

/*
 * shared_ui_activated_rows — the rows a doubleAction applies to.
 * Inputs/output are documented in shared_ui.h.
 */
NSIndexSet *
shared_ui_activated_rows(SharedTable *table)
{
    if (table.by_key) return table.selectedRowIndexes;
    if (table.clickedRow >= 0) return [NSIndexSet indexSetWithIndex:(NSUInteger)table.clickedRow];
    return [NSIndexSet indexSet];         /* a double-click on empty space */
}

/*
 * text_width — a text's width in the apps' list font, remembered: the
 * same dates and labels recur across rows and refreshes.
 *
 * Inputs:
 *   text — the text, not empty
 *
 * Output: the width in points.
 */
static CGFloat
text_width(NSString *text)
{
    static NSMutableDictionary<NSString *, NSNumber *> *widths;
    static NSDictionary<NSAttributedStringKey, id>     *attrs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        widths = [NSMutableDictionary dictionary];
        attrs  = @{ NSFontAttributeName: [NSFont systemFontOfSize:shared_look_ui_font] };
    });
    NSNumber *known = widths[text];
    if (known != nil) return known.doubleValue;
    CGFloat width = [text sizeWithAttributes:attrs].width;
    widths[text]  = @(width);
    return width;
}

/*
 * shared_ui_fitted_width — see shared_ui.h.  Measured text is rounded up:
 * a label a fraction of a point too narrow truncates.
 */
CGFloat
shared_ui_fitted_width(NSTableView *table, NSTableColumn *column,
             NSString *(^text)(NSTableColumn *column, NSInteger row))
{
    NSInteger rows   = MIN(table.numberOfRows, (NSInteger)shared_look_fit_rows_max);
    CGFloat   widest = 0.0;
    for (NSInteger row = 0; row < rows; row++) {
        NSString *cell = text(column, row);
        if (cell.length) widest = MAX(widest, text_width(cell));
    }
    CGFloat cell_w  = ceil(widest) + 2.0 * (shared_look_label_inset + shared_look_cell_pad_h);
    NSFont *bold    = [NSFontManager.sharedFontManager convertFont:column.headerCell.font
                                                       toHaveTrait:NSBoldFontMask];
    CGFloat title_w = ceil([column.title sizeWithAttributes:@{ NSFontAttributeName: bold }].width);
    CGFloat header_w = title_w + shared_look_header_fit_pad +
                       (column.sortDescriptorPrototype ? shared_look_sort_indicator_w : 0.0);
    return MAX(column.minWidth, MAX(cell_w, header_w));
}

/*
 * place_fill_column — the fill column takes what is left of the room;
 * short of room, the fitted columns give back first.
 *
 * Inputs:
 *   table — the table
 *   room  — the pane's width, more than 0
 */
static void
place_fill_column(NSTableView *table, CGFloat room)
{
    CGFloat        gap    = table.intercellSpacing.width;
    NSTableColumn *fill   = nil;
    CGFloat        others = 0.0;
    NSMutableArray<NSTableColumn *> *fitted = [NSMutableArray array];
    for (NSTableColumn *c in table.tableColumns) {
        if (c.hidden) continue;
        if (c.resizingMask & NSTableColumnAutoresizingMask) {
            fill = c;
            continue;
        }
        if (c.resizingMask != NSTableColumnNoResizing) [fitted addObject:c];
        others += c.width + gap;
    }
    /* A table of one autoresizing column (a sidebar) is NSTableView's own
     * to size: only a table with fitted columns is placed here. */
    if (fill == nil || fitted.count == 0) return;
    CGFloat deficit = others + gap + fill.minWidth - room;
    for (NSTableColumn *c in fitted.reverseObjectEnumerator) {
        if (deficit <= 0.0) break;
        CGFloat give = MIN(deficit, c.width - c.minWidth);
        if (give <= 0.0) continue;
        c.width -= give;
        others  -= give;
        deficit -= give;
    }
    fill.width = MAX(fill.minWidth, room - others - gap);
}

/*
 * fit_columns — the fit itself.
 *
 * Inputs:
 *   table, full, text — shared_ui_fit_columns'
 *   retry — YES to try once more on the next turn of the run loop when the
 *           table has no room yet (a table that never gets any — not on
 *           screen — must not be asked forever: the next refresh fits it)
 */
static void
fit_columns(NSTableView *table, BOOL full, NSString *(^text)(NSTableColumn *column, NSInteger row),
            BOOL retry)
{
    CGFloat room = table.enclosingScrollView.contentSize.width;
    if (room <= 0.0) {
        if (retry) dispatch_async(dispatch_get_main_queue(), ^{ fit_columns(table, full, text, NO); });
        return;
    }
    for (NSTableColumn *c in table.tableColumns) {
        if (c.hidden || c.resizingMask == NSTableColumnNoResizing ||
            (c.resizingMask & NSTableColumnAutoresizingMask)) continue;
        CGFloat w = shared_ui_fitted_width(table, c, text);
        if (full || w > c.width) c.width = w;
    }
    place_fill_column(table, room);
}

/*
 * shared_ui_fit_columns — see shared_ui.h.
 */
void
shared_ui_fit_columns(NSTableView *table, BOOL full,
                      NSString *(^text)(NSTableColumn *column, NSInteger row))
{
    fit_columns(table, full, text, YES);
}

/*
 * shared_ui_place_fill_column — see shared_ui.h.
 */
void
shared_ui_place_fill_column(NSTableView *table)
{
    CGFloat room = table.enclosingScrollView.contentSize.width;
    if (room > 0.0) place_fill_column(table, room);
}

@implementation SharedFlippedView

/*
 * isFlipped — y grows downward.
 *
 * Output: YES.
 */
- (BOOL)
isFlipped
{
    return YES;
}

@end

/*
 * shared_ui_spacer — a stack view's room-taker.
 * Output is documented in shared_ui.h.
 */
NSView *
shared_ui_spacer(void)
{
    NSView *spacer = [[NSView alloc] initWithFrame:NSZeroRect];
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    [spacer setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                       forOrientation:NSLayoutConstraintOrientationVertical];
    return spacer;
}

/*
 * shared_ui_vstack — a flush-left column.
 * Inputs and output are documented in shared_ui.h.
 */
NSStackView *
shared_ui_vstack(NSArray<NSView *> *views, CGFloat spacing)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment   = NSLayoutAttributeLeading;
    stack.spacing     = spacing;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}

/*
 * shared_ui_indented — a view moved right in a column.
 * Inputs and output are documented in shared_ui.h.
 */
NSView *
shared_ui_indented(NSView *view, CGFloat inset)
{
    NSStackView *stack = [NSStackView stackViewWithViews:@[view]];
    stack.edgeInsets = NSEdgeInsetsMake(0, inset, 0, 0);
    return stack;
}

/*
 * shared_ui_pin_edges — four edges on another view's.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_pin_edges(NSView *view, NSView *to)
{
    [NSLayoutConstraint activateConstraints:@[
        [view.topAnchor      constraintEqualToAnchor:to.topAnchor],
        [view.bottomAnchor   constraintEqualToAnchor:to.bottomAnchor],
        [view.leadingAnchor  constraintEqualToAnchor:to.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:to.trailingAnchor],
    ]];
}

/*
 * shared_ui_heading — a bold heading.
 * Inputs/output are documented in shared_ui.h.
 */
NSTextField *
shared_ui_heading(NSString *text)
{
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont boldSystemFontOfSize:shared_look_ui_font];
    return label;
}

/*
 * shared_ui_note — wrapped secondary text.
 * Inputs/output are documented in shared_ui.h.
 */
NSTextField *
shared_ui_note(NSString *text, CGFloat width)
{
    NSTextField *label = [NSTextField wrappingLabelWithString:text ?: @""];
    label.font                    = [NSFont systemFontOfSize:shared_look_ui_font];
    label.textColor               = NSColor.secondaryLabelColor;
    label.selectable              = NO;
    label.preferredMaxLayoutWidth = width;
    return label;
}

@implementation shared_link_button

/*
 * updateTrackingAreas — one cursor-update area over the whole word.
 * A tracking area rather than a cursor rect: cursor rects are the key
 * window's, and a link in a floating panel or an inactive window would
 * show no hand until it was clicked, which is the click the hand is there
 * to invite. NSTrackingInVisibleRect leaves the area to AppKit as the
 * view moves or resizes, and a hidden view is sent no mouse events, so a
 * link that comes and goes needs nothing further.
 */
- (void)
updateTrackingAreas
{
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) {
        if (area.owner == self) [self removeTrackingArea:area];
    }
    [self addTrackingArea:[[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingCursorUpdate | NSTrackingActiveAlways |
                     NSTrackingInVisibleRect
               owner:self
            userInfo:nil]];
}

/*
 * cursorUpdate: — the pointing hand while the mouse is over the word.
 *
 * Inputs:
 *   event — the cursor-update event
 */
- (void)
cursorUpdate:(NSEvent *)event
{
    [NSCursor.pointingHandCursor set];
}

@end

/*
 * shared_ui_link — a styled link button.
 * Inputs/output are documented in shared_ui.h.
 */
NSButton *
shared_ui_link(NSString *title, id target, SEL action)
{
    NSButton *button = [shared_link_button buttonWithTitle:@"" target:target action:action];
    button.bordered        = NO;
    button.attributedTitle = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSForegroundColorAttributeName: shared_ui_color(shared_look_link),
        NSFontAttributeName:            [NSFont systemFontOfSize:shared_look_ui_font],
    }];
    return button;
}

/*
 * shared_ui_copy_link — a "copy" link.
 * Inputs/output are documented in shared_ui.h.
 */
NSButton *
shared_ui_copy_link(id target, SEL action)
{
    return shared_ui_link(@"copy", target, action);
}

/*
 * shared_ui_select_radio — one radio of a group on.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_select_radio(NSArray<NSButton *> *group, NSButton *chosen)
{
    for (NSButton *b in group) b.state = b == chosen ? NSControlStateValueOn : NSControlStateValueOff;
}

/*
 * SharedEmojiEditor — the field editor of the emoji slot: a click in it
 * opens the emoji picker.  The editor, not the field, is the view under
 * a click once the slot is editing, and Edit Tag focuses the slot as it
 * opens, so the field's own mouseDown: would never see the click; a
 * click on an idle slot is forwarded to the editor by NSTextField and
 * lands here too.
 */
@interface SharedEmojiEditor : NSTextView
@end

@implementation SharedEmojiEditor

/*
 * mouseDown: — the click as usual (NSTextView tracks it to the release),
 * then what is there is selected so that the chosen emoji replaces it,
 * and the system's emoji picker opens over the slot.
 *
 * Inputs:
 *   event — the mouse-down
 */
- (void)
mouseDown:(NSEvent *)event
{
    [super mouseDown:event];
    [self selectAll:nil];
    [NSApp orderFrontCharacterPalette:nil];
}

@end

/*
 * SharedEmojiField — the emoji slot behind shared_ui_emoji_field: a text
 * field that keeps one character and opens the emoji picker when clicked
 * (SharedEmojiEditor).
 *
 * In its compact form (the one Ctrl+Cmd+Space shows) the picker closes
 * itself once an emoji is chosen; the slot then ends its edit, so the
 * expanded Character Viewer window, which has no API to close it, types
 * nowhere until the slot is clicked again.
 */
@interface SharedEmojiField : NSTextField
@property (nonatomic, strong) SharedEmojiEditor *editor;   /* its field editor, kept across edits:
                                                            * the control holds its editor unretained */
@end

/*
 * SharedEmojiCell — the slot's cell: it edits in the slot's
 * SharedEmojiEditor.
 */
@interface SharedEmojiCell : NSTextFieldCell
@end

@implementation SharedEmojiCell

/*
 * fieldEditorForView: — the slot's editor, made on the first edit.
 *
 * Inputs:
 *   view — the slot
 *
 * Output: the editor.
 */
- (NSTextView *)
fieldEditorForView:(NSView *)view
{
    SharedEmojiField *field = (SharedEmojiField *)view;
    if (field.editor == nil) {
        field.editor             = [[SharedEmojiEditor alloc] initWithFrame:NSZeroRect];
        field.editor.fieldEditor = YES;
    }
    return field.editor;
}

@end

@implementation SharedEmojiField

/*
 * cellClass — the slot's cell, for its field editor.
 *
 * Output: SharedEmojiCell.
 */
+ (Class)
cellClass
{
    return SharedEmojiCell.class;
}

/*
 * textDidChange: — keep only the last character entered, then give up the
 * keyboard.
 *
 * "Character" is a composed sequence: an emoji with a skin tone or a flag
 * is several code points and must stay whole.  Editing ends once there is
 * a character, so that Return then goes to the panel's default button,
 * not into the slot.  That happens on the next run-loop pass: ending an
 * edit from inside the editor's own change notification re-enters it.
 *
 * Inputs:
 *   note — NSTextDidChangeNotification; its object is the field editor
 */
- (void)
textDidChange:(NSNotification *)note
{
    NSText   *editor = note.object;
    NSString *text   = editor.string;

    if (text.length > 0) {
        NSRange last = [text rangeOfComposedCharacterSequenceAtIndex:text.length - 1];
        if (last.location > 0) editor.string = [text substringWithRange:last];

        __weak SharedEmojiField *ws = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            SharedEmojiField *s = ws;
            if (s.currentEditor) [s.window makeFirstResponder:nil];
        });
    }
    [super textDidChange:note];
}

@end

/*
 * shared_ui_emoji_field — the emoji slot, filled in.
 * Inputs/output are documented in shared_ui.h.
 */
NSTextField *
shared_ui_emoji_field(NSString *emoji)
{
    SharedEmojiField *field = [[SharedEmojiField alloc] initWithFrame:NSZeroRect];
    field.stringValue       = emoji ?: @"";
    field.placeholderString = @"…";
    field.toolTip           = @"Optional emoji — click to pick";
    field.alignment         = NSTextAlignmentCenter;
    field.font              = [NSFont systemFontOfSize:shared_look_ui_font + 3];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field.widthAnchor constraintEqualToConstant:shared_look_tool_emoji_w].active = YES;
    return field;
}

/* ── Tags ───────────────────────────────────────────────────────────────── */

/*
 * shared_ui_tag_label — a tag's emoji and name.
 * Inputs/output are documented in shared_ui.h.
 */
NSString *
shared_ui_tag_label(NSString *emoji, NSString *name)
{
    return emoji.length > 0 ? [NSString stringWithFormat:@"%@  %@", emoji, name] : name;
}

/*
 * shared_ui_label_name — the name after a label's "emoji  " prefix.
 * Inputs/output are documented in shared_ui.h.
 */
NSString *
shared_ui_label_name(NSString *label)
{
    NSRange gap = [label rangeOfString:@"  "];
    return gap.location == NSNotFound ? label : [label substringFromIndex:NSMaxRange(gap)];
}

/* ── The About panel ────────────────────────────────────────────────────── */

/* The credits' links: the apps are part of Hermit OS, under the BSD license. */
static NSString * const about_site_url    = @"https://github.com/IANatCAMBIO/hermit_os";
static NSString * const about_license_url = @"https://opensource.org/license/bsd-3-clause";

/*
 * shared_ui_show_about — the About panel with the credits, icon and build
 * date.
 * Inputs are documented in shared_ui.h.
 */
void
shared_ui_show_about(NSString *lead, NSImage *icon, NSString *stamp_key)
{
    NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
    centred.alignment = NSTextAlignmentCenter;
    NSDictionary *plain = @{
        NSFontAttributeName:            [NSFont systemFontOfSize:shared_look_ui_font],
        NSForegroundColorAttributeName: NSColor.labelColor,
        NSParagraphStyleAttributeName:  centred,
    };
    NSArray<NSArray<NSString *> *> *links = @[
        @[@"Hermit OS",   about_site_url],
        @[@"BSD License", about_license_url],
    ];
    NSMutableAttributedString *credits = [[NSMutableAttributedString alloc]
        initWithString:[lead stringByAppendingString:@"\n\n"] attributes:plain];
    for (NSArray<NSString *> *link in links) {
        if (link != links.firstObject) {
            [credits appendAttributedString:
                [[NSAttributedString alloc] initWithString:@"  ·  " attributes:plain]];
        }
        NSMutableDictionary *attrs = [plain mutableCopy];
        attrs[NSLinkAttributeName] = [NSURL URLWithString:link[1]];
        [credits appendAttributedString:
            [[NSAttributedString alloc] initWithString:link[0] attributes:attrs]];
    }

    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    options[NSAboutPanelOptionCredits] = credits;
    if (icon) options[NSAboutPanelOptionApplicationIcon] = icon;
    NSString *stamp = NSBundle.mainBundle.infoDictionary[stamp_key];
    NSDate   *built = stamp ? [[[NSISO8601DateFormatter alloc] init] dateFromString:stamp] : nil;
    if (built) {
        options[NSAboutPanelOptionApplicationVersion] =
            [@"built " stringByAppendingString:
                [NSDateFormatter localizedStringFromDate:built
                                               dateStyle:NSDateFormatterMediumStyle
                                               timeStyle:NSDateFormatterShortStyle]];
    }
    [NSApp orderFrontStandardAboutPanelWithOptions:options];
}

/* ── Formatting ─────────────────────────────────────────────────────────── */

/*
 * shared_ui_format_bytes — Finder-style byte count via one shared formatter.
 * Inputs/output are documented in shared_ui.h.
 */
NSString *
shared_ui_format_bytes(int64_t bytes)
{
    static NSByteCountFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSByteCountFormatter alloc] init];
        fmt.countStyle = NSByteCountFormatterCountStyleFile;
    });
    return [fmt stringFromByteCount:bytes];
}

NSString *const shared_ui_date_list = @"MMM d, yyyy HH:mm";
NSString *const shared_ui_date_day  = @"MMM d, yyyy";
NSString *const shared_ui_date_iso  = @"yyyy-MM-dd";

/*
 * shared_ui_format_date — a date via the shared formatter for its pattern.
 * Inputs/output are documented in shared_ui.h.
 */
NSString *
shared_ui_format_date(int64_t unix_time, NSString *format)
{
    static NSMutableDictionary<NSString *, NSDateFormatter *> *formatters;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ formatters = [NSMutableDictionary dictionary]; });
    NSDateFormatter *fmt;
    @synchronized (formatters) {
        fmt = formatters[format];
        if (fmt == nil) {
            fmt = [[NSDateFormatter alloc] init];
            fmt.dateFormat = format;
            formatters[format] = fmt;
        }
    }
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)unix_time]];
}

/* ── The Favorites bar's buttons ────────────────────────────────────────── */

/*
 * place_favorites — shared_ui_place_favorites, leaving one button where it
 * is: the one being dragged, which follows the mouse instead.
 *
 * Inputs:
 *   buttons  — left to right
 *   skip     — the button not to move, or nil
 *   animated — slide or put
 *
 * Output: the row's width, padding included.
 */
static CGFloat
place_favorites(NSArray<SharedFavoriteButton *> *buttons, SharedFavoriteButton *skip, BOOL animated)
{
    __block CGFloat x = shared_look_favorites_pad;
    CGFloat         y = (shared_look_favorites_bar_h - shared_look_favorite_btn_h) / 2.0;

    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = animated ? shared_look_favorite_slide_s : 0.0;
        for (SharedFavoriteButton *button in buttons) {
            NSRect frame = NSMakeRect(x, y, NSWidth(button.frame), shared_look_favorite_btn_h);
            if (button != skip) {
                if (animated) button.animator.frame = frame; else button.frame = frame;
            }
            x += NSWidth(frame) + shared_look_favorite_gap;
        }
    } completionHandler:nil];
    return x - shared_look_favorite_gap + shared_look_favorites_pad;
}

/*
 * shared_ui_place_favorites — the row, every button placed.
 * Inputs/output are documented in shared_ui.h.
 */
CGFloat
shared_ui_place_favorites(NSArray<SharedFavoriteButton *> *buttons, BOOL animated)
{
    return place_favorites(buttons, nil, animated);
}

/*
 * favorites_in — a strip's favorite buttons, left to right.
 *
 * Inputs:
 *   strip — the view holding them
 *
 * Output: the buttons, by their frames' left edges.
 */
static NSMutableArray<SharedFavoriteButton *> *
favorites_in(NSView *strip)
{
    NSMutableArray<SharedFavoriteButton *> *found = [NSMutableArray array];
    for (NSView *view in strip.subviews) {
        if ([view isKindOfClass:SharedFavoriteButton.class]) [found addObject:(SharedFavoriteButton *)view];
    }
    [found sortUsingComparator:^NSComparisonResult(SharedFavoriteButton *a, SharedFavoriteButton *b) {
        return [@(NSMinX(a.frame)) compare:@(NSMinX(b.frame))];
    }];
    return found;
}

/*
 * slot_edge — where a button's slot in a row starts or ends: the x its
 * left edge would have, or its middle, were the row placed now.
 *
 * Inputs:
 *   buttons — the row, left to right
 *   slot    — the button's index in it
 *   middle  — YES for the slot's middle, NO for its left edge
 *
 * Output: the x, in the strip's coordinates.
 */
static CGFloat
slot_edge(NSArray<SharedFavoriteButton *> *buttons, NSUInteger slot, BOOL middle)
{
    CGFloat x = shared_look_favorites_pad;
    for (NSUInteger i = 0; i < slot; i++) x += NSWidth(buttons[i].frame) + shared_look_favorite_gap;
    return middle ? x + NSWidth(buttons[slot].frame) / 2.0 : x;
}

@implementation SharedFavoriteButton

/*
 * init_with_title:tag_id: — the button for a tag.
 * Inputs/output are documented in shared_ui.h.
 */
- (instancetype)
init_with_title:(NSString *)title tag_id:(int64_t)tag_id
{
    NSFont  *font = [NSFont systemFontOfSize:shared_look_ui_font];
    CGFloat  w    = MAX(shared_look_favorite_btn_min_w,
                        ceil([title sizeWithAttributes:@{ NSFontAttributeName: font }].width) +
                            shared_look_favorite_text_pad);

    self = [super initWithFrame:NSMakeRect(0, 0, w, shared_look_favorite_btn_h)];
    if (self == nil) return nil;
    self.title         = title;
    self.bezelStyle    = NSBezelStyleAccessoryBar;
    self.buttonType    = NSButtonTypeToggle;
    self.imagePosition = NSNoImage;
    self.font          = font;
    _tag_id            = tag_id;
    return self;
}

/*
 * setState: — mark the button for redrawing: the lit background follows.
 *
 * Inputs:
 *   state — the new state
 */
- (void)
setState:(NSControlStateValue)state
{
    [super setState:state];
    [self setNeedsDisplay:YES];
}

/*
 * drawRect: — the lit background (rounded, inside the bezel) under the
 * button's own drawing.
 *
 * Inputs:
 *   dirty — the area to draw
 */
- (void)
drawRect:(NSRect)dirty
{
    if (self.state == NSControlStateValueOn) {
        [[NSColor.labelColor colorWithAlphaComponent:0.12] setFill];
        NSRect inner = [self.cell drawingRectForBounds:self.bounds];
        NSRect lit   = NSMakeRect(NSMinX(self.bounds), NSMinY(inner), NSWidth(self.bounds), NSHeight(inner));
        [[NSBezierPath bezierPathWithRoundedRect:lit xRadius:4.0 yRadius:4.0] fill];
    }
    [super drawRect:dirty];
}

/*
 * menuForEvent: — the bar's menu for this button, from context_menu.
 *
 * Inputs:
 *   event — the right or control mouse-down (unused)
 *
 * Output: the menu, or nil without a context_menu.
 */
- (NSMenu *)
menuForEvent:(NSEvent *)event
{
    return self.context_menu != nil ? self.context_menu(self) : nil;
}

/*
 * mouseDown: — a click, or a drag along the strip.  The button tracks the
 * mouse itself (NSButton's own tracking would take every event until the
 * release): while the press has moved less than shared_look_drag_slop it
 * highlights as a pressed button does, and a release inside it is a
 * click.  Once it has moved further the button follows the mouse along
 * the strip, scrolling it at the edges, and swaps slots with a neighbour
 * whenever its leading edge passes that neighbour's middle: the neighbour
 * slides into the vacated slot.  On release it slides into its slot and
 * `reordered` gets the row.  A reload of the strip in the middle, which
 * takes the button off it, ends the drag.  A control-click is the menu, as
 * for any view.
 *
 * Inputs:
 *   event — the mouse-down
 */
- (void)
mouseDown:(NSEvent *)event
{
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [super mouseDown:event];
        return;
    }

    NSView   *strip  = self.superview;
    NSWindow *window = self.window;
    NSMutableArray<SharedFavoriteButton *> *row = favorites_in(strip);
    NSUInteger slot     = [row indexOfObjectIdenticalTo:self];
    NSPoint    start    = [strip convertPoint:event.locationInWindow fromView:nil];
    CGFloat    home     = NSMinX(self.frame);
    BOOL       dragging = NO;

    if (slot == NSNotFound) {
        [super mouseDown:event];
        return;
    }
    [self highlight:YES];
    for (;;) {
        NSEvent *next = [window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                            untilDate:NSDate.distantFuture
                                               inMode:NSEventTrackingRunLoopMode
                                              dequeue:YES];
        if (next == nil || self.superview != strip) return;
        NSPoint at = [strip convertPoint:next.locationInWindow fromView:nil];

        if (next.type == NSEventTypeLeftMouseUp) {
            if (dragging) {
                place_favorites(row, nil, YES);
                if (self.reordered != nil) self.reordered(row);
            } else {
                [self highlight:NO];
                if (NSPointInRect(at, self.frame)) {
                    self.state = NSControlStateValueOn;
                    [self sendAction:self.action to:self.target];
                }
            }
            return;
        }
        if (!dragging) {
            if (fabs(at.x - start.x) < shared_look_drag_slop) {
                [self highlight:NSPointInRect(at, self.frame)];
                continue;
            }
            dragging = YES;
            [self highlight:NO];
            [strip addSubview:self positioned:NSWindowAbove relativeTo:nil];   /* over the others */
        }
        [strip autoscroll:next];

        NSRect frame   = self.frame;
        frame.origin.x = MAX(0.0, MIN(home + at.x - start.x, NSWidth(strip.bounds) - NSWidth(frame)));
        self.frame     = frame;

        /* Swap with the neighbour whose middle the leading edge has passed,
         * as often as it has. */
        NSUInteger was = slot;
        while (slot + 1 < row.count && NSMaxX(frame) > slot_edge(row, slot + 1, YES)) {
            [row exchangeObjectAtIndex:slot withObjectAtIndex:slot + 1];
            slot++;
        }
        while (slot > 0 && NSMinX(frame) < slot_edge(row, slot - 1, YES)) {
            [row exchangeObjectAtIndex:slot withObjectAtIndex:slot - 1];
            slot--;
        }
        if (slot != was) place_favorites(row, self, YES);
    }
}

@end
