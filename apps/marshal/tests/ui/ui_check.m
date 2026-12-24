/*
 * ui_check.m — Marshal's windows built in-process on the stand-in engine:
 * the rules window's chrome and commands, the question about a connection,
 * the dialogs and Settings, with light and dark PNG snapshots.  Needs no
 * Screen Recording or Accessibility permission.
 *
 *   ui_check <snapshot dir>
 */
#import "alert_window.h"
#import "firewall.h"
#import "rule_list.h"
#import "rule_panels.h"
#import "rules_window.h"
#import "settings_window.h"
#import "shared_commands.h"

#include "fake_engine.h"
#include "test_check.h"

static const double wait_limit = 8.0;

/* The commands the rules window's toolbar and table need; the app's own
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
};

/*
 * find — the first shown view of a class under another, with a given title
 * if it is a button.
 *
 * Inputs:
 *   root  — where to look
 *   class — the class
 *   title — the button's title; nil for any
 *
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
        id found = view.hidden ? nil : find(view, class, title);

        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * window_with — a visible window that has a button of some title.
 *
 * Inputs:
 *   title — the button's title
 *
 * Output:
 *   the window, or nil.
 */
static NSWindow *
window_with(NSString *title)
{
    for (NSWindow *window in NSApp.windows) {
        if (window.visible && find(window.contentView, NSButton.class, title) != nil) {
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
        check_spin(0.3);
        [window displayIfNeeded];
        rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES],
              [@"snapshot: " stringByAppendingString:file.lastPathComponent]);
    }
    window.appearance = nil;
}

/*
 * run — run one of the rules window's commands.
 *
 * Inputs:
 *   rules — its controller
 *   ident — the command
 */
static void
run(rules_window *rules, NSString *ident)
{
    NSMenuItem *item = shared_command_menu_item(ident, nil);

    [rules tryToPerform:item.action with:item];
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
 * check_alert — two questions, one after the other.
 *
 * Inputs:
 *   wall   — the firewall, on
 *   engine — its engine
 *   dir    — the snapshots' folder
 */
static void
check_alert(firewall *wall, fake_engine *engine, NSString *dir)
{
    alert_window *alerts = [[alert_window alloc] init_with_firewall:wall];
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
}

/*
 * check_settings — each section of Settings.
 *
 * Inputs:
 *   wall   — the firewall, on
 *   engine — its engine
 *   dir    — the snapshots' folder
 */
static void
check_settings(firewall *wall, fake_engine *engine, NSString *dir)
{
    settings_window *settings = [[settings_window alloc] init_with_firewall:wall uninstall:^{}];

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
        check_rules(wall, engine, dir);
        check_alert(wall, engine, dir);
        check_settings(wall, engine, dir);
    }
    return check_result();
}
