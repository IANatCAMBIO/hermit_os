#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "font_pref.h"
#import "identity.h"
#import "preview_window.h"
#import "shared_menus.h"
#import "shared_ui.h"

@interface markdown_preview_app : NSObject <NSApplicationDelegate, NSFontChanging>
@property (nonatomic) NSMutableArray<markdown_preview_window *> *windows;
@end

/*
 * build_main_menu — install the menu bar: app, File, Edit (copy and select
 * all only: the app cannot edit), View and Window. The View menu's font
 * items act on the key window's controller, which applies the choice to
 * every window; the font panel itself is only built when Font… is first
 * used, so it costs nothing at launch.
 */
static void
build_main_menu(void)
{
    NSMenu *bar = [[NSMenu alloc] init];

    NSMenu *app_menu = shared_menu_add(bar, @PREVIEW_APP_NAME);
    [app_menu addItemWithTitle:@"About " PREVIEW_APP_NAME action:@selector(show_about:) keyEquivalent:@""];
    [app_menu addItem:[NSMenuItem separatorItem]];
    shared_menu_add_app_items(app_menu, @PREVIEW_APP_NAME);

    NSMenu *file_menu = shared_menu_add(bar, @"File");
    [file_menu addItemWithTitle:@"Open…" action:@selector(open_document:) keyEquivalent:@"o"];
    [file_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];

    NSMenu *edit_menu = shared_menu_add(bar, @"Edit");
    [edit_menu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit_menu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];

    NSMenu *view_menu = shared_menu_add(bar, @"View");
    [view_menu addItemWithTitle:@"Reload" action:@selector(reload:) keyEquivalent:@"r"];
    [view_menu addItem:[NSMenuItem separatorItem]];
    [view_menu addItemWithTitle:@"Font…" action:@selector(show_fonts:) keyEquivalent:@"t"];
    [view_menu addItemWithTitle:@"Use Default Font" action:@selector(reset_font:) keyEquivalent:@""];

    shared_menu_add_window_menu(bar, nil);
    NSApp.mainMenu = bar;
}

@implementation markdown_preview_app

/*
 * show_about: — Markdown Preview ▸ About: the About panel every Hermit OS
 * app shows.
 *
 * Inputs:
 *   sender — menu item (unused)
 */
- (void)
show_about:(id)sender
{
    shared_ui_show_about(@"A viewer for Markdown files.", nil);
}

/*
 * open_url: — show a markdown file in a window. A file that is already open
 * is refreshed and brought to the front instead of opening a second window.
 *
 * Inputs:
 *   url — file URL of the markdown file
 */
- (void)
open_url:(NSURL *)url
{
    for (markdown_preview_window *existing in self.windows) {
        if ([existing.file_url isEqual:url]) {
            [existing refresh_if_modified];
            [existing showWindow:nil];
            return;
        }
    }

    markdown_preview_window *window = [[markdown_preview_window alloc] init_with_file_url:url];
    __weak markdown_preview_app *weak_self = self;
    window.on_close = ^(markdown_preview_window *closed) {
        [weak_self.windows removeObject:closed];
    };
    [self.windows addObject:window];
    [window showWindow:nil];
}

/*
 * open_document: — File > Open and the toolbar's Open button: choose a
 * markdown or plain-text file and show it.
 *
 * Inputs:
 *   sender — the control that sent the action
 */
- (void)
open_document:(id)sender
{
    NSMutableArray<UTType *> *types = [NSMutableArray arrayWithObject:UTTypePlainText];
    UTType *markdown = [UTType typeWithIdentifier:@"net.daringfireball.markdown"];
    if (markdown != nil) {
        [types addObject:markdown];
    }

    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowedContentTypes = types;
    panel.allowsMultipleSelection = YES;
    if ([panel runModal] == NSModalResponseOK) {
        for (NSURL *url in panel.URLs) {
            [self open_url:url];
        }
    }
}

/*
 * changeFont: — the font panel's action. The font manager sends it here
 * directly rather than down the responder chain, because the WKWebView that
 * fills every window is first responder and implements changeFont: itself:
 * on the chain it would swallow the action and nothing would change. This
 * delegate also outlives every window, which the chosen font has to.
 *
 * Inputs:
 *   sender — the font manager to convert the current font with
 */
- (void)
changeFont:(NSFontManager *)sender
{
    /* selectedFont is set when the panel is opened, but a panel restored by
     * the system can arrive without that, so fall back to the system font. */
    NSFont *current = sender.selectedFont;
    if (current == nil) {
        current = [NSFont systemFontOfSize:NSFont.systemFontSize];
    }
    NSFont *font = [sender convertFont:current];
    if (font == nil) {
        return;
    }
    /* Keep the panel's own idea of the selection in step, so a run of
     * changes in one visit converts from the latest font, not the first. */
    [sender setSelectedFont:font isMultiple:NO];
    font_pref_set(font.familyName, font.pointSize);
}

/*
 * applicationDidFinishLaunching: — set up the menus, point the font panel at
 * this delegate, and offer the open panel if launching did not already bring
 * a file with it. Taking the shared font manager here costs ~0.015 ms; the
 * font database is only read when the panel itself is first built.
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)notification
{
    build_main_menu();
    shared_ui_quit_on_signals(nil);
    NSFontManager.sharedFontManager.target = self;
    if (self.windows.count == 0) {
        [self open_document:nil];
    }
}

/*
 * application:openURLs: — files handed over by Finder, `open`, or a drop on
 * the Dock icon.
 */
- (void)
application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls
{
    for (NSURL *url in urls) {
        [self open_url:url];
    }
}

/*
 * applicationDidBecomeActive: — pick up edits made in another app while this
 * one was in the background.
 */
- (void)
applicationDidBecomeActive:(NSNotification *)notification
{
    for (markdown_preview_window *window in self.windows) {
        [window refresh_if_modified];
    }
}

/*
 * applicationShouldTerminateAfterLastWindowClosed: — a viewer with no
 * windows has nothing left to do.
 */
- (BOOL)
applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)application
{
    return YES;
}

@end

/*
 * main — start the application.
 */
int
main(void)
{
    @autoreleasepool {
        markdown_preview_app *delegate = [[markdown_preview_app alloc] init];
        delegate.windows = [NSMutableArray array];
        NSApplication *app = [NSApplication sharedApplication];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
