/*
 * main.m — application entry point: the menu bar, the window and the app
 * delegate.
 */
#import <Cocoa/Cocoa.h>

#import "identity.h"
#import "shared_commands.h"
#import "shared_menus.h"
#import "shared_ui.h"
#import "watch_window.h"

@interface santa_cam_delegate : NSObject <NSApplicationDelegate>
@end

/*
 * build_menu_bar — the app menu, the Camera menu and the Window menu.
 *
 * Output:
 *   the main menu.
 */
static NSMenu *
build_menu_bar(void)
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenu *app = shared_menu_add(bar, @SANTA_CAM_APP_NAME);

    [app addItemWithTitle:@"About " SANTA_CAM_APP_NAME action:@selector(show_about:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    shared_menu_add_app_items(app, @SANTA_CAM_APP_NAME);

    NSMenu *camera = shared_menu_add(bar, @"Camera");

    shared_command_add_items(camera, @[ @"toggle-watch", @"test-photo", shared_command_rule, @"show-photos" ]);
    [camera addItem:NSMenuItem.separatorItem];
    [camera addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    shared_menu_add_window_menu(bar, nil);
    return bar;
}

@implementation santa_cam_delegate {
    santa_watcher *_watcher;
    watch_window *_window;
}

/*
 * applicationDidFinishLaunching: — show the window and turn the camera on.
 * Pictures go to Pictures/Santa Cam.
 *
 * Inputs:
 *   note — launch notification
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    NSURL *pictures = [NSFileManager.defaultManager URLsForDirectory:NSPicturesDirectory
                                                           inDomains:NSUserDomainMask].firstObject;

    watch_window_install_commands();
    shared_ui_quit_on_signals(nil);
    NSApp.mainMenu = build_menu_bar();
    _watcher = [[santa_watcher alloc]
        init_with_folder:[pictures URLByAppendingPathComponent:@SANTA_CAM_APP_NAME isDirectory:YES]];
    _window = [[watch_window alloc] init_with_watcher:_watcher];
    [_window showWindow:nil];
    [NSApp activate];
    [_watcher start_camera];
}

/*
 * show_about: — the About panel every Hermit OS app shows.
 *
 * Inputs:
 *   sender — menu item
 */
- (IBAction)
show_about:(id)sender
{
    shared_ui_show_about(@"He sees you when you're sleeping. Now it's mutual.", nil);
}

/*
 * applicationShouldTerminateAfterLastWindowClosed: — closing the window
 * quits, which turns the camera off.
 *
 * Inputs:
 *   app — the application
 *
 * Output:
 *   YES.
 */
- (BOOL)
applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    return YES;
}

@end

/*
 * main — start the Cocoa application.
 *
 * Output:
 *   process exit status (NSApplication never returns normally).
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        santa_cam_delegate *delegate = [[santa_cam_delegate alloc] init];   /* NSApplication does not keep it */

        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
