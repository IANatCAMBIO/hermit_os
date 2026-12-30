/*
 * app_delegate.m — see app_delegate.h.
 */
#import "app_delegate.h"

#import "app_prefs.h"
#import "focus.h"
#import "identity.h"
#import "menu_bar_item.h"
#import "pomodoro_timer.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menus.h"
#import "shared_ui.h"
#import "sounds.h"
#import "task_book.h"
#import "timer_window.h"

static const CGFloat dock_icon = 128.0;

/* Every command: the menus and the toolbar are made from this table. */
static const shared_command_t commands[] = {
    { @"about", @"About " @POMODORO_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"show-window", @"Show " @POMODORO_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"toggle", @"Start", @"r", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"reset", @"Reset", @"r", NSEventModifierFlagCommand | NSEventModifierFlagShift, SharedCommandScopeApp,
      @"arrow.counterclockwise", @"Put the time back to the full length" },
    { @"do-not-disturb", @"Do Not Disturb During Pomodoros", @"d", NSEventModifierFlagCommand, SharedCommandScopeApp,
      @"moon", @"Do Not Disturb during pomodoros: off" },
    { @"ticking", @"Ticking Sound", @"t", NSEventModifierFlagCommand, SharedCommandScopeApp,
      @"speaker.slash", @"Ticking sound: off" },
};

@implementation app_delegate {
    pomodoro_timer *_timer;
    task_book *_tasks;
    timer_window *_window;
    menu_bar_item *_menu_bar_item;
    settings_window *_settings;     /* nil until first shown */
}

/* ── Command handlers ───────────────────────────────────────────────────── */
/* Each is given the app_delegate as its target. */

/* run_about — About Pomodoro. */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(@"Twenty-five minutes, then put the kettle on.", nil);
}

/* run_show_window — Show Pomodoro. */
static void
run_show_window(id target, id sender)
{
    [((app_delegate *)target)->_menu_bar_item show_window];
}

/* run_settings — Settings…, which the menu bar item's menu has too, when
 * another app may be in front. */
static void
run_settings(id target, id sender)
{
    app_delegate *delegate = target;

    if (delegate->_settings == nil) {
        delegate->_settings = [[settings_window alloc] init];
    }
    [delegate->_settings showWindow:nil];
    [NSApp activate];
}

/* run_toggle — start or pause. */
static void
run_toggle(id target, id sender)
{
    [((app_delegate *)target)->_timer toggle];
}

/* look_toggle — Start, or Pause; always possible. */
static BOOL
look_toggle(id target, id item, SharedCommandState *state)
{
    shared_command_state_set(state, timer_window_start_title(((app_delegate *)target)->_timer), nil, NO);
    return YES;
}

/* run_reset — restart the phase. */
static void
run_reset(id target, id sender)
{
    [((app_delegate *)target)->_timer reset];
}

/* run_do_not_disturb — turn the option on or off. */
static void
run_do_not_disturb(id target, id sender)
{
    app_prefs_set_do_not_disturb(!app_prefs_do_not_disturb());
}

/* look_do_not_disturb — a check mark in the menu, a filled moon in the toolbar. */
static BOOL
look_do_not_disturb(id target, id item, SharedCommandState *state)
{
    if (app_prefs_do_not_disturb()) {
        shared_command_state_set(state, nil, @"moon.fill", YES);
        state.tooltip = @"Do Not Disturb during pomodoros: on";
    }
    return YES;
}

/* run_ticking — turn the option on or off. */
static void
run_ticking(id target, id sender)
{
    app_prefs_set_ticking(!app_prefs_ticking());
}

/* look_ticking — a check mark in the menu, a sounding speaker in the toolbar. */
static BOOL
look_ticking(id target, id item, SharedCommandState *state)
{
    if (app_prefs_ticking()) {
        shared_command_state_set(state, nil, @"speaker.wave.2.fill", YES);
        state.tooltip = @"Ticking sound: on";
    }
    return YES;
}

static const shared_command_handler_t handlers[] = {
    { @"about", run_about, NULL },
    { @"show-window", run_show_window, NULL },
    { @"settings", run_settings, NULL },
    { @"toggle", run_toggle, look_toggle },
    { @"reset", run_reset, NULL },
    { @"do-not-disturb", run_do_not_disturb, look_do_not_disturb },
    { @"ticking", run_ticking, look_ticking },
};
static const size_t handler_count = sizeof handlers / sizeof handlers[0];

/*
 * run_app_command: — run the command an item stands for.
 *
 * Inputs:
 *   sender — the menu item, the toolbar item or the Start button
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
 *   item — the item, given its command's current look
 *
 * Output:
 *   YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/*
 * validateToolbarItem: — the same for the toolbar.
 *
 * Inputs:
 *   item — the toolbar item
 *
 * Output:
 *   YES when it can run.
 */
- (BOOL)
validateToolbarItem:(NSToolbarItem *)item
{
    return [self validateUserInterfaceItem:item];
}

/* ── Launch and quit ────────────────────────────────────────────────────── */

/*
 * build_menu_bar — the app, Timer and Window menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = shared_menu_add(bar, @POMODORO_APP_NAME), *timer = shared_menu_add(bar, @"Timer");

    shared_command_add_items(app, @[ @"about", shared_command_rule, @"settings", shared_command_rule ]);
    shared_menu_add_app_items(app, @POMODORO_APP_NAME);
    shared_command_add_items(timer, @[ @"toggle", @"reset", shared_command_rule, @"do-not-disturb", @"ticking",
                                       shared_command_rule ]);
    [timer addItem:shared_menu_item(@"Close", @selector(performClose:), @"w", NSEventModifierFlagCommand)];
    shared_menu_add_window_menu(bar, @[ shared_command_menu_item(@"show-window", nil) ]);
    NSApp.mainMenu = bar;
}

/*
 * applicationDidFinishLaunching: — build everything and show the window.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    NSImage *icon = shared_ui_app_icon(@"app_icon.icns", dock_icon);

    if (icon != nil) {
        NSApp.applicationIconImage = icon;      /* without macOS 26's grey backdrop */
    }
    shared_commands_install(commands, sizeof commands / sizeof commands[0]);
    shared_ui_quit_on_signals(nil);
    [self build_menu_bar];

    focus_keeper *keeper = [[focus_keeper alloc] init_with_switch:^(BOOL on, BOOL *changed) {
        return focus_switch(on, changed);
    }];

    _timer = [[pomodoro_timer alloc] init_with_keeper:keeper permitted:^{
        return focus_permitted();
    }];
    _tasks = [[task_book alloc] init];
    _window = [[timer_window alloc] init_with_timer:_timer tasks:_tasks];
    _window.window.delegate = self;
    _menu_bar_item = [[menu_bar_item alloc] init_with_window:_window.window timer:_timer];

    __weak app_delegate *weak_self = self;
    __weak timer_window *window = _window;
    task_book *tasks = _tasks;

    _timer.on_change = ^{
        [weak_self timer_changed];
    };
    _timer.on_phase_end = ^(enum pomodoro_event event) {
        if (event == POMODORO_EVENT_WORK_ENDED) {
            [tasks log_seconds:POMODORO_WORK_SECONDS];
        }
        sounds_ring(event);
        [NSApp requestUserAttention:NSInformationalRequest];
    };
    _timer.on_problem = ^(NSString *title, NSString *detail) {
        shared_ui_notice(nil, title, detail, nil);
    };
    _tasks.on_change = ^{
        [window refresh_tasks];
    };
    _tasks.on_problem = _timer.on_problem;
    [_tasks refresh];
    [_window showWindow:nil];
    [NSApp activate];
}

/*
 * timer_changed — show the timer, and tick if it should be heard.
 */
- (void)
timer_changed
{
    [_window refresh];
    [_menu_bar_item refresh];
    sounds_set_ticking(_timer.working && app_prefs_ticking());
}

/*
 * applicationDidBecomeActive: — tasks may have been added or done in another
 * app.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    [_tasks refresh];
}

/*
 * applicationShouldHandleReopen:hasVisibleWindows: — the app was opened
 * again: show the timer, which may be minimized.
 *
 * Inputs:
 *   app     — the application
 *   visible — whether any window is on screen
 *
 * Output:
 *   NO: it is done.
 */
- (BOOL)
applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    [_menu_bar_item show_window];
    return NO;
}

/*
 * windowShouldClose: — the timer's window is the app: closing it quits, even
 * with Settings open.  Minimizing it does not ask (shared_menu_bar.h).
 *
 * Inputs:
 *   sender — the window
 *
 * Output:
 *   NO: quitting closes it.
 */
- (BOOL)
windowShouldClose:(NSWindow *)sender
{
    [NSApp terminate:nil];
    return NO;
}

/*
 * applicationWillTerminate: — leave Do Not Disturb as it was found, and the
 * last pomodoro written.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationWillTerminate:(NSNotification *)note
{
    [_timer stop_for_quit];
    [_tasks finish];
}

@end
