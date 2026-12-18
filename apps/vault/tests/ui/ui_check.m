/*
 * ui_check — builds Vault's real windows in this process, on a scratch
 * copy of the KDBX sample, and checks them:
 *
 *   - every window has a real title bar: titled, no full-size content
 *     view, an opaque title bar (the house style forbids a header bar);
 *   - the database window's toolbar: present, expanded (the title bar sits
 *     above it), icon-only, not customisable, its search item an
 *     NSSearchToolbarItem;
 *   - in every window, tab and inspector pane, no two visible sibling
 *     views overlap (Preferences once had such a bug, from NSBox content
 *     sizing) and no view has an ambiguous Auto Layout layout;
 *   - the windows a test makes are released when closed (a weak
 *     reference goes nil);
 *   - each renders, in light and in dark appearance, to build/ui.
 *
 * The windows are Vault's: the database window with its entry and group
 * inspectors (each entry inspector tab), Preferences (every tab), Database
 * Settings (every tab), Password Edit, Password Creator and the welcome
 * window.  It needs no Screen Recording or Accessibility permission: the
 * pictures are drawn in process.  The application delegate's own windows
 * (Preferences, Password Creator, welcome) are shown as Vault shows them,
 * briefly, by an accessory application that does not take the keyboard.
 *
 *   ui_check <snapshot dir>
 *
 * Output: exit status 0 when every check passed, 1 otherwise, 2 when it
 * could not run.
 */

#import "check.h"
#import "MPDatabaseSettingsWindowController.h"
#import "MPDocumentSplitViewController.h"
#import "MPDocumentWindowController.h"
#import "MPInspectorViewController.h"
#import "MPPasswordCreatorViewController.h"
#import "MPPasswordEditWindowController.h"
#import "MPPreferencesWindowController.h"
#include "shared_look.h"
#import "MPWelcomeViewController.h"

static NSString *snapshot_dir;

/*
 * is_shown — whether a view is drawn: not hidden, not transparent, not
 * empty.
 *
 * Inputs:
 *   view — the view
 *
 * Output: YES when it is drawn.
 */
static BOOL
is_shown(NSView *view)
{
    return !view.hidden && view.alphaValue > 0.01 && view.frame.size.width > 0.5 && view.frame.size.height > 0.5;
}

/*
 * is_private — whether a view is one of AppKit's private parts (a class
 * named with a leading underscore, Swift ones included).
 *
 * Inputs:
 *   view — the view
 *
 * Output: YES when it is.
 */
static BOOL
is_private(NSView *view)
{
    return [NSStringFromClass(view.class) hasPrefix:@"_"];
}

/*
 * checks_siblings — whether the subviews of a view are a layout someone
 * made, to be checked for overlaps: those of Vault's own views and of the
 * public AppKit containers it lays views out in.  Not the insides of
 * AppKit's other views (controls, scroll views, table rows, split view
 * dividers), which AppKit stacks over one another by design.
 *
 * Inputs:
 *   view — the parent view
 *
 * Output: YES when its subviews should not overlap.
 */
static BOOL
checks_siblings(NSView *view)
{
    static NSBundle *appkit;
    static NSSet    *containers;

    if (appkit == nil) {
        appkit     = [NSBundle bundleForClass:NSView.class];
        containers = [NSSet setWithArray:@[ NSView.class, NSStackView.class, NSGridView.class, NSBox.class,
                                            NSSplitView.class, NSTableCellView.class ]];
    }
    return [NSBundle bundleForClass:view.class] != appkit || [containers containsObject:view.class];
}

/*
 * describe — a view as the failure report names it.
 *
 * Inputs:
 *   view — the view
 *
 * Output: its class, its text or title when it has one, and its frame.
 */
static NSString *
describe(NSView *view)
{
    NSString *text = @"";
    if ([view respondsToSelector:@selector(stringValue)] && [view isKindOfClass:NSControl.class]) {
        text = [NSString stringWithFormat:@" \"%@\"", [(NSControl *)view stringValue]];
    }
    if ([view isKindOfClass:NSButton.class] || [view isKindOfClass:NSBox.class]) {
        text = [NSString stringWithFormat:@" \"%@\"", [(id)view title]];
    }
    if ([view isKindOfClass:NSStackView.class]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (NSView *arranged in [(NSStackView *)view arrangedSubviews]) {
            [parts addObject:describe(arranged)];
        }
        text = [NSString stringWithFormat:@" [%@]", [parts componentsJoinedByString:@", "]];
    }
    return [NSString stringWithFormat:@"%@%@ %@", view.class, text, NSStringFromRect(view.frame)];
}

/*
 * collect_layout_problems — walk a view tree, noting every pair of shown
 * sibling views that overlap and every view whose layout is ambiguous.
 *
 * Inputs:
 *   view     — the root of the tree
 *   problems — receives one line per problem
 *
 * Output: none
 */
static void
collect_layout_problems(NSView *view, NSMutableArray<NSString *> *problems)
{
    if (!is_private(view) && view.hasAmbiguousLayout) {
        [problems addObject:[@"ambiguous layout: " stringByAppendingString:describe(view)]];
    }
    NSArray<NSView *> *shown = [view.subviews filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(NSView *subview, NSDictionary *bindings) {
            return is_shown(subview) && !is_private(subview);
        }]];
    if (checks_siblings(view)) {
        for (NSUInteger i = 0; i < shown.count; i++) {
            for (NSUInteger j = i + 1; j < shown.count; j++) {
                /* Alignment rectangles: what is drawn, without the room a
                 * push button's frame keeps around its bezel. */
                NSRect overlap = NSIntersectionRect([shown[i] alignmentRectForFrame:shown[i].frame],
                                                    [shown[j] alignmentRectForFrame:shown[j].frame]);
                if (overlap.size.width > 0.5 && overlap.size.height > 0.5) {
                    [problems addObject:[NSString stringWithFormat:@"overlap in %@: %@ and %@", view.class,
                                                                   describe(shown[i]), describe(shown[j])]];
                }
            }
        }
    }
    for (NSView *subview in shown) {
        collect_layout_problems(subview, problems);
    }
}

/*
 * check_layout — lay a window out and check its content for overlapping
 * siblings and ambiguous layouts, listing each problem under the result.
 *
 * Inputs:
 *   window — the window
 *   label  — what to call it in the output
 *
 * Output: none
 */
static void
check_layout(NSWindow *window, NSString *label)
{
    NSMutableArray<NSString *> *problems = [NSMutableArray array];

    [window layoutIfNeeded];
    [window.contentView layoutSubtreeIfNeeded];
    collect_layout_problems(window.contentView, problems);
    check(problems.count == 0, [NSString stringWithFormat:@"%@: no overlapping siblings, no ambiguous layout", label]);
    for (NSString *problem in problems) {
        printf("     %s\n", problem.UTF8String);
    }
}

/*
 * snapshot — render a window, title bar and toolbar included (its frame
 * view, not only the content), to a PNG.
 *
 * Inputs:
 *   window — the window; it need not be on screen
 *   name   — the file's base name
 *
 * Output: YES when the file was written.
 */
static BOOL
snapshot(NSWindow *window, NSString *name)
{
    NSView *frame_view = window.contentView.superview;

    [window layoutIfNeeded];
    [window display];
    check_spin(0.1);
    NSBitmapImageRep *rep = [frame_view bitmapImageRepForCachingDisplayInRect:frame_view.bounds];
    [frame_view cacheDisplayInRect:frame_view.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length > 0
           && [png writeToFile:[snapshot_dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]
                    atomically:YES];
}

/*
 * check_view — the layout checks and the light and dark snapshots of a
 * window as it stands: one tab, pane or state of it.  The window's own
 * appearance is set, so each picture has a known appearance whatever the
 * Mac uses, and is put back after.
 *
 * Inputs:
 *   window — the window
 *   name   — base name of the snapshots and label in the output
 *
 * Output: none
 */
static void
check_view(NSWindow *window, NSString *name)
{
    NSAppearance *was = window.appearance;

    check_layout(window, name);
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    BOOL light = snapshot(window, [name stringByAppendingString:@"-light"]);
    window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    BOOL dark = snapshot(window, [name stringByAppendingString:@"-dark"]);
    window.appearance = was;
    check(light && dark, [NSString stringWithFormat:@"%@: renders in light and dark", name]);
}

/*
 * check_title_bar — a real title bar, not a header bar.
 *
 * Inputs:
 *   window — the window (nil fails every check)
 *   label  — what to call it in the output
 *
 * Output: none
 */
static void
check_title_bar(NSWindow *window, NSString *label)
{
    check(window != nil && (window.styleMask & NSWindowStyleMaskTitled) != 0,
          [NSString stringWithFormat:@"%@: a titled window", label]);
    check(window != nil && (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0,
          [NSString stringWithFormat:@"%@: no full-size content view", label]);
    check(window != nil && !window.titlebarAppearsTransparent,
          [NSString stringWithFormat:@"%@: an opaque title bar", label]);
}

/*
 * check_toolbar — the database window's toolbar.
 *
 * Inputs:
 *   window — the database window
 *
 * Output: none
 */
static void
check_toolbar(NSWindow *window)
{
    NSToolbar *toolbar = window.toolbar;
    BOOL       search  = NO;

    check(toolbar != nil, @"database: it has a toolbar");
    check(window.toolbarStyle == NSWindowToolbarStyleExpanded, @"database: the toolbar is expanded, below the title bar");
    check(toolbar.displayMode == NSToolbarDisplayModeIconOnly, @"database: the toolbar is icon-only");
    check(!toolbar.allowsUserCustomization, @"database: the toolbar is not customisable");
    for (NSToolbarItem *item in toolbar.items) {
        search = search || [item isKindOfClass:NSSearchToolbarItem.class];
    }
    check(search, @"database: its search item is an NSSearchToolbarItem");
}

/*
 * check_inspectors — the database window with the inspector open, on the
 * sample's entry (each of its General, Files and Auto-Type tabs) and on
 * its root group.
 *
 * Inputs:
 *   document   — the unlocked sample
 *   controller — its window controller
 *
 * Output: none
 */
static void
check_inspectors(MPDocument *document, MPDocumentWindowController *controller)
{
    MPDocumentSplitViewController *split =
        (MPDocumentSplitViewController *)controller.window.contentViewController;
    id entry_inspector = [split.inspectorViewController valueForKey:@"entryViewController"];
    NSArray *tabs = @[ @"general", @"files", @"autotype" ];

    [controller showInspector:nil];
    document.selectedEntries = @[ document.tree.allEntries.firstObject ];
    check_spin(0.3);
    check_view(controller.window, @"database");
    for (NSUInteger tab = 0; tab < tabs.count; tab++) {
        [entry_inspector setValue:@(tab) forKey:@"activeTab"];
        check_spin(0.1);
        check_view(controller.window, [@"inspector-entry-" stringByAppendingString:tabs[tab]]);
    }
    [entry_inspector setValue:@0 forKey:@"activeTab"];
    document.selectedGroups = @[ document.root ];
    check_spin(0.3);
    check_view(controller.window, @"inspector-group");
}

/*
 * check_database_window — the database window on the unlocked sample: its
 * chrome, toolbar and inspectors, then that closing it releases the
 * window and its controller.
 *
 * Inputs:
 *   document — the unlocked sample
 *
 * Output: none
 */
static void
check_database_window(MPDocument *document)
{
    __weak MPDocumentWindowController *weak_controller = nil;
    __weak NSWindow                   *weak_window     = nil;

    @autoreleasepool {
        [document makeWindowControllers];
        MPDocumentWindowController *controller = document.windowControllers.firstObject;
        NSWindow                   *window     = controller.window;
        check(window != nil, @"database: the window is built");
        if (window == nil) {
            return;
        }
        check_spin(0.3);
        check_title_bar(window, @"database");
        check_toolbar(window);
        check_inspectors(document, controller);

        weak_controller = controller;
        weak_window     = window;
        [window close];
        [document removeWindowController:controller];
    }
    check_spin(0.3);
    check(weak_window == nil, @"database: the window is released when it closes");
    check(weak_controller == nil, @"database: its controller is released with it");
}

/*
 * check_preferences — Preferences, every tab, shown as the Preferences
 * menu item shows it; then that the window goes with its controller.
 *
 * Inputs: none
 * Output: none
 */
static void
check_preferences(void)
{
    __weak NSWindow *weak_window = nil;
    NSArray *tabs = @[ @"general", @"security", @"integration", @"workflow", @"plugins" ];

    @autoreleasepool {
        MPPreferencesWindowController *controller = [[MPPreferencesWindowController alloc] init];
        check_title_bar(controller.window, @"preferences");
        for (NSUInteger tab = MPPreferencesTabGeneral; tab <= MPPreferencesTabPlugins; tab++) {
            [controller showPreferencesTab:tab];
            check_spin(0.2);
            check_view(controller.window, [@"preferences-" stringByAppendingString:tabs[tab]]);
            check(controller.window.toolbar == nil && controller.shown_section != nil &&
                  controller.window.contentMinSize.width >= shared_look_settings_w,
                  [@"preferences: the apps' Settings window, showing " stringByAppendingString:tabs[tab]]);
        }
        weak_window = controller.window;
        [controller close];
    }
    check_spin(0.3);
    check(weak_window == nil, @"preferences: the window is released with its controller");
}

/*
 * check_document_sheet — a sheet window controller of the database
 * (Database Settings, Password Edit), made as the database window makes
 * it: its chrome and layout, then that it is released once the document
 * lets it go.
 *
 * Inputs:
 *   document         — the unlocked sample
 *   controller_class — the sheet's controller class
 *   tabs             — names of its tabs, shown in turn by show_tab; nil
 *                      for a sheet without tabs
 *   show_tab         — shows a tab of the controller, by index; NULL for none
 *   label            — what to call it in the output
 *
 * Output: none
 */
static void
check_document_sheet(MPDocument *document, Class controller_class, NSArray<NSString *> *tabs,
                     void (^show_tab)(id controller, NSUInteger tab), NSString *label)
{
    __weak NSWindowController *weak_controller = nil;
    __weak NSWindow           *weak_window     = nil;
    BOOL                       built           = YES;

    @autoreleasepool {
        NSWindowController *controller = [[controller_class alloc] init];
        weak_controller = controller;
        /* Building the window runs Vault's code, which may assert; that is
         * a failure of this window, and the other windows still get checked. */
        @try {
            [document addWindowController:controller];
            NSWindow *window = controller.window;
            weak_window      = window;
            check_title_bar(window, label);
            check_spin(0.2);
            if (tabs == nil) {
                check_view(window, label);
            }
            for (NSUInteger tab = 0; tab < tabs.count; tab++) {
                show_tab(controller, tab);
                check_spin(0.1);
                check_view(window, [NSString stringWithFormat:@"%@-%@", label, tabs[tab]]);
            }
        } @catch (NSException *exception) {
            built = NO;
            check(NO, [NSString stringWithFormat:@"%@: the window builds without an exception (%@: %@)", label,
                                                 exception.name, exception.reason]);
        }
        [document removeWindowController:controller];
    }
    if (!built) {
        return; /* an exception part way through can leave references behind */
    }
    check_spin(0.3);
    check(weak_controller == nil && weak_window == nil,
          [NSString stringWithFormat:@"%@: the window and its controller are released", label]);
}

/*
 * app_window — the visible window whose content a view controller of a
 * class manages: how the delegate's own windows are found.
 *
 * Inputs:
 *   content_class — the content view controller's class
 *
 * Output: the window, or nil.
 */
static NSWindow *
app_window(Class content_class)
{
    for (NSWindow *window in NSApp.windows) {
        if (window.visible && [window.contentViewController isKindOfClass:content_class]) {
            return window;
        }
    }
    return nil;
}

/*
 * check_app_window — one of the application delegate's windows (kept
 * for the life of the app, so not checked for release): its chrome,
 * layout and snapshots, then it is put away.
 *
 * Inputs:
 *   window — the window, already shown
 *   label  — what to call it in the output
 *
 * Output: none
 */
static void
check_app_window(NSWindow *window, NSString *label)
{
    check(window != nil, [NSString stringWithFormat:@"%@: the window is shown", label]);
    if (window == nil) {
        return;
    }
    check_spin(0.3);
    check_title_bar(window, label);
    check_view(window, label);
    [window orderOut:nil];
}

/*
 * main — build every window and check each one.
 *
 * Inputs:
 *   argc, argv — argv[1] is the folder for the snapshots
 *
 * Output: 0 when every check passed, 1 otherwise, 2 when it could not run.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        if (argc < 2) {
            fprintf(stderr, "ui_check: run `make test-ui` (it names the snapshot folder)\n");
            return 2;
        }
        snapshot_dir = @(argv[1]);
        MPAppDelegate *delegate = check_launch_app();

        MPDocument *document = check_open_sample(@"Test_Password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }
        check_database_window(document);
        check_preferences();

        /* Closing the database window closed its document, so the sheets
         * get a document of their own, unlocked as Vault requires. */
        document = check_open_sample(@"Test_Password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }

        check_document_sheet(document, MPDatabaseSettingsWindowController.class,
                             @[ @"general", @"security", @"advanced" ], ^(id controller, NSUInteger tab) {
            [(MPDatabaseSettingsWindowController *)controller showSettingsTab:tab];
        }, @"database-settings");
        check_document_sheet(document, MPPasswordEditWindowController.class, nil, NULL, @"password-edit");

        [delegate showPasswordCreator:nil];
        check_app_window(app_window(MPPasswordCreatorViewController.class), @"password-creator");
        [delegate showWelcomeWindow];
        check_app_window(app_window(MPWelcomeViewController.class), @"welcome");

        [document close];
        printf("snapshots in %s\n", snapshot_dir.UTF8String);
        return check_result();
    }
}
