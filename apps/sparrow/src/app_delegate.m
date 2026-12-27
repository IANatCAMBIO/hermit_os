/*
 * app_delegate.m — see app_delegate.h.
 */
#import "app_delegate.h"

#import <ServiceManagement/ServiceManagement.h>

#import "alert_window.h"
#import "connections_window.h"
#import "consts.h"
#import "firewall.h"
#import "rules_window.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_menus.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"
#import "threat_list.h"

#include "look.h"

/* Every command: the menus and the windows' toolbars are made of it. */
static const shared_command_t commands[] = {
    { @"toggle-firewall", @"Turn Firewall On", @"", 0, SharedCommandScopeApp, @"shield.slash", nil },
    { @"show-connections", @"Show Connections", @"1", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"show-rules", @"Show Rules", @"0", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"add-rule", @"Add Rule…", @"n", NSEventModifierFlagCommand, SharedCommandScopeApp, @"plus",
      @"Add a rule" },
    { @"import-rules", @"Import Rules…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"export-rules", @"Export Rules…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"clean-up-rules", @"Clean Up Rules…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"use-profile", @"Use Profile", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"about", @"About " @SPARROW_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"quit", @"Quit " @SPARROW_APP_NAME, @"q", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },

    { @"edit-rule", @"Edit Rule…", @"e", NSEventModifierFlagCommand, SharedCommandScopeWindow, @"pencil",
      @"Change the selected rule" },
    { @"toggle-rule", @"Disable Rule", @"", 0, SharedCommandScopeWindow, @"nosign", nil },
    { @"delete-rule", @"Delete Rule", @"\b", NSEventModifierFlagCommand, SharedCommandScopeWindow, @"trash",
      @"Delete the selected rules" },
    { @"program-details", @"Program Details", @"i", NSEventModifierFlagCommand, SharedCommandScopeWindow,
      @"info.circle", @"The program’s paths and who signed it" },
    { @"show-in-finder", @"Show Program in Finder", @"", 0, SharedCommandScopeWindow, nil, nil },
    { @"toggle-sidebar", @"Hide Sidebar", @"s", NSEventModifierFlagCommand | NSEventModifierFlagControl,
      SharedCommandScopeWindow, @"sidebar.left", nil },
    { @"pause-connections", @"Pause", @"", 0, SharedCommandScopeWindow, @"pause.fill",
      @"Stop or go on reading the connections" },
    { @"clear-closed", @"Remove Closed Connections", @"k", NSEventModifierFlagCommand, SharedCommandScopeWindow,
      @"trash", nil },
    { @"expand-all", @"Expand All", @"", 0, SharedCommandScopeWindow, @"rectangle.expand.vertical", nil },
    { @"collapse-all", @"Collapse All", @"", 0, SharedCommandScopeWindow, @"rectangle.compress.vertical", nil },
    { @"toggle-inspector", @"Hide Inspector", @"i", NSEventModifierFlagCommand | NSEventModifierFlagOption,
      SharedCommandScopeWindow, @"sidebar.right", nil },
    { @"find", @"Find…", @"f", NSEventModifierFlagCommand, SharedCommandScopeWindow, nil, nil },
};

static NSString *const about_motto = @"Decides which programs may use the network.\nA fork of LuLu by Objective-See.";

@interface app_delegate () <NSUserInterfaceValidations, NSMenuDelegate>
@property (nonatomic, readonly) connections_window *connections;
@property (nonatomic, readonly) rules_window *rules;
@end

@implementation app_delegate {
    firewall *_firewall;
    alert_window *_alerts;
    threat_list *_threats;
    connections_window *_connections;   /* these three nil until first shown */
    rules_window *_rules;
    settings_window *_settings;
    shared_menu_bar_item *_status_item;
    NSMenuItem *_state_line;            /* the item's menu, from the top */
    NSMenuItem *_problem_line;
    NSMenu *_profile_menu;
    firewall_state _state;              /* the one last told of */
}

/* ── Launch ────────────────────────────────────────────────────────────── */

/*
 * applicationDidFinishLaunching: — the menus, then the firewall: as it was
 * set up, or the questions of a first run.
 *
 * Inputs:
 *   notification — AppKit's
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)notification
{
    engine_client *engine = [[engine_client alloc] init];
    __weak alert_window *weak_alerts;

    shared_commands_install(commands, sizeof(commands) / sizeof(commands[0]));
    shared_ui_quit_on_signals(nil);
    _firewall = [[firewall alloc] init_with_engine:engine filter:[[filter_control alloc] init]];
    _threats = [[threat_list alloc] init_with_file:threat_list_file()];
    _alerts = [[alert_window alloc] init_with_firewall:_firewall threats:_threats];
    weak_alerts = _alerts;
    engine.alert_handler = ^(NSDictionary *alert, void (^reply)(NSDictionary *)) {
        [weak_alerts ask:alert reply:reply];
    };
    engine.lost_handler = ^{ [weak_alerts drop_all]; };
    [self build_menu_bar];
    [self build_status_item];
    [_threats start];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(firewall_changed:)
                                               name:firewall_changed object:_firewall];
    [self show_state];
    if (firewall_was_set_up()) {
        [_firewall turn_on:nil];
    } else {
        [self ask_for_setup];
    }
}

/*
 * ask_for_setup — the first run: what to allow without a question, and
 * whether to turn the firewall on now.
 */
- (void)
ask_for_setup
{
    NSButton *apple = [NSButton checkboxWithTitle:@"Allow Apple’s programs" target:nil action:NULL];
    NSButton *installed = [NSButton checkboxWithTitle:@"Allow programs that are already installed" target:nil
                                               action:NULL];
    NSButton *dns = [NSButton checkboxWithTitle:@"Allow DNS look-ups" target:nil action:NULL];
    NSStackView *content = shared_ui_vstack(@[
        shared_ui_note(@SPARROW_APP_NAME " asks before a program connects to the network for the first time. These "
                       "connect without a question:", look_form_w),
        apple, installed, dns,
        shared_ui_note(@"macOS asks you to allow a network extension and a network filter. Until you do, nothing is "
                        "checked. All of this can be changed later in Settings.", look_form_w),
    ], look_form_gap);

    apple.state = installed.state = dns.state = NSControlStateValueOn;
    shared_ui_use_ui_font(content);
    [NSApp activate];
    [[SharedToolPanel panel_with_title:@SPARROW_APP_NAME headline:@"Set up the firewall" subtitle:@"" symbol:@"shield"
                               content:content buttons:@[ @"Turn On", @"Not Now" ] destructive:-1
                               handler:^NSString *(NSInteger index) {
        if (index == 0) {
            [self->_firewall turn_on:@{
                PREF_ALLOW_APPLE : @(apple.state == NSControlStateValueOn),
                PREF_ALLOW_INSTALLED : @(installed.state == NSControlStateValueOn),
                PREF_ALLOW_DNS : @(dns.state == NSControlStateValueOn),
                PREF_ALLOW_LOCALHOST : @YES,
                PREF_INSTALL_TIMESTAMP : [NSDate date],
            }];
        }
        return nil;
    }] show_over:nil];
}

/*
 * applicationShouldHandleReopen:hasVisibleWindows: — the app was opened
 * again: show the main window, the only way in while the menu bar icon is
 * hidden.
 *
 * Inputs:
 *   app     — the application
 *   visible — whether it has a window up
 *
 * Output:
 *   NO: nothing is left for AppKit to do.
 */
- (BOOL)
applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    [_status_item show_window];
    return NO;
}

/* ── The windows ───────────────────────────────────────────────────────── */

/*
 * connections — the main window, made when it is first wanted.
 *
 * Output:
 *   its controller.
 */
- (connections_window *)
connections
{
    if (_connections == nil) {
        _connections = [[connections_window alloc] init];
    }
    return _connections;
}

/*
 * rules — the rules window, the same.
 *
 * Output:
 *   its controller.
 */
- (rules_window *)
rules
{
    if (_rules == nil) {
        _rules = [[rules_window alloc] init_with_firewall:_firewall];
    }
    return _rules;
}

/* ── The menus ─────────────────────────────────────────────────────────── */

/*
 * build_status_item — the sparrow in the menu bar: a click shows or hides the
 * connections, a right click opens this menu.
 */
- (void)
build_status_item
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@SPARROW_APP_NAME];
    NSMenuItem *profiles;
    __weak app_delegate *weak_self = self;

    _state_line = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    _problem_line = [menu addItemWithTitle:@"What Went Wrong…" action:@selector(show_problem:) keyEquivalent:@""];
    _problem_line.target = self;
    shared_command_add_items(menu, @[ @"toggle-firewall", shared_command_rule, @"show-connections", @"show-rules",
                                      @"add-rule" ]);
    profiles = [menu addItemWithTitle:@"Profile" action:NULL keyEquivalent:@""];
    _profile_menu = profiles.submenu = [[NSMenu alloc] initWithTitle:@"Profile"];
    _profile_menu.delegate = self;
    shared_command_add_items(menu, @[ shared_command_rule, @"settings", @"about", shared_command_rule, @"quit" ]);
    _status_item = [[shared_menu_bar_item alloc] init_with_menu:menu
                                                         window:^{ return [weak_self connections].window; }];
    _status_item.button.image = shared_ui_app_icon(@"menu_bar_icon.png", look_menu_bar_icon);
}

/*
 * build_menu_bar — the menu bar: seen only while a window of this app is in
 * front, and what gives those their shortcuts.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];
    NSMenu *app_menu = shared_menu_add(bar, @SPARROW_APP_NAME);
    NSMenu *edit_menu;

    shared_command_add_items(app_menu, @[ @"about", shared_command_rule, @"settings", @"toggle-firewall",
                                          shared_command_rule, @"quit" ]);
    shared_command_add_items(shared_menu_add(bar, @"Rule"),
                             @[ @"add-rule", @"edit-rule", @"toggle-rule", @"delete-rule", shared_command_rule,
                                @"program-details", @"show-in-finder", shared_command_rule, @"import-rules",
                                @"export-rules", @"clean-up-rules" ]);
    edit_menu = shared_menu_add(bar, @"Edit");
    shared_menu_add_edit_items(edit_menu);
    shared_command_add_items(edit_menu, @[ shared_command_rule, @"find" ]);
    shared_command_add_items(shared_menu_add(bar, @"View"),
                             @[ @"toggle-sidebar", @"toggle-inspector", shared_command_rule, @"expand-all",
                                @"collapse-all", shared_command_rule, @"pause-connections", @"clear-closed" ]);
    shared_menu_add_window_menu(bar, @[
        shared_menu_item(@"Close", @selector(performClose:), @"w", NSEventModifierFlagCommand),
        shared_command_menu_item(@"show-connections", nil),
        shared_command_menu_item(@"show-rules", nil),
    ]);
    NSApp.mainMenu = bar;
}

/*
 * menuNeedsUpdate: — the profiles, as the menu opens.
 *
 * Inputs:
 *   menu — the profiles' menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    [menu removeAllItems];
    for (NSString *name in [@[ @"" ] arrayByAddingObjectsFromArray:_firewall.profiles]) {
        NSMenuItem *item = shared_command_menu_item(@"use-profile", name);   /* "" is the default one */

        item.title = name.length == 0 ? @"Default" : name;
        [menu addItem:item];
    }
}

/*
 * state_text — the firewall's state in a few words.
 *
 * Output:
 *   the words.
 */
- (NSString *)
state_text
{
    switch (_firewall.state) {
    case firewall_off:
        return @"Firewall is off";
    case firewall_starting:
        return @"Firewall is starting…";
    case firewall_waiting:
        return @"Waiting for approval in System Settings";
    case firewall_failed:
        return @"Firewall could not start";
    case firewall_on:
        break;
    }
    return [_firewall flag:PREF_BLOCK_MODE]     ? @"Firewall is on, blocking everything"
           : [_firewall flag:PREF_PASSIVE_MODE] ? @"Firewall is on, in passive mode"
                                                : @"Firewall is on";
}

/*
 * show_state — the menu bar item for the state the firewall is in.
 */
- (void)
show_state
{
    BOOL on = _firewall.state == firewall_on;

    /* Pale while nothing is checked. */
    _status_item.button.appearsDisabled = !on;
    _status_item.button.accessibilityLabel = [self state_text];
    _status_item.button.toolTip = [self state_text];
    _status_item.visible = !(on && [_firewall flag:PREF_NO_ICON_MODE]);
    _state_line.title = [self state_text];
    _problem_line.hidden = _firewall.problem == nil;
}

/*
 * firewall_changed: — show the new state; tell the user of one that needs
 * them, once.
 *
 * Inputs:
 *   notification — the firewall's
 */
- (void)
firewall_changed:(NSNotification *)notification
{
    firewall_state before = _state;

    _state = _firewall.state;
    [self show_state];
    if (_state == before) {
        return;
    }
    if (_state != firewall_on) {
        [_alerts drop_all];
    }
    if (_state == firewall_failed) {
        [self show_problem:nil];
    } else if (_state == firewall_waiting) {
        [self ask_for_approval];
    } else if (_state == firewall_on && [_firewall flag:PREF_AWAY_RULES]) {
        [self tell_of_away_rules];
    }
}

/*
 * show_problem: — why the firewall is not on.
 *
 * Inputs:
 *   sender — the menu item, or nil
 */
- (void)
show_problem:(id)sender
{
    [NSApp activate];
    shared_ui_notice(nil, @"The firewall is not on", _firewall.problem, nil);
}

/*
 * ask_for_approval — macOS waits for the user to allow the extension: offer
 * to open the place.
 */
- (void)
ask_for_approval
{
    [NSApp activate];
    [SharedToolPanel show_message:@"Allow the network extension"
                          message:@"macOS runs " @SPARROW_APP_NAME "’s network extension once you allow it: System "
                                   "Settings ▸ General ▸ Login Items & Extensions ▸ Network Extensions."
                           symbol:@"shield" buttons:@[ @"Open System Settings", @"Later" ] destructive:-1 over:nil
                          handler:^(NSInteger index) {
        if (index == 0) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:SETTINGS_EXTENSIONS_URL]];
        }
    }];
}

/*
 * tell_of_away_rules — programs connected while nobody could be asked: say
 * so once, and offer the rules they got.
 */
- (void)
tell_of_away_rules
{
    [_firewall change:@{ PREF_AWAY_RULES : @NO }];
    [NSApp activate];
    [SharedToolPanel show_message:@"Programs connected while " @SPARROW_APP_NAME " was not running"
                          message:@"They were allowed, as nobody could be asked, and each has a rule now."
                           symbol:@"shield" buttons:@[ @"Show Rules", @"Close" ] destructive:-1 over:nil
                          handler:^(NSInteger index) {
        if (index == 0) {
            [self.rules show_kind:RULE_TYPE_PASSIVE];
        }
    }];
}

/* ── Commands ──────────────────────────────────────────────────────────── */

/*
 * run_toggle_firewall — Turn Firewall On or Off.
 *
 * Inputs (as each of these):
 *   target — the delegate
 *   sender — the item
 */
static void
run_toggle_firewall(id target, id sender)
{
    app_delegate *app = target;

    if (app->_firewall.state != firewall_off && app->_firewall.state != firewall_failed) {
        [app->_firewall turn_off:^{}];
    } else if (firewall_was_set_up()) {
        [app->_firewall turn_on:nil];
    } else {
        [app ask_for_setup];
    }
}

/*
 * run_show_connections — Show Connections.
 */
static void
run_show_connections(id target, id sender)
{
    [((app_delegate *)target)->_status_item show_window];
}

/*
 * run_show_rules — Show Rules.
 */
static void
run_show_rules(id target, id sender)
{
    [((app_delegate *)target).rules show];
}

/*
 * run_add_rule — Add Rule….
 */
static void
run_add_rule(id target, id sender)
{
    [((app_delegate *)target).rules add_rule];
}

/*
 * run_import — Import Rules….
 */
static void
run_import(id target, id sender)
{
    [((app_delegate *)target).rules import_rules];
}

/*
 * run_export — Export Rules….
 */
static void
run_export(id target, id sender)
{
    [((app_delegate *)target).rules export_rules];
}

/*
 * run_clean_up — Clean Up Rules….
 */
static void
run_clean_up(id target, id sender)
{
    [((app_delegate *)target).rules clean_up_rules];
}

/*
 * run_use_profile — a profile in the menu.
 */
static void
run_use_profile(id target, id sender)
{
    NSString *name = shared_command_param(sender);

    [((app_delegate *)target)->_firewall use_profile:name.length == 0 ? nil : name done:^(BOOL ok) {
        if (!ok) {
            shared_ui_notice(nil, @"The profile is not in use", @"The network extension could not switch to it.", nil);
        }
    }];
}

/*
 * run_settings — Settings….
 */
static void
run_settings(id target, id sender)
{
    app_delegate *app = target;

    if (app->_settings == nil) {
        app->_settings = [[settings_window alloc] init_with_firewall:app->_firewall threats:app->_threats
                                                           uninstall:^{ [app ask_to_uninstall]; }];
    }
    [NSApp activate];
    [app->_settings showWindow:nil];
}

/*
 * run_about — the About panel.
 */
static void
run_about(id target, id sender)
{
    [NSApp activate];
    shared_ui_show_about(about_motto, nil);
}

/*
 * run_quit — Quit: turn the firewall off first, after asking.  When the app
 * ends in another way (logging out, make install) the filter stays on: the
 * extension then goes by the rules, and allows what none decides and makes a
 * rule of it, until the app is back.
 */
static void
run_quit(id target, id sender)
{
    app_delegate *app = target;

    if (app->_firewall.state != firewall_on) {
        [NSApp terminate:nil];
        return;
    }
    [NSApp activate];
    shared_ui_confirm(nil, @"Quit " @SPARROW_APP_NAME "?",
                      @"This turns the firewall off: every program can connect until you open it again.", @"Quit", NO,
                      ^(BOOL confirmed) {
        if (confirmed) {
            [app->_firewall turn_off:^{ [NSApp terminate:nil]; }];
        }
    });
}

/*
 * firewall_look — Turn Firewall On, worded and drawn for what it will do.
 *
 * Inputs (as each of these):
 *   target — the delegate
 *   item   — the item
 *   state  — its look
 *
 * Output:
 *   YES when it can run.
 */
static BOOL
firewall_look(id target, id item, SharedCommandState *state)
{
    firewall *firewall = ((app_delegate *)target)->_firewall;
    BOOL off = firewall.state == firewall_off || firewall.state == firewall_failed;

    if (!off) {
        shared_command_state_set(state, @"Turn Firewall Off", @"shield.fill", NO);
    }
    return YES;
}

/*
 * is_on — for what needs the extension.
 */
static BOOL
is_on(id target, id item, SharedCommandState *state)
{
    return ((app_delegate *)target)->_firewall.state == firewall_on;
}

/*
 * profile_look — a profile's item: ticked when it is in use.
 */
static BOOL
profile_look(id target, id item, SharedCommandState *state)
{
    NSString *name = shared_command_param(item);

    state.checked = [name isEqualToString:((app_delegate *)target)->_firewall.profile ?: @""];
    return is_on(target, item, state);
}

static const shared_command_handler_t handlers[] = {
    { @"toggle-firewall",  run_toggle_firewall,  firewall_look },
    { @"show-connections", run_show_connections, NULL },
    { @"show-rules",       run_show_rules,       NULL },
    { @"add-rule",         run_add_rule,         is_on },
    { @"import-rules",     run_import,           is_on },
    { @"export-rules",     run_export,           is_on },
    { @"clean-up-rules",   run_clean_up,         is_on },
    { @"use-profile",      run_use_profile,      profile_look },
    { @"settings",         run_settings,         NULL },
    { @"about",            run_about,            NULL },
    { @"quit",             run_quit,             NULL },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_app_command: — run the command an item stands for.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
run_app_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validateUserInterfaceItem: — whether an item's command can run now.
 *
 * Inputs:
 *   item — the item
 *
 * Output:
 *   YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (item.action == @selector(show_problem:)) {
        return YES;
    }
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── The end ───────────────────────────────────────────────────────────── */

/*
 * ask_to_uninstall — take Sparrow out of macOS, after asking, and quit.
 */
- (void)
ask_to_uninstall
{
    shared_ui_confirm(_settings.window, @"Uninstall " @SPARROW_APP_NAME "?",
                      @"The rules, settings and profiles are deleted, and the network filter and extension are "
                       "removed from macOS, which asks for an administrator’s password. Then move the app to the "
                       "Trash.",
                      @"Uninstall", YES, ^(BOOL confirmed) {
        if (!confirmed) {
            return;
        }
        if (SMAppService.mainAppService.status == SMAppServiceStatusEnabled) {
            [SMAppService.mainAppService unregisterAndReturnError:NULL];
        }
        [self->_firewall uninstall:^(NSString *problem) {
            shared_ui_notice(nil, problem == nil ? @SPARROW_APP_NAME " is uninstalled"
                                                 : @SPARROW_APP_NAME " is not wholly uninstalled",
                             problem ?: @"Move the app to the Trash.", ^{ [NSApp terminate:nil]; });
        }];
    });
}

/*
 * applicationSupportsSecureRestorableState: — nothing is restored; YES keeps
 * AppKit from warning about it.
 *
 * Inputs:
 *   app — the application
 *
 * Output:
 *   YES.
 */
- (BOOL)
applicationSupportsSecureRestorableState:(NSApplication *)app
{
    return YES;
}

@end
