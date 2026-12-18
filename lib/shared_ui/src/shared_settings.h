/*
 * shared_settings.h — THE Settings window of every Hermit OS app: a row of
 * sections under the title, each a full-colour tile icon (a white SF
 * Symbol on a rounded square of one colour, as System Settings' icons)
 * over its label, as Mail's settings.  Clicking one puts that section's
 * pane in the window, which glides to the pane's height with its top edge
 * staying put; the title names the section.
 *
 * The window can always be made wider, and taller while a section with
 * tables is shown: the tables take the extra room, and the height is kept
 * per section.  Every control writes its setting as it changes; there is
 * no OK or Apply.
 *
 * An app subclasses shared_settings_window, builds its sections (most from
 * rows, shared_settings_section's init_with_ident:label:symbol:colour:rows:)
 * and hands them to install_sections:.  Main thread only.
 */

#import <Cocoa/Cocoa.h>

/*
 * shared_settings_text_w — the width a full-width row of a section has
 * (wrapped notes, button rows) in a window at its narrowest: the window's
 * least width less the margin on each side.
 *
 * Output: the width in points.
 */
CGFloat shared_settings_text_w(void);

/*
 * shared_settings_section — one section: its identifier, the tab's label
 * and tile, and the pane the window shows for it.
 */
@interface shared_settings_section : NSObject

@property (nonatomic, copy, readonly)   NSString *ident;
@property (nonatomic, copy, readonly)   NSString *label;
@property (nonatomic, strong, readonly) NSImage  *tile;       /* the tab's icon             */
@property (nonatomic, strong, readonly) NSView   *pane;
@property (nonatomic, assign, readonly) BOOL      stretches;  /* a taller window gives it more */

/*
 * init_with_ident:label:symbol:colour:rows: — a section whose pane is its
 * rows, top to bottom, flush left, shared_look_settings_row_gap apart and
 * shared_look_settings_margin in from the window's edges, in the apps'
 * text size (shared_ui_use_ui_font).  A scroll view among the rows (a
 * table) spans the pane; when there is one the section stretches, and its
 * tables share the extra height equally.
 *
 * Inputs:
 *   ident  — the identifier, unique in the window
 *   label  — the tab's label and the window's title while it is shown
 *   symbol — the tile's SF Symbol
 *   colour — the tile's colour (a system colour: systemBlueColor, …)
 *   rows   — the pane's rows
 *
 * Output: the section.
 */
- (instancetype)init_with_ident:(NSString *)ident label:(NSString *)label symbol:(NSString *)symbol
                         colour:(NSColor *)colour rows:(NSArray<NSView *> *)rows;

/*
 * init_with_ident:label:symbol:colour:pane:stretches: — a section with a
 * pane of its own making (one built as a view controller's view).  The
 * pane brings its own margins and font.
 *
 * Inputs:
 *   ident, label, symbol, colour — as for ...rows:
 *   pane      — the view, laid out with Auto Layout
 *   stretches — YES if its height can grow with the window
 *
 * Output: the section.
 */
- (instancetype)init_with_ident:(NSString *)ident label:(NSString *)label symbol:(NSString *)symbol
                         colour:(NSColor *)colour pane:(NSView *)pane stretches:(BOOL)stretches;

@end

@interface shared_settings_window : NSWindowController <NSWindowDelegate>

/* The section in the window: its identifier, nil before install_sections:. */
@property (nonatomic, copy, readonly) NSString *shown_section;

/*
 * init — the window, titled, closable and resizable, hidden, with no
 * sections yet.  It is not released when closed, so it can be shown
 * again; an app that drops its controller on close does so itself.  The
 * window's delegate is the controller: a subclass overriding a delegate
 * method that this class implements (windowDidEndLiveResize:) calls super.
 *
 * Output: the controller.
 */
- (instancetype)init;

/*
 * install_sections: — put the row of tabs in the window and show the first
 * section.  Called once, by the subclass's initializer.  The window's
 * least width is shared_look_settings_w, or the widest pane's or the row's
 * if wider; it opens centred at that width.
 *
 * Inputs:
 *   sections — the sections, in the row's order; at least one
 */
- (void)install_sections:(NSArray<shared_settings_section *> *)sections;

/*
 * show_section: — put a section's pane in the window and size the window
 * to it (gliding, if the window is on screen).  An unknown identifier is
 * ignored.
 *
 * Inputs:
 *   ident — the section's identifier
 */
- (void)show_section:(NSString *)ident;

/*
 * fit — size the window to the shown pane again, after the pane's own
 * height changed (a line appeared or went away).
 */
- (void)fit;

/*
 * section_shown: — called after a section's pane goes into the window,
 * for a subclass to bring it up to date.  Does nothing here.
 *
 * Inputs:
 *   ident — the section's identifier
 */
- (void)section_shown:(NSString *)ident;

@end
