/*
 * app_delegate.m — launch, the menu bar, and the commands' dispatch.
 */
#import "app_delegate.h"

#import "app_prefs.h"
#import "main_window.h"
#import "shared_notice.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_menus.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

/* Every command: the menus are made from this table, and the hover help of the
 * window's buttons. */
static const shared_command_t commands[] = {
    { @"about", @"About " @AUDIT_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"setup", @"Check Setup…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"show-window", @"Show " @AUDIT_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"approve", @"Establish Baseline…", @"a", NSEventModifierFlagCommand | NSEventModifierFlagShift, SharedCommandScopeApp,
      nil, @"Make this Mac as it is now the System Baseline, with Touch ID or your password" },
    { @"run-audit", @"Run Security Audit", @"u", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, nil, @"Look for weaknesses of this Mac, and at what changed since the baseline" },
    { @"fix", @"Fix…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"except", @"Make Exception", @"e", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"advise", @"Ask Claude…", @"", 0, SharedCommandScopeApp, nil,
      @"Have Claude Code say what each item is and which deserve a closer look" },
    { @"check", @"Check Now", @"r", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"reveal", @"Show in Files", @"r", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, nil, nil },
    { @"copy-details", @"Copy Details", @"c", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, nil, nil },
    { @"search", @"Search", @"f", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"view-baseline", @"Baseline", @"1", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"view-changes", @"Changes", @"2", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"view-activity", @"Activity", @"3", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"view-findings", @"Findings", @"4", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
};

@implementation app_delegate {
    monitor *_monitor;
    main_window *_window;                   /* nil until it is first shown */
    settings_window *_settings;             /* likewise */
    shared_menu_bar_item *_menu_bar_item;
}

/*
 * init_with_monitor: — see app_delegate.h.
 */
- (instancetype)
init_with_monitor:(monitor *)watcher
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _monitor = watcher;
    return self;
}

/*
 * controller — the main window's controller, made when it is first wanted: most
 * days Audit is only a picture in the menu bar.
 *
 * Output: the controller.
 */
- (main_window *)
controller
{
    if (_window == nil) {
        _window = [[main_window alloc] init_with_monitor:_monitor];
    }
    return _window;
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/* Each of these runs one command: `target` is the app_delegate, `sender` the
 * item, not used. */

/* run_about — About Audit. */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(@"Watches what System Integrity Protection no longer does.", nil);
}

/* run_show_window — Show Audit. */
static void
run_show_window(id target, id sender)
{
    app_delegate *delegate = target;

    [delegate->_menu_bar_item show_window];
}

/* run_approve — Establish Baseline…; the window comes to the front, to show
 * what. */
static void
run_approve(id target, id sender)
{
    main_window *window;

    run_show_window(target, sender);
    window = [(app_delegate *)target controller];
    if (window.view_shown != window_view_changes) {
        window.view_shown = window_view_baseline;
    }
    [window approve];
}

/* run_audit — Run Security Audit; the window comes to the front, at it. */
static void
run_audit(id target, id sender)
{
    main_window *window;

    run_show_window(target, sender);
    window = [(app_delegate *)target controller];
    window.view_shown = window_view_findings;
    [window.security run];
}

/* run_fix — Fix…: what the button of the selected issue does. */
static void
run_fix(id target, id sender)
{
    [[(app_delegate *)target controller].security fix];
}

/* run_except — Make Exception, or Remove Exception. */
static void
run_except(id target, id sender)
{
    [[(app_delegate *)target controller].security except];
}

/* run_advise — Ask Claude…. */
static void
run_advise(id target, id sender)
{
    [[(app_delegate *)target controller] advise];
}

/* run_check — Check Now. */
static void
run_check(id target, id sender)
{
    app_delegate *delegate = target;

    [delegate->_monitor check];
}

/* run_reveal — Show in Files. */
static void
run_reveal(id target, id sender)
{
    [[(app_delegate *)target controller] reveal];
}

/* run_copy — Copy Details. */
static void
run_copy(id target, id sender)
{
    [[(app_delegate *)target controller] copy_details];
}

/* run_search — Search. */
static void
run_search(id target, id sender)
{
    [[(app_delegate *)target controller] search];
}

/* run_baseline, run_changes, run_findings, run_activity — the window's
 * lists. */
static void
run_findings(id target, id sender)
{
    [(app_delegate *)target controller].view_shown = window_view_findings;
}

static void
run_changes(id target, id sender)
{
    [(app_delegate *)target controller].view_shown = window_view_changes;
}

static void
run_baseline(id target, id sender)
{
    [(app_delegate *)target controller].view_shown = window_view_baseline;
}

static void
run_activity(id target, id sender)
{
    [(app_delegate *)target controller].view_shown = window_view_activity;
}

/* run_settings — Settings…, also from the menu bar with another app in front. */
static void
run_settings(id target, id sender)
{
    app_delegate *delegate = target;
    __weak app_delegate *weak_delegate = delegate;

    if (delegate->_settings == nil) {
        delegate->_settings = [[settings_window alloc] init_with_monitor:delegate->_monitor];
        delegate->_settings.review = ^{
            run_show_window(weak_delegate, nil);
            run_baseline(weak_delegate, nil);
        };
    }
    [delegate->_settings showWindow:nil];
    [NSApp activate];
}

/* run_setup — Check Setup…: Settings, at the checklist. */
static void
run_setup(id target, id sender)
{
    app_delegate *delegate = target;

    run_settings(target, sender);
    [delegate->_settings show_section:settings_section_setup];
}

/* Each of these says whether a command can run now: `target` is the
 * app_delegate, `item` not used, `state` the command's look. */

/* can_approve — a baseline can be established; the title says whether it is
 * the first. */
static BOOL
can_approve(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    state.title = [delegate->_monitor approve_title];
    return [delegate->_monitor can_approve];
}

/* can_advise — there is something to ask about. */
static BOOL
can_advise(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    return [delegate->_window can_advise];
}

/* can_audit — there is something to look at, and no audit is under way. */
static BOOL
can_audit(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    return delegate->_window != nil ? [delegate->_window can_run] : delegate->_monitor.findings.count > 0;
}

/* can_fix — an issue is selected that has a button, which gives the title. */
static BOOL
can_fix(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;
    audit_view *security = delegate->_window.security;
    BOOL can = delegate->_window.view_shown == window_view_findings && [security can_fix];

    if (can) {
        state.title = [(issue *)security.pane.selected.firstObject cure].button;
    }
    return can;
}

/* can_except — issues are selected. */
static BOOL
can_except(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;
    BOOL excepted = NO;
    BOOL can = delegate->_window.view_shown == window_view_findings && [delegate->_window.security can_except:&excepted];

    if (can && excepted) {
        state.title = @"Remove Exception";
    }
    return can;
}

/* can_reveal — a file is selected. */
static BOOL
can_reveal(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    return [delegate->_window can_reveal];
}

/* can_copy — a row is selected. */
static BOOL
can_copy(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    return [delegate->_window has_selection];
}

/* can_baseline, can_changes, can_findings, can_activity — always; the one
 * shown is ticked. */
static BOOL
can_findings(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    state.checked = delegate->_window.view_shown == window_view_findings;
    return YES;
}

static BOOL
can_changes(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    state.checked = delegate->_window.view_shown == window_view_changes;
    return YES;
}

static BOOL
can_baseline(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    state.checked = delegate->_window != nil && delegate->_window.view_shown == window_view_baseline;
    return YES;
}

static BOOL
can_activity(id target, id item, SharedCommandState *state)
{
    app_delegate *delegate = target;

    state.checked = delegate->_window.view_shown == window_view_activity;
    return YES;
}

static const shared_command_handler_t handlers[] = {
    { @"about", run_about, NULL },
    { @"settings", run_settings, NULL },
    { @"setup", run_setup, NULL },
    { @"show-window", run_show_window, NULL },
    { @"approve", run_approve, can_approve },
    { @"run-audit", run_audit, can_audit },
    { @"fix", run_fix, can_fix },
    { @"except", run_except, can_except },
    { @"advise", run_advise, can_advise },
    { @"check", run_check, NULL },
    { @"reveal", run_reveal, can_reveal },
    { @"copy-details", run_copy, can_copy },
    { @"search", run_search, NULL },
    { @"view-baseline", run_baseline, can_baseline },
    { @"view-changes", run_changes, can_changes },
    { @"view-findings", run_findings, can_findings },
    { @"view-activity", run_activity, can_activity },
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
 *   item — the item, given the command's current look
 *
 * Output: YES if it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── Building ───────────────────────────────────────────────────────────── */

/*
 * build_menu_bar — the app, File, Edit, View and Window menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app_menu = shared_menu_add(bar, @AUDIT_APP_NAME);
    NSMenu *file_menu = shared_menu_add(bar, @"File");
    NSMenu *edit_menu = shared_menu_add(bar, @"Edit");
    NSMenu *view_menu = shared_menu_add(bar, @"View");

    shared_command_add_items(app_menu, @[ @"about", shared_command_rule, @"settings", @"setup", shared_command_rule ]);
    shared_menu_add_app_items(app_menu, @AUDIT_APP_NAME);
    shared_command_add_items(file_menu, @[ @"approve", @"check", shared_command_rule, @"run-audit", @"advise", @"fix",
                                           @"except", shared_command_rule, @"reveal", shared_command_rule ]);
    [file_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    shared_menu_add_edit_items(edit_menu);
    shared_command_add_items(edit_menu, @[ @"copy-details", shared_command_rule, @"search" ]);
    shared_command_add_items(view_menu, @[ @"view-baseline", @"view-changes", @"view-activity", @"view-findings",
                                           shared_command_rule ]);
    shared_menu_add_full_screen(view_menu);
    shared_menu_add_window_menu(bar, @[ shared_command_menu_item(@"show-window", nil) ]);
    NSApp.mainMenu = bar;
}

/*
 * build_menu_bar_item — the eye in the menu bar, and its menu.
 */
- (void)
build_menu_bar_item
{
    NSMenu *menu = [[NSMenu alloc] init];
    __weak app_delegate *weak_self = self;

    shared_command_add_items(menu, @[ @"show-window", @"approve", @"check", @"run-audit", shared_command_rule,
                                      @"settings", @"setup", @"about", shared_command_rule ]);
    [menu addItem:shared_menu_item(@"Quit " @AUDIT_APP_NAME, @selector(terminate:), @"", 0)];
    _menu_bar_item = [[shared_menu_bar_item alloc] init_with_menu:menu window:^NSWindow *{
        return [weak_self controller].window;
    }];
    _menu_bar_item.button.image = shared_ui_app_icon(@"menu_bar_icon.png", look_menu_bar_icon);
    _menu_bar_item.button.imagePosition = NSImageLeft;
}

/*
 * show_state — have the menu bar item, and the windows there are, show the
 * monitor's state.
 */
- (void)
show_state
{
    NSString *sign = @"";
    BOOL blind = NO;

    switch (_monitor.state) {
    case monitor_clean:
        break;
    case monitor_changed:
        sign = [NSString stringWithFormat:@"⚠️ %lu", (unsigned long)_monitor.changed_count];
        break;
    case monitor_forged:
        sign = @"⚠️";
        break;
    case monitor_no_helper:
    case monitor_no_database:
        sign = @"⚠️";
        blind = YES;
        break;
    case monitor_checking:
        sign = @"…";
        break;
    case monitor_unapproved:
        sign = @"?";
        break;
    }
    _menu_bar_item.button.title = sign;
    _menu_bar_item.button.appearsDisabled = blind;
    _menu_bar_item.button.toolTip = [_monitor summary];
    if (_window.window.visible) {
        [_window show_state];
    }
    if (_settings.window.visible) {
        [_settings show_setup];
    }
}

/*
 * applicationDidFinishLaunching: — build the interface, and show the window
 * unless macOS opened Audit at login.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    BOOL at_login = [event paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem;
    __weak app_delegate *weak_self = self;

    app_prefs_register();
    shared_commands_install(commands, sizeof(commands) / sizeof(commands[0]));
    shared_ui_quit_on_signals(nil);
    [self build_menu_bar];
    [self build_menu_bar_item];
    shared_notice_install(nil, ^(NSString *ident, BOOL on_button) {
        app_delegate *delegate = weak_self;

        run_show_window(delegate, nil);
        if (delegate->_monitor.state == monitor_changed) {
            run_changes(delegate, nil);
        }
    });
    _monitor.changed = ^{
        [weak_self show_state];
    };
    _monitor.alert = ^(NSString *title, NSString *text) {
        if (app_prefs_notify()) {
            shared_notice_show(nil, title, text, YES, nil);
        }
    };
    [self show_state];
    [_monitor start];
    if (at_login) {
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    } else {
        [_menu_bar_item show_window];
        [_window show_state];
    }
}

/*
 * applicationShouldHandleReopen:hasVisibleWindows: — the app was opened
 * again, from the Dock or a file browser: show the window.
 *
 * Inputs:
 *   app     — the application
 *   visible — whether any window is on screen
 *
 * Output: NO: it is done.
 */
- (BOOL)
applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    [_menu_bar_item show_window];
    return NO;
}

@end
