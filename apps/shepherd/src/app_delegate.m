/*
 * app_delegate.m — launch, the menu bar, and the commands' dispatch.
 */
#import "app_delegate.h"

#import "app_prefs.h"
#import "day_tokens.h"
#import "main_window.h"
#import "menu_bar_item.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menus.h"
#import "shared_ui.h"
#import "usage_monitor.h"

#include "identity.h"

/* Every command: the menus and the toolbar are made from this table. */
static const shared_command_t commands[] = {
    { @"about", @"About " @SHEPHERD_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"show-window", @"Show " @SHEPHERD_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"new-session", @"New Session…", @"n", NSEventModifierFlagCommand, SharedCommandScopeApp, @"plus",
      @"Start Claude Code in a folder" },
    { @"open", @"Resume in Terminal", @"o", NSEventModifierFlagCommand, SharedCommandScopeApp, @"terminal", nil },
    { @"copy-id", @"Copy Session ID", @"c", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, @"number", nil },
    { @"reveal", @"Show in Files", @"r", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, @"folder", @"Show the file in your file browser" },
    { @"quit-instance", @"Quit Instance…", @"", 0, SharedCommandScopeApp, @"stop.circle",
      @"Quit the selected Claude Code instances" },
    { @"trash", @"Move to Trash…", @"\b", NSEventModifierFlagCommand, SharedCommandScopeApp, @"trash", nil },
    { @"save", @"Save", @"s", NSEventModifierFlagCommand, SharedCommandScopeApp, @"square.and.arrow.down",
      @"Save the context file" },
    { @"revert", @"Revert to Saved", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"back-up", @"Back Up Now", @"b", NSEventModifierFlagCommand, SharedCommandScopeApp, @"archivebox",
      @"Back up Claude Code's configuration and sessions" },
    { @"restore", @"Restore Backup…", @"", 0, SharedCommandScopeApp, @"clock.arrow.circlepath",
      @"Restore the selected backup" },
    { @"restore-file", @"Restore from File…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"clean-up", @"Clean Up…", @"", 0, SharedCommandScopeApp, @"sparkles",
      @"Delete caches and leftovers from ~/.claude" },
    { @"refresh", @"Refresh", @"r", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"search", @"Search", @"f", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"toggle-sidebar", @"Hide Sidebar", @"s", NSEventModifierFlagCommand | NSEventModifierFlagControl,
      SharedCommandScopeApp, @"sidebar.left", nil },
};

@implementation app_delegate {
    main_window *_window;
    menu_bar_item *_menu_bar_item;
    usage_monitor *_usage;
}

/*
 * run_about — About Shepherd.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(@"Watches over your Claude Code.", nil);
}

/*
 * run_settings — Settings…, which the menu bar item's menu has too, when
 * another app may be in front.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_settings(id target, id sender)
{
    [settings_window.shared showWindow:nil];
    [NSApp activate];
}

/*
 * run_show_window — Show Shepherd.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_show_window(id target, id sender)
{
    app_delegate *delegate = target;

    [delegate->_menu_bar_item show_window];
}

static const shared_command_handler_t handlers[] = {
    { @"about", run_about, NULL },
    { @"settings", run_settings, NULL },
    { @"show-window", run_show_window, NULL },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_app_command: — run the command an item stands for: one of these, or the
 * window's.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
run_app_command:(id)sender
{
    if (!shared_command_run(handlers, handler_count, self, sender)) {
        [_window run_command:sender];
    }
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
    BOOL handled = NO;
    BOOL enabled = shared_command_validate(handlers, handler_count, self, item, &handled);

    return handled ? enabled : [_window validate_command:item];
}

/*
 * build_menu_bar — the app, File, Edit, View, Backup and Window menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app_menu = shared_menu_add(bar, @SHEPHERD_APP_NAME);
    NSMenu *file_menu = shared_menu_add(bar, @"File");
    NSMenu *edit_menu = shared_menu_add(bar, @"Edit");
    NSMenu *view_menu = shared_menu_add(bar, @"View");

    shared_command_add_items(app_menu, @[ @"about", shared_command_rule, @"settings", shared_command_rule ]);
    shared_menu_add_app_items(app_menu, @SHEPHERD_APP_NAME);
    shared_command_add_items(file_menu, @[ @"new-session", @"open", @"reveal", shared_command_rule, @"save",
                                           @"revert", shared_command_rule, @"quit-instance", @"trash",
                                           shared_command_rule ]);
    [file_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    shared_menu_add_edit_items(edit_menu);
    shared_command_add_items(edit_menu, @[ shared_command_rule, @"copy-id", @"search" ]);
    shared_command_add_items(view_menu, @[ @"refresh", @"toggle-sidebar", shared_command_rule ]);
    shared_menu_add_full_screen(view_menu);
    shared_command_add_items(shared_menu_add(bar, @"Backup"), @[ @"back-up", @"restore", @"restore-file",
                                                                 shared_command_rule, @"clean-up" ]);
    shared_menu_add_window_menu(bar, @[ shared_command_menu_item(@"show-window", nil) ]);
    NSApp.mainMenu = bar;
}

/*
 * applicationDidFinishLaunching: — build the interface and show the window.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    app_prefs_register();
    shared_commands_install(commands, sizeof(commands) / sizeof(commands[0]));
    shared_ui_quit_on_signals(nil);
    [self build_menu_bar];
    _window = [[main_window alloc] init];
    _menu_bar_item = [[menu_bar_item alloc] init_with_window:_window.window];

    main_window *window = _window;
    menu_bar_item *item = _menu_bar_item;

    _window.instances_read = ^(NSArray<instance_record *> *instances) {
        [item show_instances:instances];
    };
    _usage = [[usage_monitor alloc] init_with_read:^(NSArray<usage_day *> *days) {
        [item show_tokens:usage_last_days(days, NSDate.date, 1)[0].tokens];
        [window show_usage:days];
    }];
    [_window showWindow:nil];
    [NSApp activate];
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

/*
 * applicationDidBecomeActive: — files may have changed while another app was
 * in front.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    [_window refresh];
}

/*
 * applicationShouldTerminate: — not in the middle of a restore, nor with
 * changes not saved.
 *
 * Inputs:
 *   app — the application
 *
 * Output: whether to quit now, or once the window has seen to it.
 */
- (NSApplicationTerminateReply)
applicationShouldTerminate:(NSApplication *)app
{
    return [_window may_quit];
}

@end
