/*
 * main.m — application entry point: menu bar, the single small window, and
 * the app delegate.
 */
#import <AppKit/AppKit.h>

#import "board_view.h"
#import "identity.h"
#import "high_scores.h"
#import "shared_menus.h"
#import "shared_ui.h"

@interface SolitaireAppDelegate : NSObject <NSApplicationDelegate>
@end

static const CGFloat status_bar_height = 22.0;

/*
 * build_menu_bar — the app menu, the Game menu (New Game, Undo, Draw Three /
 * Draw One, Close) and the Window menu.
 *
 * Output:
 *   the main menu.
 */
static NSMenu *
build_menu_bar(void)
{
    NSMenu *bar = [[NSMenu alloc] init];

    NSMenu *app = shared_menu_add(bar, @SOLITAIRE_APP_NAME);
    [app addItemWithTitle:@"About " SOLITAIRE_APP_NAME action:@selector(show_about:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    shared_menu_add_app_items(app, @SOLITAIRE_APP_NAME);

    NSMenu *game = shared_menu_add(bar, @"Game");
    [game addItemWithTitle:@"New Game" action:@selector(new_game:) keyEquivalent:@"n"];
    [game addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [game addItem:NSMenuItem.separatorItem];
    [game addItemWithTitle:@"Draw Three" action:@selector(draw_three:) keyEquivalent:@"3"];
    [game addItemWithTitle:@"Draw One" action:@selector(draw_one:) keyEquivalent:@"1"];
    [game addItem:NSMenuItem.separatorItem];
    [game addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];

    shared_menu_add_window_menu(bar, nil);
    return bar;
}

@implementation SolitaireAppDelegate {
    NSWindow *_window;
}

/*
 * applicationDidFinishLaunching: — build the menu and open the game window:
 * the table above a "Score / Time" status bar. The width is fixed; the
 * height can be dragged, starting at half the screen's height. Position and
 * height are remembered.
 *
 * Inputs:
 *   note — launch notification
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    NSSize minimum = [SolitaireBoardView minimum_size];
    NSSize size = minimum;
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    CGFloat title_bar = NSHeight([NSWindow frameRectForContentRect:NSZeroRect styleMask:style]);

    /* Open at half the screen's height (never below the minimum); drag it
     * taller to see longer columns. */
    size.height = MAX(minimum.height, NSHeight(NSScreen.mainScreen.frame) / 2 - title_bar - status_bar_height);

    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, size.width, size.height + status_bar_height)];
    SolitaireBoardView *board = [[SolitaireBoardView alloc]
        initWithFrame:NSMakeRect(0, status_bar_height, size.width, size.height)];
    NSTextField *status = [NSTextField labelWithString:@""];

    status.font = [NSFont systemFontOfSize:11.0];
    status.alignment = NSTextAlignmentRight;
    [status sizeToFit];

    CGFloat status_h = NSHeight(status.frame);

    status.frame = NSMakeRect(8, round((status_bar_height - status_h) / 2), size.width - 16, status_h);
    status.autoresizingMask = NSViewMaxYMargin;
    [content addSubview:status];
    [content addSubview:board];
    board.status_label = status;
    [board new_game:nil];
    shared_ui_quit_on_signals(nil);

    NSApp.mainMenu = build_menu_bar();
    _window = [[NSWindow alloc] initWithContentRect:content.frame
                                          styleMask:style
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @SOLITAIRE_APP_NAME;
    _window.contentView = content;
    [_window setAutorecalculatesContentBorderThickness:NO forEdge:NSMinYEdge];
    [_window setContentBorderThickness:status_bar_height forEdge:NSMinYEdge];
    _window.releasedWhenClosed = NO;
    _window.contentMinSize = NSMakeSize(size.width, minimum.height + status_bar_height);
    _window.contentMaxSize = NSMakeSize(size.width, CGFLOAT_MAX);
    [_window center];
    [_window setFrameAutosaveName:@"solitaire_window"];
    [self fit_saved_frame];
    [_window makeFirstResponder:board];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
}

/*
 * fit_saved_frame — a restored frame comes from whatever card size was in
 * use when it was saved, and restoring ignores the min/max content size.
 * Bring it back within them, keeping the window's top edge where it was.
 */
- (void)
fit_saved_frame
{
    NSRect frame = _window.frame;
    NSRect content = [_window contentRectForFrameRect:frame];
    NSSize min = _window.contentMinSize;
    CGFloat top = NSMaxY(frame);

    content.size.width = min.width;
    content.size.height = MAX(content.size.height, min.height);
    frame = [_window frameRectForContentRect:content];
    frame.origin.y = top - NSHeight(frame);
    [_window setFrame:frame display:NO];
}

/*
 * show_about: — the About panel every Hermit OS app shows, with the
 * high-score table in its credits, rebuilt each time so it shows the latest wins.
 *
 * Inputs:
 *   sender — menu item
 */
- (IBAction)
show_about:(id)sender
{
    shared_ui_show_about(nil, high_scores_table());
}

/*
 * applicationShouldTerminateAfterLastWindowClosed: — closing the window
 * quits; there is only ever one.
 *
 * Inputs:
 *   app — the application
 *
 * Output:
 *   YES.
 */
- (BOOL)
applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

@end

/*
 * main — start the Cocoa application.
 *
 * Output:
 *   process exit status (NSApplication never returns normally).
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        SolitaireAppDelegate *delegate = [[SolitaireAppDelegate alloc] init];

        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
