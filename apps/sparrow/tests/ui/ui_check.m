/*
 * ui_check.m — Sparrow's windows built in-process on the stand-in engine:
 * the connections (this Mac's own, for want of others), the rules window's chrome and commands, the question about a connection,
 * the dialogs and Settings, with light and dark PNG snapshots.  Needs no
 * Screen Recording or Accessibility permission.
 *
 *   ui_check <snapshot dir>
 */
#import "alert_window.h"
#import "connections_window.h"
#import "firewall.h"
#import "rule_list.h"
#import "rule_panels.h"
#import "rules_window.h"
#import "settings_window.h"

#include "fake_engine.h"
#include "test_ui.h"

static const double wait_limit = 8.0;

/* The commands the windows' toolbars and tables need; the app's own
 * table is private to its delegate, which would start a real firewall. */
static const shared_command_t commands[] = {
    { @"toggle-firewall", @"Turn Firewall Off", @"", 0, SharedCommandScopeApp, @"shield.fill", nil },
    { @"add-rule", @"Add Rule…", @"", 0, SharedCommandScopeApp, @"plus", nil },
    { @"edit-rule", @"Edit Rule…", @"", 0, SharedCommandScopeWindow, @"pencil", nil },
    { @"toggle-rule", @"Disable Rule", @"", 0, SharedCommandScopeWindow, @"nosign", nil },
    { @"delete-rule", @"Delete Rule", @"", 0, SharedCommandScopeWindow, @"trash", nil },
    { @"program-details", @"Program Details", @"", 0, SharedCommandScopeWindow, @"info.circle", nil },
    { @"show-in-finder", @"Show Program in Finder", @"", 0, SharedCommandScopeWindow, nil, nil },
    { @"toggle-sidebar", @"Hide Sidebar", @"", 0, SharedCommandScopeWindow, @"sidebar.left", nil },
    { @"pause-connections", @"Pause", @"", 0, SharedCommandScopeWindow, @"pause.fill", nil },
    { @"clear-closed", @"Remove Closed Connections", @"", 0, SharedCommandScopeWindow, @"trash", nil },
    { @"expand-all", @"Expand All", @"", 0, SharedCommandScopeWindow, @"rectangle.expand.vertical", nil },
    { @"collapse-all", @"Collapse All", @"", 0, SharedCommandScopeWindow, @"rectangle.compress.vertical", nil },
    { @"toggle-inspector", @"Hide Inspector", @"", 0, SharedCommandScopeWindow, @"sidebar.right", nil },
};

/*
 * run — run one of a window's commands.
 *
 * Inputs:
 *   window — its controller
 *   ident  — the command
 */
static void
run(NSWindowController *window, NSString *ident)
{
    NSMenuItem *item = shared_command_menu_item(ident, nil);

    [window tryToPerform:item.action with:item];
}

/*
 * seed — made-up rules of every kind.
 *
 * Inputs:
 *   engine — receives them
 */
static void
seed(fake_engine *engine)
{
    fake_rule(engine, @"/System/Applications/Mail.app/Contents/MacOS/Mail", @"*", @"*", RULE_TYPE_APPLE,
              RULE_STATE_ALLOW);
    fake_rule(engine, @"/System/Applications/Calendar.app/Contents/MacOS/Calendar", @"*", @"*", RULE_TYPE_APPLE,
              RULE_STATE_ALLOW);
    fake_rule(engine, @"/usr/libexec/trustd", @"*", @"*", RULE_TYPE_DEFAULT, RULE_STATE_ALLOW);
    fake_rule(engine, @"/usr/sbin/mDNSResponder", @"*", @"*", RULE_TYPE_DEFAULT, RULE_STATE_ALLOW);
    fake_rule(engine, @"/usr/bin/curl", @"example.com", @"443", RULE_TYPE_USER, RULE_STATE_ALLOW);
    fake_rule(engine, @"/usr/bin/curl", @"192.0.2.0/24", @"*", RULE_TYPE_USER, RULE_STATE_BLOCK);
    fake_rule(engine, @"/usr/bin/ssh", @"*.example.net", @"22", RULE_TYPE_USER, RULE_STATE_ALLOW);
    fake_rule(engine, @"/opt/tools/*", @"*", @"*", RULE_TYPE_USER, RULE_STATE_BLOCK);
    fake_rule(engine, @"/usr/bin/python3", @"*", @"*", RULE_TYPE_PASSIVE, RULE_STATE_ALLOW);
}

/*
 * check_connections — the main window: chrome, reading while it is open, and
 * letting go of the list when it closes.
 *
 * Inputs:
 *   dir — the snapshots' folder
 */
static void
check_connections(NSString *dir)
{
    connections_window *connections = [[connections_window alloc] init];
    NSWindow *window = connections.window;
    NSOutlineView *outline = find(window.contentView, NSOutlineView.class, nil);

    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent,
          "connections: a real title bar");
    check(window.toolbarStyle == NSWindowToolbarStyleExpanded && !window.toolbar.allowsUserCustomization,
          "connections: an expanded, fixed toolbar");
    check(outline.numberOfRows == 0, "connections: nothing is read before it opens");
    [NSApp activate];
    [window makeKeyAndOrderFront:nil];
    if ((window.occlusionState & NSWindowOcclusionStateVisible) != 0 || check_wait(^bool {
            return (window.occlusionState & NSWindowOcclusionStateVisible) != 0;
        }, wait_limit)) {
        check(check_wait(^bool { return outline.numberOfRows > 0; }, wait_limit), "connections: a row per program");
        run(connections, @"expand-all");
        [outline selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        check(find(window.contentView, NSButton.class, @"Show on Map") != nil &&
              find(window.contentView, NSButton.class, @"Summarize with Claude") != nil,
              "connections: looking up waits for a click");
        run(connections, @"pause-connections");
        snapshot(window, dir, @"connections");
    } else {
        printf("skip connections: the screen is locked or off\n");
    }
    [window close];
    check(outline.numberOfRows == 0, "connections: let go of when it closes");
}

/*
 * check_rules — the rules window: chrome, rows, search and commands.
 *
 * Inputs:
 *   wall   — the firewall, on
 *   engine — its engine, seeded
 *   dir    — the snapshots' folder
 */
static void
check_rules(firewall *wall, fake_engine *engine, NSString *dir)
{
    rules_window *rules = [[rules_window alloc] init_with_firewall:wall];
    NSWindow *window = rules.window;
    NSSplitView *split;
    NSTableView *table;
    NSSearchField *search = nil;
    NSWindow *panel;

    [rules show];
    split = find(window.contentView, NSSplitView.class, nil);
    table = find(split.arrangedSubviews[1], NSTableView.class, nil);
    check(check_wait(^bool { return table.numberOfRows == 9; }, wait_limit), "rules: every rule has a row");
    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent,
          "rules: a real title bar");
    check((window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0, "rules: nothing under it");
    check(window.toolbarStyle == NSWindowToolbarStyleExpanded && !window.toolbar.allowsUserCustomization,
          "rules: an expanded, fixed toolbar");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO];
    snapshot(window, dir, @"rules");

    for (NSToolbarItem *item in window.toolbar.items) {
        if ([item isKindOfClass:NSSearchToolbarItem.class]) {
            search = ((NSSearchToolbarItem *)item).searchField;
        }
    }
    search.stringValue = @"curl";
    [(id<NSSearchFieldDelegate>)rules controlTextDidChange:[NSNotification notificationWithName:@"" object:search]];
    check(check_wait(^bool { return table.numberOfRows == 2; }, wait_limit), "rules: search");
    [table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    run(rules, @"toggle-rule");
    check([[rule_list_flatten(engine.rules) valueForKeyPath:@"@sum.isDisabled"] integerValue] == 1,
          "rules: a rule is switched off");
    check_spin(0.5);
    run(rules, @"program-details");
    panel = window_with(@"OK");
    if (check(panel != nil, "rules: the program's details")) {
        snapshot(panel, dir, @"details");
        [find(panel.contentView, NSButton.class, @"OK") performClick:nil];
    }
    run(rules, @"delete-rule");
    check(check_wait(^bool { return table.numberOfRows == 1; }, wait_limit), "rules: a rule is deleted");

    [rules add_rule];
    panel = window_with(@"Add");
    if (check(panel != nil, "rules: the editor")) {
        NSTextField *program = (NSTextField *)panel.firstResponder;

        snapshot(panel, dir, @"editor");
        program = [program isKindOfClass:NSTextView.class] ? (NSTextField *)((NSTextView *)program).delegate : program;
        [find(panel.contentView, NSButton.class, @"Add") performClick:nil];
        check(panel.visible, "editor: nothing typed is refused");
        [panel makeFirstResponder:nil];
        program.stringValue = @"/usr/bin/curl";
        [find(panel.contentView, NSButton.class, @"Add") performClick:nil];
        check(check_wait(^bool { return table.numberOfRows == 2; }, wait_limit), "editor: the rule is added");
    }
    [window close];
}

/*
 * check_alert — two questions, one after the other, and one about a known
 * threat.
 *
 * Inputs:
 *   wall    — the firewall, on
 *   threats — the known threats, with 198.51.100.7 among them
 *   dir     — the snapshots' folder
 */
static void
check_alert(firewall *wall, threat_list *threats, NSString *dir)
{
    alert_window *alerts = [[alert_window alloc] init_with_firewall:wall threats:threats];
    __block NSDictionary *first = nil;
    __block NSDictionary *second = nil;
    NSMutableDictionary *alert = [@{
        KEY_PATH : @"/usr/bin/curl", KEY_PROCESS_NAME : @"curl", KEY_PROCESS_ID : @4711, KEY_HOST : @"192.0.2.10",
        KEY_HOST_NAME : @"downloads.example.com", KEY_ENDPOINT_PORT : @"443", KEY_PROTOCOL : @6,
        KEY_PROCESS_ARGS : @[ @"curl", @"-O", @"https://downloads.example.com/archive.tar.gz" ],
        KEY_PROCESS_ANCESTORS : @[ @{ KEY_PROCESS_NAME : @"launchd" }, @{ KEY_PROCESS_NAME : @"Terminal" },
                                   @{ KEY_PROCESS_NAME : @"zsh" }, @{ KEY_PROCESS_NAME : @"curl" } ],
        KEY_CS_INFO : @{ KEY_CS_STATUS : @0, KEY_CS_SIGNER : @(Apple) },
    } mutableCopy];

    [alerts ask:alert reply:^(NSDictionary *answer) { first = answer; }];
    alert[KEY_PROCESS_DELETED] = @YES;
    [alerts ask:alert reply:^(NSDictionary *answer) { second = answer; }];
    check(alerts.window.visible, "alert: it shows");
    check_str(alerts.window.title, @"New Connection (1 more)", @"alert: another waits");
    check((alerts.window.styleMask & NSWindowStyleMaskClosable) == 0, "alert: no close box");
    check(!((NSButton *)find(alerts.window.contentView, NSButton.class, @"Allow")).keyEquivalent.length,
          "alert: Return does not allow");
    check(find(alerts.window.contentView, NSBox.class, nil) == nil, "alert: no warning");
    snapshot(alerts.window, dir, @"alert");
    [find(alerts.window.contentView, NSButton.class, @"Block") performClick:nil];
    check([first[KEY_ACTION] integerValue] == RULE_STATE_BLOCK && first != nil, "alert: Block");
    check([first[KEY_DURATION] integerValue] == RuleDurationAlways, "alert: always, at first");
    check(alerts.window.visible && second == nil, "alert: the next one shows");
    [find(alerts.window.contentView, NSButton.class, @"Allow") performClick:nil];
    check([second[KEY_DURATION] integerValue] == RuleDurationProcess, "alert: a deleted program's ends with it");
    check(!alerts.window.visible, "alert: none is left");
    [alerts ask:alert reply:^(NSDictionary *answer) {}];
    [alerts drop_all];
    check(!alerts.window.visible, "alert: dropped");
    alert[KEY_HOST] = @"198.51.100.7";
    [alerts ask:alert reply:^(NSDictionary *answer) {}];
    check(find(alerts.window.contentView, NSBox.class, nil) != nil, "alert: a known threat has a warning");
    snapshot(alerts.window, dir, @"alert-threat");
    [alerts drop_all];
}

/*
 * check_settings — each section of Settings.
 *
 * Inputs:
 *   wall    — the firewall, on
 *   threats — the known threats
 *   dir     — the snapshots' folder
 */
static void
check_settings(firewall *wall, threat_list *threats, NSString *dir)
{
    settings_window *settings = [[settings_window alloc] init_with_firewall:wall threats:threats
                                                                  uninstall:^{}];

    [settings showWindow:nil];
    for (NSString *ident in @[ @"allowed", @"modes", @"lists", @"profiles", @"general" ]) {
        [settings show_section:ident];
        check_spin(0.5);
        snapshot(settings.window, dir, [@"settings-" stringByAppendingString:ident]);
    }
    [settings show_section:@"modes"];
    check_spin(0.5);
    [find(settings.window.contentView, NSButton.class, @"Passive mode") performClick:nil];
    [find(settings.window.contentView, NSButton.class, @"Block mode") performClick:nil];
    check([wall flag:PREF_BLOCK_MODE] && ![wall flag:PREF_PASSIVE_MODE], "settings: one mode at a time");
    [settings close];
}

/*
 * main — check each window.
 *
 * Inputs:
 *   argc, argv — the snapshots' folder
 *
 * Output:
 *   0 when every check passed.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        fake_engine *engine = [[fake_engine alloc] init];
        fake_filter *filter = [[fake_filter alloc] init];
        firewall *wall = [[firewall alloc] init_with_engine:engine filter:filter];
        NSString *list = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        threat_list *threats = [[threat_list alloc] init_with_file:list];
        NSString *dir;

        if (argc != 2) {
            fprintf(stderr, "usage: ui_check <snapshot dir>\n");
            return 1;
        }
        dir = @(argv[1]);
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        shared_commands_install(commands, sizeof(commands) / sizeof(commands[0]));
        seed(engine);
        [engine.names addObjectsFromArray:@[ @"Café", @"Home" ]];
        [wall turn_on:@{ PREF_ALLOW_APPLE : @YES, PREF_ALLOW_DNS : @YES, PREF_ALLOW_LOCALHOST : @YES }];
        [@{ @"name" : @"Test List", @"fetched" : [NSDate date], @"addresses" : @[ @"198.51.100.7" ] }
            writeToFile:list atomically:YES];
        [threats start];
        check(check_wait(^bool { return [threats contains:@"198.51.100.7"]; }, wait_limit), "threats: loaded");
        check_connections(dir);
        check_rules(wall, engine, dir);
        check_alert(wall, threats, dir);
        check_settings(wall, threats, dir);
        [NSFileManager.defaultManager removeItemAtPath:list error:NULL];
    }
    return check_result();
}
