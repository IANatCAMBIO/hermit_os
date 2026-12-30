/*
 * ui_check.m — Audit's windows built in-process on a made-up Mac, with light
 * and dark PNG snapshots.
 *
 *   ui_check <snapshot dir>
 */
#import "app_delegate.h"
#import "main_window.h"
#import "settings_window.h"
#import "setup_row.h"

#include "fakes.h"
#include "identity.h"
#include "test_ui.h"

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
    check([[window.toolbar.items valueForKey:@"itemIdentifier"]
              isEqual:@[ @"views", NSToolbarFlexibleSpaceItemIdentifier, @"search" ]], "chrome: the lists and the search alone");
    for (size_t i = 0; i < count; i++) {
        check(menu_item(table[i].ident) != nil, [@"menus: " stringByAppendingString:table[i].ident]);
    }
}

/*
 * test_security — a security audit in the window.
 *
 * Inputs:
 *   controller — the window's
 *   dir        — where the snapshots go
 */
static void
test_security(main_window *controller, NSString *dir)
{
    security_audit *audit = controller.security.audit;
    NSTableView *list = controller.security.pane.table;

    audit.probe = ^NSString *(NSString *tool, NSArray<NSString *> *arguments) { return @""; };
    audit.as_admin = ^BOOL(NSString *command, NSString *prompt, NSString **output, NSString **why) { return NO; };
    check([menu_item(@"view-findings").keyEquivalent isEqualToString:@"4"] &&
          [menu_item(@"view-findings").menu indexOfItem:menu_item(@"view-findings")] >
          [menu_item(@"view-activity").menu indexOfItem:menu_item(@"view-activity")], "audit: the last list");
    choose(@"view-findings");
    check(!list.hiddenOrHasHiddenAncestor && !menu_item(@"advise").enabled, "audit: nothing to ask about yet");
    check(!((NSButton *)find(controller.window.contentView, NSButton.class, @"Ask Claude…")).enabled,
          "audit: nor with the button");
    choose(@"run-audit");
    check(check_wait(^bool { return !audit.busy; }, 30) && list.numberOfRows > 0, "audit: it found something");
    check(!menu_item(@"fix").enabled && !menu_item(@"except").enabled, "audit: none selected");
    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    check(find(controller.security.view, NSButton.class, @"Make Exception") != nil, "audit: the button for an exception");
    snapshot(controller.window, dir, @"findings");
    choose(@"except");
    check(check_wait(^bool { return audit.open_count == audit.issues.count - 1; }, 5), "audit: an exception");
    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)list.numberOfRows - 1] byExtendingSelection:NO];
    check(find(controller.security.view, NSButton.class, @"Remove Exception") != nil, "audit: listed last, to take back");
}

/*
 * main — run the checks.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        fake_client *client = [[fake_client alloc] init_with_socket:@"/nowhere"];
        monitor *watcher = [[monitor alloc] init_with_client:client approver:[[fake_approver alloc] init]];
        app_delegate *delegate = [[app_delegate alloc] init_with_monitor:watcher];
        NSString *dir = argc == 2 ? @(argv[1]) : nil;
        settings_window *settings;
        main_window *controller;
        NSTableView *list;

        if (!check(dir != nil, "usage: ui_check <snapshot dir>")) {
            return check_result();
        }
        make_database();
        client.records = calm_records;
        client.history = @"1798531200\tinject\t/bin/zsh (Apple)\tput /tmp/probe.dylib into /usr/bin/true\n"
                          "1798531260\tchange\t/usr/bin/vim (Apple)\twrote /private/etc/sudoers\n"
                          "1798531320\tprotected\t/bin/cp (Apple)\tcopied to /Library/Apple/System/x\n";
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        app.delegate = delegate;
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"test" object:nil]];
        check(wait_for_state(watcher, monitor_unapproved), "launch: it has looked");
        controller = (main_window *)[app.windows filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(NSWindow *window, NSDictionary *bindings) {
                return [window.windowController isKindOfClass:main_window.class];
            }]].firstObject.windowController;
        if (!check(controller.window.visible, "launch: the window")) {
            return check_result();
        }
        test_chrome(controller.window);
        check(menu_item(@"approve").enabled, "first: a baseline can be established");
        check(menu_item(@"advise").enabled, "first: Claude can be asked");
        list = find(controller.window.contentView, NSTableView.class, nil);
        check(controller.view_shown == window_view_baseline && [list tableColumnWithIdentifier:@"approved"].hidden,
              "first: what would be the baseline");
        snapshot(controller.window, dir, @"baseline-first");

        [watcher approve:^(NSError *error) {
            check(error == nil, "approving");
        }];
        check(wait_for_state(watcher, monitor_clean), "approved: all is well");
        check_str(menu_item(@"approve").title, @"Re-establish Baseline…", @"approved: it can be done again");
        check(![list tableColumnWithIdentifier:@"approved"].hidden, "approved: the baseline is listed");
        snapshot(controller.window, dir, @"baseline");

        client.records = upset_records;
        choose(@"check");
        check(wait_for_state(watcher, monitor_changed), "changes: noticed");
        choose(@"view-changes");
        list = find(controller.window.contentView, NSTableView.class, nil);
        check(list.numberOfRows == upset_changes, "changes: listed");
        check(!menu_item(@"copy-details").enabled, "changes: none selected");
        [list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
        check(menu_item(@"copy-details").enabled, "changes: one selected");
        snapshot(controller.window, dir, @"changes");

        choose(@"view-baseline");
        check(menu_item(@"view-baseline").state == NSControlStateValueOn, "baseline: ticked");
        list = find(controller.window.contentView, NSTableView.class, nil);
        check((NSUInteger)list.numberOfRows == [calm_records componentsSeparatedByString:@"\n"].count - 1,
              "baseline: as it was established, without what is new");
        snapshot(controller.window, dir, @"baseline-changed");

        test_security(controller, dir);

        watcher.keeps_events = YES;
        choose(@"view-activity");
        list = find(controller.window.contentView, NSTableView.class, nil);
        check(list.numberOfRows == 3, "activity: listed");
        check_str(cell_text(list, 0, @"title"), @"Protected file changed", @"activity: the latest first");
        snapshot(controller.window, dir, @"activity");

        choose(@"settings");
        for (NSWindow *window in app.windows) {
            settings = [window.windowController isKindOfClass:settings_window.class] ? window.windowController : settings;
        }
        check(settings.window.visible, "settings: open");
        snapshot(settings.window, dir, @"settings-general");
        choose(@"setup");
        check_str(settings.shown_section, settings_section_setup, @"setup: its command opens the checklist");
        check(check_wait(^bool { return find(settings.window.contentView, setup_row.class, nil) != nil; }, 5),
              "setup: the steps are there");
        check_spin(0.5);
        snapshot(settings.window, dir, @"settings-setup");

        controller.view_shown = window_view_changes;
        settings.review();
        check(controller.view_shown == window_view_baseline && app.orderedWindows.firstObject == controller.window,
              "review: the baseline, in front of Settings");

        [controller.window performClose:nil];
        check(!controller.window.visible && !watcher.keeps_events, "closing: into the menu bar, events let go");
    }
    return check_result();
}
