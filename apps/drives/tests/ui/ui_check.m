/*
 * ui_check.m — Drives' windows built in-process on made-up drives: the first
 * steps, the list, mounting and unmounting from the menus, Settings and
 * Activity, with light and dark PNG snapshots.
 *
 *   ui_check <snapshot dir>
 */
#import "activity_window.h"
#import "app_delegate.h"
#import "graph_view.h"
#import "mount_links.h"
#import "settings_window.h"

#include "check.h"
#include "fakes.h"
#include "identity.h"
#include "look.h"
#include "test_ui.h"

static const double limit = 5.0;

/*
 * test_chrome — the title bar, the toolbar and the menus.
 *
 * Inputs:
 *   window — the window
 */
static void
test_chrome(NSWindow *window)
{
    size_t count = 0;
    const shared_command_t *table = shared_commands_table(&count);

    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent &&
          (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 &&
          window.titleVisibility == NSWindowTitleVisible, "chrome: an ordinary title bar");
    check(window.toolbarStyle == NSWindowToolbarStyleExpanded && !window.toolbar.allowsUserCustomization &&
          window.toolbar.displayMode == NSToolbarDisplayModeIconOnly, "chrome: the toolbar");
    for (NSToolbarItem *item in window.toolbar.items) {
        const shared_command_t *command = shared_command_find(item.itemIdentifier);

        check(command == NULL || command->icon == nil || item.image != nil,
              [@"chrome: a picture on " stringByAppendingString:item.itemIdentifier]);
    }
    for (size_t i = 0; i < count; i++) {
        check(menu_item(table[i].ident) != nil, [@"menus: " stringByAppendingString:table[i].ident]);
    }
}

/*
 * test_first_steps — what the window says before there is a client, and
 * before the user has signed in.
 *
 * Inputs:
 *   window  — the window
 *   session — the sign-in
 *   dir     — the snapshots' folder
 */
static void
test_first_steps(NSWindow *window, fake_session *session, NSString *dir)
{
    __block NSButton *button;

    check_wait(^bool {
        button = find(window.contentView, NSButton.class, @"Open Settings…");
        return button != nil;
    }, limit);
    check(button != nil, "first: Settings, for the client");
    snapshot(window, dir, @"first");
    [button performClick:nil];
    check_spin(0.3);
    check(settings_window.shared.window.visible, "first: which open");
    snapshot(settings_window.shared.window, dir, @"settings-google");
    [settings_window.shared close];

    session.has_client = YES;
    choose(@"refresh");
    check_wait(^bool { return find(window.contentView, NSButton.class, @"Sign In to Google…") != nil; }, limit);
    check(find(window.contentView, NSButton.class, @"Sign In to Google…") != nil, "first: then signing in");
    check(!menu_item(@"mount").enabled, "first: nothing to mount yet");
    snapshot(window, dir, @"sign-in");
}

/*
 * select_row — select a drive by its name.
 *
 * Inputs:
 *   list — the list
 *   name — the drive
 */
static void
select_row(NSTableView *list, NSString *name)
{
    for (NSInteger row = 0; row < list.numberOfRows; row++) {
        if ([cell_text(list, row, @"name") isEqualToString:name]) {
            [list selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
            return;
        }
    }
    check(false, [@"list: there is " stringByAppendingString:name]);
}

/*
 * state — what the list says of the drive selected.
 *
 * Inputs:
 *   list  — the list
 *   ident — the column
 *
 * Output: the text.
 */
static NSString *
state(NSTableView *list, NSString *ident)
{
    return list.selectedRow >= 0 ? cell_text(list, list.selectedRow, ident) : nil;
}

/*
 * test_list — the drives, mounted and unmounted from the menus.
 *
 * Inputs:
 *   window  — the window
 *   session — the sign-in
 *   mounted — the mounts
 *   dir     — the snapshots' folder
 */
static void
test_list(NSWindow *window, fake_session *session, fake_mounts *mounted, NSString *dir)
{
    NSTableView *list = find(window.contentView, NSTableView.class, nil);
    NSString *link = [NSHomeDirectory() stringByAppendingPathComponent:@"Garden"];

    session.signed_in = YES;
    choose(@"refresh");
    check_wait(^bool { return find(window.contentView, NSTableView.class, nil) != nil; }, limit);
    list = find(window.contentView, NSTableView.class, nil);
    check_wait(^bool { return list.numberOfRows == 5; }, limit);
    check(list.numberOfRows == 5, "list: every drive");
    check_str(menu_item(@"account").title, @"Sign Out…", @"list: signing out is offered");

    select_row(list, @"My Drive");
    check(menu_item(@"mount").enabled && !menu_item(@"unmount").enabled, "list: one that can be mounted");
    choose(@"mount");
    check_wait(^bool { return [state(list, @"state") isEqualToString:@"● Mounted"]; }, limit);
    check_str(state(list, @"state"), @"● Mounted", @"mount: said in the list");
    check_str(state(list, @"access"), @"Read and write", @"mount: to write");
    check(!menu_item(@"mount").enabled && menu_item(@"unmount").enabled && menu_item(@"reveal").enabled,
          "mount: the commands follow");

    select_row(list, @"Garden Club");
    choose(@"mount-read-only");
    check_wait(^bool { return [state(list, @"state") isEqualToString:@"● Mounted"]; }, limit);
    check_str(state(list, @"access"), @"Read only", @"mount: read only");
    mount_link_set(mounted.mounted.lastObject.ident, link, mounted.mounted.lastObject.folder, NULL);
    choose(@"refresh");
    check_wait(^bool { return [state(list, @"link") isEqualToString:@"~/Garden"]; }, limit);
    check_str(state(list, @"link"), @"~/Garden", @"link: in the list");
    check(menu_item(@"remove-link").enabled, "link: can be removed");
    snapshot(window, dir, @"drives");

    mounted.refuses = YES;
    select_row(list, @"Recipes");
    choose(@"mount");
    check_wait(^bool { return window_with(@"OK") != nil; }, limit);
    check(window_with(@"OK") != nil, "mount: a failure is told");
    [find(window_with(@"OK").contentView, NSButton.class, @"OK") performClick:nil];

    mounted.not_allowed = YES;
    choose(@"mount");
    check_wait(^bool { return window_with(@"Open System Settings") != nil; }, limit);
    if (check(window_with(@"Open System Settings") != nil, "not allowed: told how to")) {
        snapshot(window_with(@"Open System Settings"), dir, @"not-allowed");
        [find(window_with(@"Open System Settings").contentView, NSButton.class, @"Cancel") performClick:nil];
    }
    check_str(state(list, @"state"), @"● Not allowed", @"not allowed: said in the list");
    mounted.not_allowed = NO;
    choose(@"unmount");
    check_wait(^bool { return mounted.mounted.count == 2 && list.numberOfRows == 5 &&
                              [state(list, @"state") isEqualToString:@"Not mounted"]; }, limit);
    check(mounted.mounted.count == 2 && list.numberOfRows == 5, "unmount: the drive is still listed");
    choose(@"account");
    check(window_with(@"Sign Out") != nil, "sign out: asks first");
    [find(window_with(@"Sign Out").contentView, NSButton.class, @"Cancel") performClick:nil];
}

/*
 * test_graph — a graph with made-up samples.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
test_graph(NSString *dir)
{
    static const shared_color_t colours[] = { look_series_1, look_series_2 };
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, look_activity_w, look_graph_h + 40)
                                                   styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered
                                                       defer:NO];
    graph_view *graph = [[graph_view alloc] init_with_title:@"Processor" names:@[ @"Drives", @"macOS File Provider" ]
                                                    colours:colours format:^NSString *(double value) {
        return [NSString stringWithFormat:@"%.0f%%", value];
    }];
    NSView *root = window.contentView;

    window.releasedWhenClosed = NO;
    [root addSubview:graph];
    [NSLayoutConstraint activateConstraints:@[
        [graph.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:look_activity_inset],
        [graph.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-look_activity_inset],
        [graph.centerYAnchor constraintEqualToAnchor:root.centerYAnchor],
    ]];
    for (int i = 0; i < 420; i++) {
        [graph add:@[ @(12 + 9 * sin(i / 14.0)), @(30 + 25 * fabs(sin(i / 37.0)) + i % 7) ]];
    }
    check([graph.accessibilityLabel hasPrefix:@"Processor: Drives "], "graph: read out");
    snapshot(window, dir, @"graph");
}

/*
 * test_activity — that the Activity window opens and samples.
 */
static void
test_activity(void)
{
    graph_view *graph = find(activity_window.shared.window.contentView, graph_view.class, nil);

    check(activity_window.shared.window.visible, "activity: opens");
    check_wait(^bool { return [graph.accessibilityLabel containsString:@"File Provider"]; }, 3 * look_sample_s);
    check([graph.accessibilityLabel containsString:@"File Provider"], "activity: a sample is shown");
    check_pump(NULL, look_sample_s);        /* another, for a line in the snapshot */
}

/*
 * test_menu_bar — the item, and the window hidden into it.
 *
 * Inputs:
 *   window — the window
 */
static void
test_menu_bar(NSWindow *window)
{
    NSStatusBarButton *button = nil;

    for (NSWindow *each in NSApp.windows) {
        button = button ?: find(each.contentView, NSStatusBarButton.class, nil);
    }
    if (!check(button != nil && button.image != nil, "menu bar: the item")) {
        return;
    }
    check_str(button.toolTip, @"2 mounted", @"menu bar: what it says");
    check_str(button.title, @"", @"menu bar: no sign while all is well");
    [activity_window.shared close];
    [settings_window.shared close];
    [window performClose:nil];
    check_spin(0.3);
    check(!window.visible && NSApp.activationPolicy == NSApplicationActivationPolicyAccessory,
          "close: hides Drives into the menu bar");
    [button performClick:nil];
    check_spin(0.3);
    check(window.visible, "menu bar: a click brings it back");
}

/*
 * main — build the app on made-up drives and run the checks.
 *
 * Inputs:
 *   argv[1] — the snapshots' folder
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        NSString *dir = argc > 1 ? @(argv[1]) : @".";
        fake_session *session = [[fake_session alloc] init];
        fake_mounts *mounted = [[fake_mounts alloc] init];
        drive_library *library = [[drive_library alloc] init_with_mounts:mounted session:session
                                                                  client:fake_google_client(session)];
        app_delegate *delegate = [[app_delegate alloc] init_with_library:library];
        NSWindow *window = nil;

        check_sandbox();
        for (NSString *name in @[ @"Recipes", @"Garden Club", @"Family Photos", @"Book Club" ]) {
            fake_file([@"d-" stringByAppendingString:name], name, @"drive", nil, nil);
        }
        [NSApplication sharedApplication].activationPolicy = NSApplicationActivationPolicyAccessory;
        NSApp.delegate = delegate;
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"test" object:nil]];
        check_spin(0.5);
        for (NSWindow *each in NSApp.windows) {
            window = [each.title isEqualToString:@DRIVES_APP_NAME] ? each : window;
        }
        if (check(window != nil, "window: it is there")) {
            test_chrome(window);
            test_first_steps(window, session, dir);
            test_list(window, session, mounted, dir);
            [settings_window.shared show_section:@"general"];
            [settings_window.shared showWindow:nil];
            check_spin(0.3);
            snapshot(settings_window.shared.window, dir, @"settings-general");
            test_graph(dir);
            choose(@"activity");
            test_activity();
            snapshot(activity_window.shared.window, dir, @"activity");
            test_menu_bar(window);
        }
    }
    return check_result();
}
