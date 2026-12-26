/*
 * ui_check — builds Files' real windows in this process, checks the window
 * chrome the house style requires, renders light and dark PNG snapshots of
 * each one, and checks that a closed browser window is released.
 *
 * It exists because the outside tools need permissions an automated session
 * may not have: a screenshot needs Screen Recording and driving the
 * interface needs Accessibility. Nothing here needs either — the windows
 * are built, laid out and rendered in process, and never ordered on screen.
 *
 * It deliberately does NOT create FilesAppDelegate. The delegate's first
 * launch makes Files the default file viewer, which rewrites NSFileViewer,
 * two Finder settings, Archive Utility's preferences and ~/.zshrc, and
 * quits Finder. A test must not touch the machine it runs on, so this
 * builds the window controllers directly. Everything it writes goes to a
 * scratch folder in $TMPDIR and to a preference domain named after this
 * binary, both removed before it returns.
 *
 *   ui_check <snapshot dir>
 *
 * What it checks, for every window:
 *   - a real title bar: NSWindowStyleMaskTitled, a visible title, no
 *     transparent title bar and no full-size content view (the house style
 *     forbids a header bar);
 *   - the main window's toolbar: present, expanded style (so the title bar
 *     sits above it), icon-only, and not user-customisable;
 *   - it lays out and renders, in light and in dark appearance.
 *
 * And for the browser window, which is the only one that is not a
 * singleton: that closing it releases the controller, its window and its
 * browser views.
 *
 * Output: exit status 0 when every check passed, 1 otherwise, 2 when it
 * could not run.
 */

#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include <sys/attr.h>
#include <unistd.h>

#import "main_window.h"
#import "browser_view.h"
#import "grid_view.h"
#import "prefs_window.h"
#import "info_panel.h"
#import "info_sidebar.h"
#import "mounts_panel.h"
#import "default_apps_panel.h"
#import "util.h"
#import "test_check.h"

/*
 * snapshot — renders a window, title bar and toolbar included, to a PNG.
 * The frame view rather than the content view, so the title bar and the
 * toolbar are in the picture and a header bar would be obvious.
 *
 * Inputs:
 *   window — the window; it need not be on screen
 *   dir    — folder to write into
 *   name   — the file's base name
 *
 * Output: YES when the file was written.
 */
static BOOL
snapshot(NSWindow *window, NSString *dir, NSString *name)
{
    NSView *frame_view = window.contentView.superview;

    [window layoutIfNeeded];
    [window display];
    check_spin(0.2);

    NSBitmapImageRep *rep =
        [frame_view bitmapImageRepForCachingDisplayInRect:frame_view.bounds];
    [frame_view cacheDisplayInRect:frame_view.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    NSString *path = [dir stringByAppendingPathComponent:
                          [name stringByAppendingPathExtension:@"png"]];
    return png.length > 0 && [png writeToFile:path atomically:YES];
}

/*
 * check_title_bar — the chrome every window in the app must have: a real
 * title bar with its title shown, and none of the three things that turn a
 * title bar into a header bar.
 *
 * Inputs:
 *   window — the window to check
 *   label  — what to call it in the output
 */
static void
check_title_bar(NSWindow *window, NSString *label)
{
    check((window.styleMask & NSWindowStyleMaskTitled) != 0,
          [NSString stringWithFormat:@"%@: a titled window", label]);
    check((window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0,
          [NSString stringWithFormat:@"%@: no full-size content view", label]);
    check(!window.titlebarAppearsTransparent,
          [NSString stringWithFormat:@"%@: an opaque title bar", label]);
    check(window.titleVisibility == NSWindowTitleVisible,
          [NSString stringWithFormat:@"%@: the title is shown", label]);
    check(window.title.length > 0,
          [NSString stringWithFormat:@"%@: the title is not empty (%@)", label, window.title]);
}

/*
 * check_snapshots — renders a window light and dark. The window's own
 * appearance is overridden rather than the app's, so each picture is of a
 * known appearance whatever the machine is set to, and is put back after.
 *
 * Inputs:
 *   window — the window to render
 *   dir    — folder to write the PNGs into
 *   name   — base name; "-dark" is appended for the dark one
 */
static void
check_snapshots(NSWindow *window, NSString *dir, NSString *name)
{
    NSAppearance *was = window.appearance;

    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    check(snapshot(window, dir, name),
          [NSString stringWithFormat:@"%@: renders in light appearance", name]);

    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    check(snapshot(window, dir, [name stringByAppendingString:@"-dark"]),
          [NSString stringWithFormat:@"%@: renders in dark appearance", name]);

    window.appearance = was;
}

/* Actions the window and its browser keep to themselves. */
@interface FilesBrowserView (ui_check)
- (void)begin_rename:(id)sender;
@end
@interface FilesMainWindow (ui_check)
- (void)toggle_view_action:(id)sender;
- (void)address_bar_action:(NSTextField *)sender;
@end

/*
 * shows_text — whether a view or one inside it is a label with a text.
 *
 * Inputs:
 *   root — the view
 *   text — the text
 *
 * Output: YES if a visible label reads so.
 */
static BOOL
shows_text(NSView *root, NSString *text)
{
    if (root.hidden) return NO;
    if ([root isKindOfClass:NSTextField.class] &&
        [((NSTextField *)root).stringValue isEqualToString:text]) return YES;
    for (NSView *sub in root.subviews) {
        if (shows_text(sub, text)) return YES;
    }
    return NO;
}

/* While set, every folder listing waits: a cloud folder not yet fetched. */
static atomic_bool listings_held;

/*
 * getattrlistbulk — stands in for the system's, which it calls once
 * listings are no longer held. Inputs and output are the system call's.
 */
int
getattrlistbulk(int fd, void *attrs, void *buf, size_t size, uint64_t options)
{
    while (atomic_load(&listings_held)) usleep(10000);
    int (*real)(int, void *, void *, size_t, uint64_t) = dlsym(RTLD_NEXT, "getattrlistbulk");
    return real(fd, attrs, buf, size, options);
}

/*
 * check_slow_folder — a folder that takes its time says so in the status, the
 * rows of the one before it go, and Back still works meanwhile.
 *
 * Inputs:
 *   folder — the scratch folder, holding "a folder"
 *   dir    — folder to write the PNGs into
 */
static void
check_slow_folder(NSURL *folder, NSString *dir)
{
    @autoreleasepool {
        FilesMainWindow *controller = [[FilesMainWindow alloc] init_with_url:folder];
        FilesBrowserView *browser   = controller.active_browser;
        NSURL *slow                 = [folder URLByAppendingPathComponent:@"a folder"];
        NSString *text              = @"Loading \"a folder\"…";
        check_spin(0.6);
        [browser reveal_items:@[@"notes.txt"] in_folder:folder];
        check(check_wait(^bool { return browser.selected_urls.count == 1; }, 5.0) && !browser.loading &&
              ![browser.status_text isEqualToString:text], "slow folder: nothing is said about a fast one");

        atomic_store(&listings_held, true);
        [browser navigate_to:slow];
        check(check_wait(^bool { return [browser.status_text isEqualToString:text]; }, 5.0) && browser.loading,
              "slow folder: the status says it is loading");
        check(browser.selected_urls.count == 0 && !shows_text(browser, @"notes.txt"),
              "slow folder: the rows of the folder left are gone");
        check_snapshots(controller.window, dir, @"browser-loading");

        [browser navigate_to:slow];
        check_spin(0.4);
        check([browser.status_text isEqualToString:text], "slow folder: asking for it again leaves it loading");
        atomic_store(&listings_held, false);
        check(check_wait(^bool { return !browser.loading; }, 5.0) && [browser.status_text isEqualToString:@"0 items"],
              "slow folder: the item count is back once it has loaded");

        [browser go_back];
        check(check_wait(^bool { return shows_text(browser, @"notes.txt"); }, 5.0), "slow folder: Back lists");
        atomic_store(&listings_held, true);
        [browser refresh];
        check(check_wait(^bool { return browser.loading; }, 5.0) && shows_text(browser, @"notes.txt") &&
              ![browser.status_text hasPrefix:@"Loading"], "slow folder: a slow Reload keeps the rows");
        [browser navigate_to:slow];
        check(check_wait(^bool { return [browser.status_text isEqualToString:text]; }, 5.0),
              "slow folder: loading once more");
        [browser go_back];
        atomic_store(&listings_held, false);
        check(check_wait(^bool { return shows_text(browser, @"notes.txt"); }, 5.0) &&
              ![browser.status_text isEqualToString:text] &&
              [browser.current_url.lastPathComponent isEqualToString:folder.lastPathComponent],
              "slow folder: Back leaves it before it has loaded");
        [controller.window close];
    }
    check_spin(0.3);
}

/*
 * check_address_bar — a folder typed into the address bar is shown, a file
 * shows its folder, and an unknown path puts the current one back.
 *
 * Inputs:
 *   controller — a window on `folder`
 *   folder     — the scratch folder, holding "a folder" and "notes.txt"
 */
static void
check_address_bar(FilesMainWindow *controller, NSURL *folder)
{
    FilesBrowserView *browser = controller.active_browser;
    NSString *start = browser.current_url.path;
    NSTextField *field = [NSTextField textFieldWithString:@"a folder"];
    [controller address_bar_action:field];
    check(check_wait(^bool { return [browser.current_url.lastPathComponent isEqualToString:@"a folder"]; }, 5.0),
          "address bar: a relative path is followed");

    field.stringValue = [folder.path stringByAppendingPathComponent:@"notes.txt"];
    [controller address_bar_action:field];
    check(check_wait(^bool { return [browser.current_url.lastPathComponent isEqualToString:start.lastPathComponent]; }, 5.0),
          "address bar: a file shows the folder it is in");

    NSString *here = browser.current_url.path;
    field.stringValue = @"/no such place";
    [controller address_bar_action:field];
    check(check_wait(^bool { return [field.stringValue isEqualToString:here]; }, 5.0) &&
          [browser.current_url.path isEqualToString:here], "address bar: an unknown path is put back");
}

/*
 * find_grid — the grid inside a view.
 *
 * Inputs:
 *   root — the view to search
 *
 * Output: the grid, or nil.
 */
static files_grid_view *
find_grid(NSView *root)
{
    if ([root isKindOfClass:files_grid_view.class]) return (files_grid_view *)root;
    for (NSView *sub in root.subviews) {
        files_grid_view *found = find_grid(sub);
        if (found) return found;
    }
    return nil;
}

/*
 * card_named — the grid's card for a file.
 *
 * Inputs:
 *   grid — the grid
 *   name — the file's name
 *
 * Output: the card, or nil when there is none in view.
 */
static NSCollectionViewItem *
card_named(NSCollectionView *grid, NSString *name)
{
    for (NSCollectionViewItem *card in grid.visibleItems) {
        if ([card.textField.stringValue isEqualToString:name]) return card;
    }
    return nil;
}

/*
 * press_key — hands a view a key-down.
 *
 * Inputs:
 *   view — the view
 *   key  — the character
 */
static void
press_key(NSView *view, unichar key)
{
    NSString *chars = [NSString stringWithCharacters:&key length:1];
    [view keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
                                  timestamp:NSProcessInfo.processInfo.systemUptime
                               windowNumber:view.window.windowNumber context:nil characters:chars
                charactersIgnoringModifiers:chars isARepeat:NO keyCode:0]];
}

/*
 * write_picture — writes a PNG wider than it is tall.
 *
 * Inputs:
 *   url — the file
 *
 * Output: YES when it was written.
 */
static BOOL
write_picture(NSURL *url)
{
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:600 pixelsHigh:300 bitsPerSample:8 samplesPerPixel:4
                        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
                     bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSColor.systemTealColor setFill];
    NSRectFill(NSMakeRect(0, 0, 600, 300));
    [NSColor.systemOrangeColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(200, 50, 200, 200)] fill];
    [NSGraphicsContext restoreGraphicsState];
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:url atomically:YES];
}

/*
 * check_grid — the grid shows a card per item and an image as its
 * thumbnail, shares the list's selection both ways, renames in place, and
 * the view chosen last is the one a new window opens in.
 *
 * Inputs:
 *   folder — the scratch folder, holding "notes.txt" and "picture.png"
 *   dir    — folder to write the PNGs into
 */
static void
check_grid(NSURL *folder, NSString *dir)
{
    @autoreleasepool {
        FilesMainWindow *controller = [[FilesMainWindow alloc] init_with_url:folder];
        FilesBrowserView *browser   = controller.active_browser;
        files_grid_view *grid       = find_grid(browser);
        check(!browser.shows_grid && grid.numberOfSections > 0 && [grid numberOfItemsInSection:0] == 0,
              "grid: a browser opens as a list");
        check_spin(0.6);
        [browser reveal_items:@[@"notes.txt"] in_folder:folder];
        check_spin(0.6);

        [controller toggle_view_action:nil];
        check_spin(0.3);
        check(browser.shows_grid && [grid numberOfItemsInSection:0] > 0 && card_named(grid, @"a folder") != nil,
              "grid: the toolbar button shows a card per item");
        check(card_named(grid, @"notes.txt").selected && grid.selectionIndexPaths.count == 1,
              "grid: the list's selection is kept");
        check([controller.window.toolbar.visibleItems.lastObject isKindOfClass:NSSearchToolbarItem.class],
              "grid: the view button leaves room for the rest of the toolbar");
        check(check_wait(^bool {
                  NSSize size = card_named(grid, @"picture.png").imageView.image.size;
                  return size.width > 0 && fabs(size.width - 2 * size.height) < 2;
              }, 10.0), "grid: an image is shown as its thumbnail");

        [grid selectAll:nil];
        check(browser.selected_urls.count == (NSUInteger)[grid numberOfItemsInSection:0],
              "grid: Select All is the browser's selection too");
        press_key(grid, 'p');
        check(browser.selected_urls.count == 1 && [browser.selected_urls.firstObject.lastPathComponent hasPrefix:@"p"] &&
              grid.selectionIndexPaths.count == 1, "grid: a typed letter selects by name");
        NSURL *before = browser.selected_urls.firstObject;
        press_key(grid, NSLeftArrowFunctionKey);
        check(browser.selected_urls.count == 1 && ![browser.selected_urls.firstObject isEqual:before],
              "grid: an arrow key moves the selection");

        [browser reveal_items:@[@"picture.png"] in_folder:folder];
        check_spin(0.6);
        check_snapshots(controller.window, dir, @"browser-grid");
        [browser begin_rename:nil];
        NSTextField *name = card_named(grid, @"picture.png").textField;
        check(name.editable && [name.currentEditor.string isEqualToString:@"picture.png"] &&
              name.currentEditor.selectedRange.length == 7, "grid: a card's name is edited in place");
        [controller toggle_view_action:nil];
        check(!browser.shows_grid && !name.editable && [grid numberOfItemsInSection:0] == 0 &&
              [browser.selected_urls.firstObject.lastPathComponent isEqualToString:@"picture.png"],
              "grid: back to the list, the edit ended and the selection kept");

        [controller toggle_view_action:nil];
        FilesMainWindow *second = [[FilesMainWindow alloc] init_with_url:folder];
        check(second.active_browser.shows_grid, "grid: a new window opens in the view chosen last");
        [controller toggle_view_action:nil];
        check(second.active_browser.shows_grid, "grid: switching one window leaves the others");
        [second.window close];
        [controller.window close];
    }
    check_spin(0.3);
}

/*
 * check_browser_window — the main window: its chrome, its toolbar, that it
 * lists the scratch folder, and that closing it releases the controller,
 * its window and its browser views.
 *
 * Inputs:
 *   folder — the folder to open it on
 *   dir    — folder to write the PNGs into
 */
static void
check_browser_window(NSURL *folder, NSString *dir)
{
    __weak FilesMainWindow *weak_controller = nil;
    __weak NSWindow        *weak_window     = nil;
    __weak FilesBrowserView *weak_browser   = nil;

    @autoreleasepool {
        FilesMainWindow *controller = [[FilesMainWindow alloc] init_with_url:folder];
        NSWindow        *window     = controller.window;
        check(window != nil, @"browser: the window is built");
        if (!window) {
            return;
        }
        /* The listing runs on a background queue; give it time to come
         * back and the table time to lay the rows out. */
        check_spin(0.6);

        check_title_bar(window, @"browser");

        NSToolbar *toolbar = window.toolbar;
        check(toolbar != nil, @"browser: it has a toolbar");
        check(window.toolbarStyle == NSWindowToolbarStyleExpanded,
              @"browser: the toolbar is expanded, so the title bar is above it");
        check(toolbar.displayMode == NSToolbarDisplayModeIconOnly,
              @"browser: the toolbar is icon-only");
        check(!toolbar.allowsUserCustomization,
              @"browser: the toolbar is not user-customisable");
        check(toolbar.items.count > 0,
              [NSString stringWithFormat:@"browser: the toolbar has items (%lu)",
                  (unsigned long)toolbar.items.count]);

        FilesBrowserView *browser = controller.active_browser;
        check(browser != nil, @"browser: it has an active browser view");

        check_snapshots(window, dir, @"browser");
        check_address_bar(controller, folder);

        weak_controller = controller;
        weak_window     = window;
        weak_browser    = browser;

        [window close];
    }
    /* Closing releases the window; the controller goes with the last
     * reference to it. Spin first: AppKit holds a window briefly after a
     * close, through the autorelease pool it closed in. */
    check_spin(0.3);

    check(weak_window == nil,     @"browser: the window is released when it closes");
    check(weak_controller == nil, @"browser: the controller is released with it");
    check(weak_browser == nil,    @"browser: the browser view is released with it");
}

/*
 * check_panel — one of the app's singleton windows: its chrome and its
 * snapshots. These are deliberately kept alive by their +shared accessor,
 * so there is nothing to check about their release.
 *
 * Inputs:
 *   window — the panel's window
 *   label  — what to call it in the output
 *   dir    — folder to write the PNGs into
 */
static void
check_panel(NSWindow *window, NSString *label, NSString *dir)
{
    check(window != nil, [NSString stringWithFormat:@"%@: the window is built", label]);
    if (!window) {
        return;
    }
    check_spin(0.3);
    check_title_bar(window, label);
    check_snapshots(window, dir, label);
    [window close];
}

/*
 * check_info_sidebar — an item's facts arrive from the background, a later
 * selection's win over an earlier one's, and several items show their total.
 *
 * Inputs:
 *   scratch — a folder with notes.txt and page.html, 7 bytes each, and "a folder"
 */
static void
check_info_sidebar(NSURL *scratch)
{
    FilesInfoSidebar *sidebar = [[FilesInfoSidebar alloc] initWithFrame:NSMakeRect(0, 0, 220, 600)];
    NSURL *file   = [scratch URLByAppendingPathComponent:@"notes.txt"];
    NSURL *page   = [scratch URLByAppendingPathComponent:@"page.html"];
    NSURL *folder = [scratch URLByAppendingPathComponent:@"a folder"];
    NSString *one = files_format_bytes(7), *both = files_format_bytes(14);

    [sidebar show_url:file];
    check(check_wait(^bool { return shows_text(sidebar, one) && shows_text(sidebar, @"notes.txt"); }, 5.0),
          "info sidebar: a file's facts are read and shown");
    [sidebar show_url:file];
    [sidebar show_url:folder];
    check(check_wait(^bool { return shows_text(sidebar, @"Folder"); }, 5.0), "info sidebar: a folder's too");
    check_spin(0.3);
    check(shows_text(sidebar, @"a folder") && !shows_text(sidebar, one),
          "info sidebar: the item asked for last is the one shown");
    NSArray<NSURL *> *mixed = @[file, page, folder];
    NSString *total = [both stringByAppendingString:@" (excl. folders)"];
    [sidebar show_urls:mixed];
    check(check_wait(^bool { return shows_text(sidebar, total); }, 5.0),
          "info sidebar: several items show the files' total");
    [sidebar show_urls:mixed];
    [sidebar clear];
    check_spin(0.3);
    check(!shows_text(sidebar, total), "info sidebar: nothing arrives after it was cleared");
}

/*
 * main — builds a scratch folder, then every window, and checks each one.
 *
 * Inputs:
 *   argc, argv — argv[1] is the folder the PNGs are written to
 *
 * Output: 0 when every check passed, 1 otherwise, 2 when it could not run.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "ui_check: run `make test-ui` (it names the snapshot folder)\n");
            return 2;
        }
        NSString     *dir = @(argv[1]);
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                           attributes:nil error:NULL]) {
            fprintf(stderr, "ui_check: cannot write to %s\n", argv[1]);
            return 2;
        }

        /* A folder of our own to browse, so the snapshots do not depend on
         * what happens to be in the user's home folder. */
        NSURL *scratch = [[NSURL fileURLWithPath:NSTemporaryDirectory()]
            URLByAppendingPathComponent:
                [@"files-ui-check-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [fm createDirectoryAtURL:scratch withIntermediateDirectories:YES
                      attributes:nil error:NULL];
        for (NSString *name in @[@"notes.txt", @"page.html", @"photo.jpg", @"archive.zip"]) {
            [@"scratch" writeToURL:[scratch URLByAppendingPathComponent:name]
                        atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        [fm createDirectoryAtURL:[scratch URLByAppendingPathComponent:@"a folder"]
       withIntermediateDirectories:YES attributes:nil error:NULL];
        write_picture([scratch URLByAppendingPathComponent:@"picture.png"]);

        /* An accessory app: windows build and render, but no Dock icon
         * appears and the user's front app keeps the keyboard. */
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp finishLaunching];

        check_browser_window(scratch, dir);
        check_slow_folder(scratch, dir);
        check_grid(scratch, dir);
        check_info_sidebar(scratch);

        [FilesPrefsWindow.shared show_window];
        check_panel(FilesPrefsWindow.shared.window, @"preferences", dir);

        [FilesInfoPanel.shared show_for_url:[scratch URLByAppendingPathComponent:@"notes.txt"]];
        check(check_wait(^bool { return FilesInfoPanel.shared.window.visible; }, 5.0),
              "get-info: shown once the item has been read");
        check_panel(FilesInfoPanel.shared.window, @"get-info", dir);

        [FilesMountsPanel.shared show_panel];
        check_panel(FilesMountsPanel.shared.window, @"all-mounts", dir);

        /* Set Default Apps scans every application on the Mac on a
         * background queue. The window and its chrome are what is checked
         * here; the list the scan fills in is default_apps_test's job. */
        [files_default_apps_panel.shared show_panel];
        check_panel(files_default_apps_panel.shared.window, @"default-apps", dir);

        [fm removeItemAtURL:scratch error:NULL];
        [NSUserDefaults.standardUserDefaults
            removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier
                                          ?: NSProcessInfo.processInfo.processName];

        printf("snapshots in %s\n", dir.UTF8String);
        return check_result();
    }
}
