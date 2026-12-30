/*
 * app_delegate.m — launch, the menu bar, and the commands' dispatch.
 */
#import "app_delegate.h"

#import "activity_window.h"
#import "app_prefs.h"
#import "main_window.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_menus.h"
#import "shared_notice.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

/* Every command: the menus and the toolbar are made from this table. */
static const shared_command_t commands[] = {
    { @"about", @"About " @DRIVES_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"account", @"Sign In to Google…", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"show-window", @"Show " @DRIVES_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
    { @"mount", @"Mount", @"m", NSEventModifierFlagCommand | NSEventModifierFlagShift, SharedCommandScopeApp,
      @"externaldrive.badge.plus", @"Mount the drive, to read and write" },
    { @"mount-read-only", @"Mount Read Only", @"m",
      NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption, SharedCommandScopeApp,
      @"lock", @"Mount the drive so that nothing in it can be changed" },
    { @"unmount", @"Unmount", @"e", NSEventModifierFlagCommand, SharedCommandScopeApp, @"eject",
      @"Unmount the drive; its files stay in Google Drive" },
    { @"remount", @"Remount", @"r", NSEventModifierFlagCommand | NSEventModifierFlagOption, SharedCommandScopeApp,
      @"arrow.triangle.2.circlepath", @"Unmount and mount again, for a drive that is stuck" },
    { @"reveal", @"Show in Files", @"r", NSEventModifierFlagCommand | NSEventModifierFlagShift,
      SharedCommandScopeApp, @"folder", @"Open the drive in Files" },
    { @"link", @"Make Link…", @"l", NSEventModifierFlagCommand, SharedCommandScopeApp, @"link",
      @"Put a symbolic link to the drive somewhere else" },
    { @"remove-link", @"Remove Link", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"refresh", @"Refresh", @"r", NSEventModifierFlagCommand, SharedCommandScopeApp, @"arrow.clockwise",
      @"Read the list of drives again" },
    { @"search", @"Search", @"f", NSEventModifierFlagCommand, SharedCommandScopeApp, nil, nil },
    { @"activity", @"Activity", @"a", NSEventModifierFlagCommand | NSEventModifierFlagOption, SharedCommandScopeApp,
      @"waveform.path.ecg", @"What the mounts use of the Mac, and their log" },
};

@implementation app_delegate {
    drive_library *_library;
    main_window *_window;
    shared_menu_bar_item *_menu_bar_item;
}

/*
 * init_with_library: — see app_delegate.h.
 */
- (instancetype)
init_with_library:(drive_library *)library
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _library = library;
    return self;
}

/*
 * run_about — About Drives.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(@"Your Google Drive, as folders on this Mac.", nil);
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
 * run_show_window — Show Drives.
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

/*
 * run_activity — Activity.
 *
 * Inputs:
 *   target — the app_delegate
 *   sender — the menu item
 */
static void
run_activity(id target, id sender)
{
    [activity_window.shared showWindow:nil];
    [NSApp activate];
}

static const shared_command_handler_t handlers[] = {
    { @"about", run_about, NULL },
    { @"settings", run_settings, NULL },
    { @"show-window", run_show_window, NULL },
    { @"activity", run_activity, NULL },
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
 * build_menu_bar — the app, File, Edit, Drive, View and Window menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app_menu = shared_menu_add(bar, @DRIVES_APP_NAME);
    NSMenu *file_menu = shared_menu_add(bar, @"File");
    NSMenu *edit_menu = shared_menu_add(bar, @"Edit");
    NSMenu *view_menu;

    shared_command_add_items(app_menu, @[ @"about", shared_command_rule, @"settings", @"account",
                                          shared_command_rule ]);
    shared_menu_add_app_items(app_menu, @DRIVES_APP_NAME);
    [file_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    shared_menu_add_edit_items(edit_menu);
    shared_command_add_items(edit_menu, @[ shared_command_rule, @"search" ]);
    shared_command_add_items(shared_menu_add(bar, @"Drive"), @[ @"mount", @"mount-read-only", @"unmount", @"remount",
                                                                shared_command_rule, @"reveal", @"link",
                                                                @"remove-link" ]);
    view_menu = shared_menu_add(bar, @"View");
    shared_command_add_items(view_menu, @[ @"refresh", shared_command_rule ]);
    shared_menu_add_full_screen(view_menu);
    shared_menu_add_window_menu(bar, @[ shared_command_menu_item(@"show-window", nil),
                                        shared_command_menu_item(@"activity", nil) ]);
    NSApp.mainMenu = bar;
}

/*
 * show_state — have the menu bar item say whether a mount is stuck.
 */
- (void)
show_state
{
    NSUInteger mounted = 0, stuck = 0;

    for (drive_record *drive in _library.drives) {
        mounted += drive.mount != nil;
        stuck += drive.mount != nil && drive.state <= mount_state_stuck;
    }
    _menu_bar_item.button.title = stuck > 0 ? @"⚠️" : @"";
    _menu_bar_item.button.toolTip = stuck > 0
        ? [NSString stringWithFormat:@"%lu of %lu mounted drives not answering", (unsigned long)stuck,
                                     (unsigned long)mounted]
        : [NSString stringWithFormat:@"%lu mounted", (unsigned long)mounted];
}

/*
 * applicationDidFinishLaunching: — build the interface, and show the window
 * unless macOS opened Drives at login.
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
    _window = [[main_window alloc] init_with_library:_library];
    _menu_bar_item = [[shared_menu_bar_item alloc]
        init_with_window:_window.window
                commands:@[ @"show-window", @"activity", shared_command_rule, @"settings", @"about" ]];
    _window.shown = ^{
        [weak_self show_state];
    };
    _library.stuck = ^(mount_record *mount) {
        if (app_prefs_notify()) {
            shared_notice_show(mount.ident, [NSString stringWithFormat:@"“%@” has stopped answering", mount.name],
                               @"Remounting it usually helps. Files in Google Drive are not touched.", YES, nil);
        }
    };
    shared_notice_install(@"Remount", ^(NSString *ident, BOOL on_button) {
        app_delegate *delegate = weak_self;

        if (on_button) {
            [delegate->_window remount:ident];
        } else {
            run_show_window(delegate, nil);
        }
    });
    _menu_bar_item.button.image = shared_ui_app_icon(@"menu_bar_icon.png", look_menu_bar_icon);
    _menu_bar_item.button.imagePosition = NSImageLeft;
    [self show_state];
    [_library refresh];
    if (at_login) {
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    } else {
        [_window showWindow:nil];
        [NSApp activate];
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

/*
 * applicationDidBecomeActive: — a mount may have been allowed in System
 * Settings, or a drive shared, while another app was in front.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    [_library refresh];
}

@end
