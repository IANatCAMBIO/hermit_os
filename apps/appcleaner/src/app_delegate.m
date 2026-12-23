/*
 * app_delegate.m — launch, the menu bar, and the commands' dispatch.
 */
#import "app_delegate.h"

#import "app_prefs.h"
#import "cleaner_window.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menus.h"
#import "shared_ui.h"

#include "identity.h"

static NSString *const about_motto = @"“Does this spark joy?” — Marie Kondo";

/* Every command: the menus and the toolbar are made from this table. */
static const shared_command_t commands[] = {
    { @"about", @"About " @CLEANER_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"scan-orphans", @"Scan for Orphan Files…", @"s", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, @"doc.text.magnifyingglass",
      @"Look for files left behind by apps that are no longer installed" },
    { @"delete-apps", @"Delete App…", @"\b", NSEventModifierFlagCommand, SharedCommandScopeApp, @"trash",
      @"Delete the selected apps and their files" },
    { @"toggle-list", @"Show Dropzone", @"l", NSEventModifierFlagCommand, SharedCommandScopeApp, @"square.dashed", nil },
};

@implementation app_delegate {
    cleaner_window *_cleaner;
}

/*
 * run_about — About AppCleaner.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(about_motto, nil);
}

/*
 * run_settings — Settings….
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_settings(id target, id sender)
{
    [settings_window.shared showWindow:nil];
}

static const shared_command_handler_t handlers[] = {
    { @"about", run_about, NULL },
    { @"settings", run_settings, NULL },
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
        [_cleaner run_command:sender];
    }
}

/*
 * validateUserInterfaceItem: — whether an item's command can run now.
 *
 * Inputs:
 *   item — the item, given the command's current look
 * Output:
 *   YES if it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    BOOL handled = NO;
    BOOL enabled = shared_command_validate(handlers, handler_count, self, item, &handled);

    return handled ? enabled : [_cleaner validate_command:item];
}

/*
 * build_menu_bar — the app, File, Edit, View and Window menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app_menu = shared_menu_add(bar, @CLEANER_APP_NAME);
    NSMenu *file_menu = shared_menu_add(bar, @"File");

    shared_command_add_items(app_menu, @[ @"about", shared_command_rule, @"settings", shared_command_rule ]);
    shared_menu_add_app_items(app_menu, @CLEANER_APP_NAME);
    shared_command_add_items(file_menu, @[ @"scan-orphans", @"delete-apps", shared_command_rule ]);
    [file_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    shared_menu_add_edit_items(shared_menu_add(bar, @"Edit"));
    shared_command_add_items(shared_menu_add(bar, @"View"), @[ @"toggle-list" ]);
    shared_menu_add_window_menu(bar, nil);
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
    _cleaner = [[cleaner_window alloc] init];
    [_cleaner showWindow:nil];
    [NSApp activate];
}

/*
 * applicationDidBecomeActive: — apps may have been installed or removed while
 * another program was in front.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    [_cleaner reload_apps];
}

/*
 * applicationShouldTerminate: — a deletion under way is finished first: an app
 * half in the Trash is worse than a moment's wait.
 *
 * Inputs:
 *   app — the application
 * Output:
 *   whether to quit now or when the window says so.
 */
- (NSApplicationTerminateReply)
applicationShouldTerminate:(NSApplication *)app
{
    if (!_cleaner.deleting) {
        return NSTerminateNow;
    }
    _cleaner.quit_when_done = YES;
    return NSTerminateLater;
}

@end
