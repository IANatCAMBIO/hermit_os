/*
 * main.m — application entry point: menu bar, the single small window, and
 * the app delegate.
 */
#import <AppKit/AppKit.h>

#import "board_view.h"
#import "high_scores.h"

@interface SolitaireAppDelegate : NSObject <NSApplicationDelegate>
@end

static const CGFloat status_bar_height = 22.0;

/*
 * add_item — append a menu item.
 *
 * Inputs:
 *   menu   — menu to append to
 *   title  — item title
 *   action — selector sent down the responder chain
 *   key    — key equivalent ("" for none)
 *
 * Output:
 *   none.
 */
static void
add_item(NSMenu *menu, NSString *title, SEL action, NSString *key)
{
    [menu addItem:[[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key]];
}

/*
 * build_menu_bar — the app menu (About, Hide, Quit) and the Game menu
 * (New Game, Undo, Draw Three / Draw One).
 *
 * Output:
 *   the main menu.
 */
static NSMenu *
build_menu_bar(void)
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = [[NSMenu alloc] initWithTitle:@"Solitaire"];
    NSMenu *game = [[NSMenu alloc] initWithTitle:@"Game"];

    add_item(app, @"About Solitaire", @selector(show_about:), @"");
    [app addItem:[NSMenuItem separatorItem]];
    add_item(app, @"Hide Solitaire", @selector(hide:), @"h");
    add_item(app, @"Quit Solitaire", @selector(terminate:), @"q");

    add_item(game, @"New Game", @selector(new_game:), @"n");
    add_item(game, @"Undo", @selector(undo:), @"z");
    [game addItem:[NSMenuItem separatorItem]];
    add_item(game, @"Draw Three", @selector(draw_three:), @"3");
    add_item(game, @"Draw One", @selector(draw_one:), @"1");
    [game addItem:[NSMenuItem separatorItem]];
    add_item(game, @"Close", @selector(performClose:), @"w");

    for (NSMenu *menu in @[ app, game ]) {
        NSMenuItem *holder = [[NSMenuItem alloc] init];

        holder.submenu = menu;
        [bar addItem:holder];
    }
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

    NSApp.mainMenu = build_menu_bar();
    _window = [[NSWindow alloc] initWithContentRect:content.frame
                                          styleMask:style
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"Solitaire";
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
 * show_about: — the standard About panel with the high-score table as its
 * credits, rebuilt each time so it shows the latest wins.
 *
 * Inputs:
 *   sender — menu item
 */
- (IBAction)
show_about:(id)sender
{
    [NSApp orderFrontStandardAboutPanelWithOptions:@{ NSAboutPanelOptionCredits : high_scores_table() }];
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
