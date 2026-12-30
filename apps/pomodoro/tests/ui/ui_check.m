/*
 * ui_check.m — the whole app launched in-process, with light and dark
 * snapshots of its windows.  Both options stay off, so nothing is heard and
 * Do Not Disturb is not touched.
 *
 * Usage: ui_check <snapshot folder>
 */
#import "app_delegate.h"
#import "check.h"
#import "menu_bar_item.h"
#import "app_prefs.h"
#import "settings_window.h"
#import "shared_commands.h"

#include "shared_query.h"

/*
 * snapshot — draw a window, frame and all, in light and in dark.
 *
 * Inputs:
 *   window — the window
 *   folder — where the pictures go
 *   name   — their name, before the appearance's
 */
static void
snapshot(NSWindow *window, NSString *folder, NSString *name)
{
    for (NSAppearanceName look in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]) {
        NSView *frame = window.contentView.superview;
        NSString *file = [NSString stringWithFormat:@"%@/%@_%@.png", folder, name,
                                                    look == NSAppearanceNameAqua ? @"light" : @"dark"];

        window.appearance = [NSAppearance appearanceNamed:look];
        [window layoutIfNeeded];
        check_spin(0.3);

        NSBitmapImageRep *bitmap = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];

        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:bitmap];
        check([[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES],
              [@"snapshot " stringByAppendingString:file.lastPathComponent]);
    }
}

/*
 * button_titled — the button with a title, in a view or under it.
 *
 * Inputs:
 *   view  — the view
 *   title — the title
 *
 * Output:
 *   the button, or nil.
 */
static NSButton *
button_titled(NSView *view, NSString *title)
{
    if ([view isKindOfClass:NSButton.class] && [((NSButton *)view).title isEqualToString:title]) {
        return (NSButton *)view;
    }
    for (NSView *child in view.subviews) {
        NSButton *found = button_titled(child, title);

        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: ui_check <snapshot folder>\n");
            return 1;
        }
        check_sandbox();

        char *path = shared_db_path(NULL);
        shared_db *db = shared_db_open(path, NULL);

        free(path);
        check(db != NULL && shared_db_run(db, "INSERT INTO tasks (id, title, status) VALUES (1, 'Write the report', 1),"
                                              " (2, 'Call the plumber about the boiler, again', 0);"),
              @"a database with tasks");

        NSApplication *app = NSApplication.sharedApplication;
        app_delegate *delegate = [[app_delegate alloc] init];

        app.delegate = delegate;
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"" object:nil]];

        NSWindow *window = nil;

        for (NSWindow *open in app.windows) {
            window = [open.title isEqualToString:@"Pomodoro"] ? open : window;
        }
        if (!check(window != nil, @"the window opens, titled for the phase")) {
            return check_result();
        }
        check((window.styleMask & NSWindowStyleMaskTitled) != 0 &&
              (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 && !window.titlebarAppearsTransparent,
              @"it has a real title bar");
        check(window.toolbarStyle == NSWindowToolbarStyleExpanded && window.toolbar.items.count == 4,
              @"the toolbar is below it, with its buttons");

        __block NSPopUpButton *tasks;

        check_wait(^bool {
            tasks = (NSPopUpButton *)button_titled(window.contentView, @"No Task");
            return tasks != nil && !tasks.hidden;
        }, 5);
        check([[tasks.itemTitles componentsJoinedByString:@"|"]
                  isEqualToString:@"No Task|In Progress|Write the report|New|Call the plumber about the boiler, again"],
              @"the open tasks can be chosen");
        [tasks.menu performActionForItemAtIndex:2];
        check_str(tasks.titleOfSelectedItem, @"Write the report", @"and one is");

        NSButton *start = button_titled(window.contentView, @"Start");
        NSMenu *menu = [app.mainMenu itemAtIndex:1].submenu;

        snapshot(window, @(argv[1]), @"paused");
        check([start.keyEquivalent isEqualToString:@"\r"], @"Return presses Start");
        [start performClick:nil];
        [menu update];
        check_str(start.title, @"Pause", @"Start becomes Pause");
        check_str([menu itemAtIndex:0].title, @"Pause", @"and so does its menu item");
        snapshot(window, @(argv[1]), @"running");
        [start performClick:nil];
        check_str(start.title, @"Start", @"and back");

        menu_bar_item *item = [delegate valueForKey:@"_menu_bar_item"];
        pomodoro_timer *timer = [delegate valueForKey:@"_timer"];

        check(!item.visible, @"nothing in the menu bar while the window is open");
        [timer reset];
        [start performClick:nil];
        [window performMiniaturize:nil];
        check_spin(0.3);
        check(!window.visible && !window.miniaturized && item.visible, @"minimized, it is in the menu bar");
        check(app.activationPolicy == NSApplicationActivationPolicyAccessory, @"and not in the Dock");
        [timer advance:61];
        check([item.button.title hasPrefix:@"23:5"] && item.button.image != nil, @"a tomato and the time left");
        snapshot(item.button.window, @(argv[1]), @"menu_bar");
        [timer toggle];
        check_str(item.button.toolTip, @"Pomodoro, paused", @"which says when it is paused");
        [item.button performClick:nil];
        check(check_wait(^bool { return window.visible && !item.visible; }, 5) &&
              app.activationPolicy == NSApplicationActivationPolicyRegular, @"a click brings the window back");
        [timer reset];

        CGFloat height = NSHeight(window.frame), top = NSMaxY(window.frame);

        app_prefs_set_tasks(NO);
        check(tasks.hidden && NSHeight(window.frame) < height && NSMaxY(window.frame) == top,
              @"turned off, the menu is gone and the window closes up");
        snapshot(window, @(argv[1]), @"no_tasks");
        app_prefs_set_tasks(YES);
        check(check_wait(^bool { return !tasks.hidden; }, 5) && NSHeight(window.frame) == height,
              @"turned on, it is back");
        shared_db_run(db, "DELETE FROM tasks;");
        [delegate applicationDidBecomeActive:[NSNotification notificationWithName:@"" object:nil]];
        check(check_wait(^bool { return [tasks.titleOfSelectedItem isEqualToString:@"No Task"]; }, 5),
              @"a task that is gone is no longer chosen");
        shared_db_close(db);

        __weak settings_window *released = nil;

        @autoreleasepool {
            settings_window *settings = [[settings_window alloc] init];

            released = settings;
            [settings showWindow:nil];
            snapshot(settings.window, @(argv[1]), @"settings");
            [settings close];
        }
        check_spin(0.3);
        check(released == nil, @"a closed Settings window is released");
    }
    return check_result();
}
