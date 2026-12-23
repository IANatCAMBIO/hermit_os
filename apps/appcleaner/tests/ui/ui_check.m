/*
 * ui_check.m — AppCleaner's windows built in-process: the main window's
 * chrome in both modes, the menus' and toolbar's commands, the review panel
 * on made-up plans, the scan's progress panel and Settings, with light and
 * dark PNG snapshots.  Nothing is ever confirmed on a real file, so nothing
 * is moved.  Needs no Screen Recording or Accessibility permission.
 *
 *   ui_check <snapshot dir>
 */
#import "app_delegate.h"
#import "app_prefs.h"
#import "drop_view.h"
#import "review_panel.h"
#import "shared_progress.h"
#import "settings_window.h"
#import "shared_ui.h"

#include "identity.h"
#include "scan.h"
#include "test_check.h"

/*
 * find — the first view of a class under another, with a given title if it is
 * a button.
 *
 * Inputs:
 *   root  — where to look
 *   class — the class
 *   title — the button's title; nil for any
 * Output:
 *   the view, or nil.
 */
static id
find(NSView *root, Class class, NSString *title)
{
    if ([root isKindOfClass:class] && (title == nil || [((NSButton *)root).title isEqualToString:title])) {
        return root;
    }
    for (NSView *view in root.subviews) {
        id found = find(view, class, title);

        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * window_titled — a visible window by its title.
 *
 * Inputs:
 *   title — the title
 * Output:
 *   the window, or nil.
 */
static NSWindow *
window_titled(NSString *title)
{
    for (NSWindow *window in NSApp.windows) {
        if (window.visible && [window.title isEqualToString:title]) {
            return window;
        }
    }
    return nil;
}

/*
 * snapshot — render a window, title bar included, to two PNGs, light and dark.
 *
 * Inputs:
 *   window — the window
 *   dir    — the folder
 *   name   — the files' name, without -light or -dark
 */
static void
snapshot(NSWindow *window, NSString *dir, NSString *name)
{
    static NSString *const looks[] = { @"light", @"dark" };

    for (int i = 0; i < 2; i++) {
        NSView *frame = window.contentView.superview;
        NSString *file = [NSString stringWithFormat:@"%@/%@-%@.png", dir, name, looks[i]];
        NSBitmapImageRep *rep;

        window.appearance = [NSAppearance appearanceNamed:i == 0 ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
        [frame layoutSubtreeIfNeeded];
        check_spin(0.1);
        [window displayIfNeeded];
        rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES],
              [@"snapshot: " stringByAppendingString:file.lastPathComponent]);
    }
    window.appearance = nil;
}

/*
 * command_item — the menu item of a command.
 *
 * Inputs:
 *   title — the item's title before it is validated
 * Output:
 *   the item, validated; nil if there is none.
 */
static NSMenuItem *
command_item(NSString *title)
{
    for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
        NSMenuItem *item = [menu.submenu itemWithTitle:title];

        if (item != nil) {
            [menu.submenu update];
            return item;
        }
    }
    return nil;
}

/*
 * made_up_plan — a plan of files that do not exist.
 *
 * Inputs:
 *   name   — its name
 *   ticked — how many of its four files are ticked
 * Output:
 *   the plan.
 */
static delete_plan *
made_up_plan(NSString *name, int ticked)
{
    delete_plan *plan = [[delete_plan alloc] init];

    plan.name = name;
    plan.entries = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        plan_entry *entry = [[plan_entry alloc] init];

        entry.path = [NSString stringWithFormat:@"/nonexistent/Library/Application Support/%@/file %d", name, i];
        entry.size = 1000 * (i + 1);
        entry.selected = i < ticked;
        [plan.entries addObject:entry];
    }
    plan.bundle_path = plan.entries.firstObject.path;
    return plan;
}

/*
 * test_window — the main window, in both modes, and its commands.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
test_window(NSString *dir)
{
    NSWindow *window = window_titled(@CLEANER_APP_NAME);
    NSTableView *table = find(window.contentView, NSTableView.class, nil);
    drop_view *dropzone = find(window.contentView, drop_view.class, nil);
    NSMenuItem *toggle, *delete;
    CGFloat top;

    if (!check(window != nil && table != nil && dropzone != nil, "window: it is there")) {
        return;
    }
    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent &&
          (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 &&
          window.titleVisibility == NSWindowTitleVisible, "chrome: an ordinary title bar");
    check(window.toolbar.items.count == 4 && window.toolbarStyle == NSWindowToolbarStyleExpanded &&
          window.toolbar.displayMode == NSToolbarDisplayModeIconOnly && !window.toolbar.allowsUserCustomization,
          "chrome: the toolbar");
    for (NSToolbarItem *item in window.toolbar.items) {
        check([item.itemIdentifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier] || item.image != nil,
              [@"chrome: a picture on " stringByAppendingString:item.itemIdentifier]);
    }
    check(!table.enclosingScrollView.hidden && dropzone.hidden, "list: shown first");
    check((window.styleMask & NSWindowStyleMaskResizable) != 0, "list: resizable");
    check(NSHeight(window.contentLayoutRect) == NSHeight(table.enclosingScrollView.frame),
          "list: all of the window under the toolbar");

    delete = command_item(@"Delete App…");
    check(delete != nil && !delete.enabled, "delete: not without a selection");
    snapshot(window, dir, @"list");

    toggle = command_item(@"Show Dropzone");
    top = NSMaxY(window.frame);
    [NSApp sendAction:toggle.action to:toggle.target from:toggle];
    check_spin(0.5);
    check(!dropzone.hidden && table.enclosingScrollView.hidden, "dropzone: shown");
    check(NSEqualSizes(window.contentLayoutRect.size, NSMakeSize(200, 200)), "dropzone: 200 by 200 under the toolbar");
    check(NSMaxY(window.frame) == top, "dropzone: the window's top stays put");
    check((window.styleMask & NSWindowStyleMaskResizable) == 0, "dropzone: not resizable");
    [toggle.menu update];
    check_str(toggle.title, @"Show List", @"dropzone: the command now shows the list");
    snapshot(window, dir, @"dropzone");
    [NSApp sendAction:toggle.action to:toggle.target from:toggle];
    check_spin(0.5);
    check(dropzone.hidden && NSHeight(window.contentLayoutRect) > 400, "list: back, at its size");
}

/*
 * test_drop — a dropped app leads to the review panel, and Cancel to nothing.
 *
 * Inputs:
 *   home — the scratch home folder, where the app is made up
 */
static void
test_drop(NSString *home)
{
    NSWindow *window = window_titled(@CLEANER_APP_NAME);
    drop_view *dropzone = find(window.contentView, drop_view.class, nil);
    NSString *app = [home stringByAppendingPathComponent:@"Applications/Zzqxwidget.app"];
    NSString *contents = [app stringByAppendingPathComponent:@"Contents"];
    NSWindow *panel;

    [NSFileManager.defaultManager createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{ @"CFBundleIdentifier" : @"com.example.zzqxwidget" }
        writeToURL:[NSURL fileURLWithPath:[contents stringByAppendingPathComponent:@"Info.plist"]] error:NULL];
    dropzone.on_drop(@[ app ]);
    check([window.title isEqualToString:@"Scanning…"] && !dropzone.enabled, "drop: the window says it is scanning");
    check(!command_item(@"Scan for Orphan Files…").enabled, "drop: nothing else can start meanwhile");
    check_wait(^bool { return window_titled(@"Delete App") != nil; }, 60);
    panel = window_titled(@"Delete App");
    if (!check(panel != nil, "drop: the review panel comes")) {
        return;
    }
    [find(panel.contentView, NSButton.class, @"Cancel") performClick:nil];
    check(!panel.visible && [window.title isEqualToString:@CLEANER_APP_NAME] && dropzone.enabled,
          "drop: Cancel closes it and the window is ready again");
    check([NSFileManager.defaultManager fileExistsAtPath:app], "drop: and the app is still there");
}

/*
 * test_review — the review panel's ticks, and both of its answers.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
test_review(NSString *dir)
{
    __block int answers = 0;
    __block BOOL answer = NO;
    __weak review_panel *gone;

    for (int round = 0; round < 3; round++) {
        @autoreleasepool {
            NSArray<delete_plan *> *plans = @[ made_up_plan(@"One", 2), made_up_plan(@"Two", 0) ];
            review_panel *panel = [[review_panel alloc] init_with_plans:plans];
            NSButton *trash, *stub, *heading;
            NSTableView *table;

            plans[1].note = @"Left by Two, which is no longer installed; safe to remove. This note is long enough to "
                             "need a second line in a panel of the usual width, as many of Claude's notes are.";
            panel = [[review_panel alloc] init_with_plans:plans];
            panel.title = @"Delete Apps";
            panel.question = @"Delete One, Two?";
            panel.warning = @"Enhanced matching goes by part of a name, and can include unrelated files.";
            panel.icons = @[ [NSImage imageNamed:NSImageNameApplicationIcon] ];
            panel.list_h = 260;
            panel.width_key = pref_review_width;
            panel.offers_stub = YES;
            panel.leaves_stub = YES;
            [panel show_over:nil done:^(BOOL confirmed) {
                answers++;
                answer = confirmed;
            }];
            gone = panel;
            table = find(panel.window.contentView, NSTableView.class, nil);
            trash = find(panel.window.contentView, NSButton.class, @"Move to Trash");
            stub = find(panel.window.contentView, NSButton.class, @"Leave a stub .app");
            answers = 0;
            if (round == 0) {
                check(table.numberOfRows == 11, "review: a row per app, file and note");
                check(trash.enabled && stub.enabled && stub.state == NSControlStateValueOn, "review: its buttons");
                check(trash.keyEquivalent.length == 0, "review: Return does not delete");
                heading = find([table viewAtColumn:0 row:0 makeIfNecessary:YES], NSButton.class, nil);
                check(heading.state == NSControlStateValueMixed, "review: a part-ticked app");
                [heading performClick:nil];
                check(![[plans[0].entries valueForKey:@"selected"] containsObject:@NO], "review: a click ticks it all");
                heading = find([table viewAtColumn:0 row:0 makeIfNecessary:YES], NSButton.class, nil);
                [heading performClick:nil];
                check(![[plans[0].entries valueForKey:@"selected"] containsObject:@YES], "review: another, none");
                check(!trash.enabled && !stub.enabled, "review: and then nothing can be moved");
                snapshot(panel.window, dir, @"review");
                [panel.window performClose:nil];
                check(answers == 1 && !answer, "review: the close box is Cancel");
                check(plans[0].entries.count == 4, "review: which leaves the plans alone");
            } else if (round == 1) {
                [panel.window cancelOperation:nil];
                check(answers == 1 && !answer, "review: so is Escape");
            } else {
                [trash performClick:nil];
                check(answers == 1 && answer, "review: Move to Trash");
                check(plans[0].entries.count == 2 && plans[1].entries.count == 0, "review: only what is ticked is left");
                check(panel.leaves_stub, "review: and the stub was asked for");
            }
            check(!panel.window.visible, "review: the panel is gone");
        }
    }
    check_spin(0.3);
    check(gone == nil, "lifetime: the answered panel is released");
}

/*
 * test_progress — the scan's panel, and that closing it cancels.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
test_progress(NSString *dir)
{
    shared_progress *progress = [[shared_progress alloc] init_with_headline:@"Looking for orphan files…"
                                                                 symbol:@"doc.text.magnifyingglass"];
    NSButton *cancel = nil;
    NSWindow *window = nil;

    [progress show_over:nil];
    check([progress report:"/nonexistent/Library/Application Support"], "progress: the scan may go on");
    check_spin(0.2);
    for (NSWindow *each in NSApp.windows) {
        if (each.visible && (cancel = find(each.contentView, NSButton.class, @"Cancel")) != nil) {
            window = each;
            break;
        }
    }
    if (!check(cancel != nil, "progress: a panel with Cancel")) {
        return;
    }
    snapshot(window, dir, @"progress");
    [cancel performClick:nil];
    check(progress.cancelled && ![progress report:"/"], "progress: Cancel stops the scan");

    progress = [[shared_progress alloc] init_with_headline:@"Again" symbol:@"trash"];
    [progress show_over:nil];
    [progress close];
    check(!progress.cancelled, "progress: ending is not cancelling");
}

/*
 * test_settings — the Settings window writes what is chosen.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
test_settings(NSString *dir)
{
    settings_window *settings = settings_window.shared;
    NSView *root = settings.window.contentView;
    NSButton *deep, *enhanced, *claude;

    [settings showWindow:nil];
    check(settings.window.toolbar == nil, "settings: no toolbar");
    deep = find(root, NSButton.class, @"Deep");
    enhanced = find(root, NSButton.class, @"Enhanced");
    check(enhanced.state == NSControlStateValueOn, "settings: Enhanced is the default");
    [deep performClick:nil];
    check(app_prefs_sensitivity() == SCAN_SENSITIVITY_DEEP && enhanced.state == NSControlStateValueOff,
          "settings: another level");
    snapshot(settings.window, dir, @"settings-matching");
    [settings show_section:@"orphans"];
    check_spin(0.5);
    claude = find(root, NSButton.class, @"Have Claude Code review what a scan finds");
    check(claude.state == NSControlStateValueOn, "settings: Claude reviews by default");
    [claude performClick:nil];
    check(![NSUserDefaults.standardUserDefaults boolForKey:pref_ask_claude], "settings: and can be told not to");
    snapshot(settings.window, dir, @"settings-orphans");
    [settings.window close];
}

/*
 * main — build the app as launching does, and check its windows.
 */
int
main(int argc, char *argv[])
{
    NSString *home = @(getenv("HOME") ?: "");
    NSString *domain = NSProcessInfo.processInfo.processName;   /* the test has no bundle */

    if (argc < 2 || ![home containsString:@"/dev/test/"]) {
        fprintf(stderr, "usage: ui_check <snapshot dir>, with HOME under dev/test/ (make test-ui)\n");
        return 2;
    }
    @autoreleasepool {
        app_delegate *delegate = [[app_delegate alloc] init];

        [NSUserDefaults.standardUserDefaults removePersistentDomainForName:domain];
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        NSApp.delegate = delegate;
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"test" object:nil]];
        check_spin(1.5);
        check([delegate applicationShouldTerminate:NSApp] == NSTerminateNow, "quit: at once when nothing is going on");
        test_window(@(argv[1]));
        test_drop(home);
        test_review(@(argv[1]));
        test_progress(@(argv[1]));
        test_settings(@(argv[1]));
        [NSUserDefaults.standardUserDefaults removePersistentDomainForName:domain];
    }
    return check_result();
}
