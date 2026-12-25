/*
 * ui_check.m — Shepherd's window built in-process on a made-up ~/.claude: its
 * chrome, each list, the editor, the questions before a restore, and
 * Settings, with light and dark PNG snapshots.  Needs no Screen Recording or
 * Accessibility permission.
 *
 *   ui_check <snapshot dir>
 */
#import "app_delegate.h"
#import "app_prefs.h"
#import "claude_paths.h"
#import "settings_window.h"
#import "shared_commands.h"

#include <time.h>
#include <unistd.h>

#include "check.h"
#include "identity.h"
#include "processes.h"

static const double read_limit = 8.0;

/*
 * find — the first view of a class under another, with a given title if it is
 * a button.
 *
 * Inputs:
 *   root  — where to look
 *   class — the class
 *   title — the button's title; nil for any
 *
 * Output: the view, or nil.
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
 * Output: the window, or nil.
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
        check_spin(0.2);
        [window displayIfNeeded];
        rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES],
              [@"snapshot: " stringByAppendingString:file.lastPathComponent]);
    }
    window.appearance = nil;
}

/*
 * menu_item — a command's menu item, brought up to date.
 *
 * Inputs:
 *   ident — the command
 *
 * Output: the item, or nil.
 */
static NSMenuItem *
menu_item(NSString *ident)
{
    for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
        for (NSMenuItem *item in menu.submenu.itemArray) {
            if ([shared_command_ident(item) isEqualToString:ident]) {
                [menu.submenu update];
                return item;
            }
        }
    }
    return nil;
}

/*
 * choose — choose a command from the menu bar.
 *
 * Inputs:
 *   ident — the command
 */
static void
choose(NSString *ident)
{
    NSMenuItem *item = menu_item(ident);

    [NSApp sendAction:item.action to:item.target from:item];
}

/*
 * cell_text — what a list shows in a cell.
 *
 * Inputs:
 *   table — the list
 *   row   — the row
 *   ident — the column
 *
 * Output: the text.
 */
static NSString *
cell_text(NSTableView *table, NSInteger row, NSString *ident)
{
    NSTableCellView *cell = [table viewAtColumn:[table columnWithIdentifier:ident] row:row makeIfNecessary:YES];

    return cell.textField.stringValue;
}

/*
 * find_table — the visible table with a header, which is the list shown, or
 * the one without, which is the sidebar.
 *
 * Inputs:
 *   root   — where to look
 *   header — YES for the list
 *
 * Output: the table, or nil.
 */
static NSTableView *
find_table(NSView *root, BOOL header)
{
    if ([root isKindOfClass:NSTableView.class] && (((NSTableView *)root).headerView != nil) == header) {
        return (NSTableView *)root;
    }
    for (NSView *view in root.subviews) {
        NSTableView *found = view.hidden ? nil : find_table(view, header);

        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * show — pick a row of the sidebar and wait for its list.
 *
 * Inputs:
 *   window — the window
 *   row    — the sidebar's row
 *   count  — how many rows the list should have
 *
 * Output: the list.
 */
static NSTableView *
show(NSWindow *window, NSInteger row, NSInteger count)
{
    NSTableView *sidebar = find_table(window.contentView, NO);
    __block NSTableView *list;

    [sidebar selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    check_wait(^bool {
        list = find_table(window.contentView, YES);
        return list.numberOfRows == count;
    }, read_limit);
    check(list.numberOfRows == count, [NSString stringWithFormat:@"list %ld: its rows", (long)row]);
    return list;
}

/*
 * make_up — a configuration with one instance (this process), two sessions,
 * two context files and one archive.
 */
static void
make_up(void)
{
    NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"Development/meadow"];
    NSString *live = @"11111111-2222-3333-4444-555555555555", *old = @"aaaaaaaa-0000-0000-0000-000000000000";
    NSString *start = [NSString stringWithFormat:@"{\"type\":\"user\",\"cwd\":\"%@\",\"message\":{}}\n", folder];
    process_info_t info;
    char started[64];
    struct tm parts;

    process_read(getpid(), &info);
    gmtime_r(&info.started, &parts);
    strftime(started, sizeof(started), "%a %b %e %H:%M:%S %Y", &parts);
    check_write([NSString stringWithFormat:@".claude/projects/%@/%@.jsonl", claude_project_name(folder), live],
                [start stringByAppendingString:
                    @"{\"type\":\"assistant\",\"timestamp\":\"9999\",\"message\":{\"id\":\"m\",\"model\":\"claude-opus-5-6\",\"usage\":"
                     "{\"input_tokens\":4,\"output_tokens\":1088,\"cache_creation_input_tokens\":23517,"
                     "\"cache_read_input_tokens\":52293},\"content\":[{\"type\":\"tool_use\",\"id\":\"t\",\"name\":"
                     "\"Bash\",\"input\":{\"description\":\"Count the sheep\"}}]}}\n"
                     "{\"type\":\"ai-title\",\"aiTitle\":\"Mend the north fence\"}\n"]);
    check_write([NSString stringWithFormat:@".claude/projects/%@/%@.jsonl", claude_project_name(folder), old],
                [start stringByAppendingString:@"{\"type\":\"ai-title\",\"aiTitle\":\"Plan the spring shearing\"}\n"]);
    check_write(@".claude/sessions/1.json", [NSString stringWithFormat:
        @"{\"pid\":%d,\"sessionId\":\"%@\",\"cwd\":\"%@\",\"procStart\":\"%s\",\"name\":\"Mend the north fence\","
         "\"status\":\"busy\"}", getpid(), live, folder, started]);
    check_write(@".claude/CLAUDE.md", @"# Style\n\nPlain C where the task allows it.\n");
    check_write(@".claude/settings.json", @"{}\n");
    [NSFileManager.defaultManager createDirectoryAtPath:app_prefs_backup_dir() withIntermediateDirectories:YES
                                             attributes:nil error:NULL];
    [@"x" writeToFile:[app_prefs_backup_dir() stringByAppendingPathComponent:@"claude-backup-20261214-110917.tgz"]
           atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

/*
 * test_chrome — the title bar, the toolbar and the menus.
 *
 * Inputs:
 *   window — the window
 */
static void
test_chrome(NSWindow *window)
{
    size_t count = 0;
    const shared_command_t *table = shared_commands_table(&count);

    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent &&
          (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 &&
          window.titleVisibility == NSWindowTitleVisible, "chrome: an ordinary title bar");
    check(window.toolbarStyle == NSWindowToolbarStyleExpanded && !window.toolbar.allowsUserCustomization &&
          window.toolbar.displayMode == NSToolbarDisplayModeIconOnly, "chrome: the toolbar");
    for (NSToolbarItem *item in window.toolbar.items) {
        const shared_command_t *command = shared_command_find(item.itemIdentifier);

        check(command == NULL || command->icon == nil || item.image != nil,
              [@"chrome: a picture on " stringByAppendingString:item.itemIdentifier]);
    }
    for (size_t i = 0; i < count; i++) {
        check(menu_item(table[i].ident) != nil, [@"menus: " stringByAppendingString:table[i].ident]);
    }
}

/*
 * test_lists — what is running, and the sessions.
 *
 * Inputs:
 *   window — the window
 *   dir    — the snapshots' folder
 */
static void
test_lists(NSWindow *window, NSString *dir)
{
    NSTableView *list = show(window, 0, 1);

    check_str(cell_text(list, 0, @"state"), @"● Busy", @"running: its state");
    check_str(cell_text(list, 0, @"activity"), @"Running: Count the sheep", @"running: what it is doing");
    check_str(cell_text(list, 0, @"context"), @"76.9k", @"running: its context");
    check(!menu_item(@"quit-instance").enabled, "running: nothing selected, nothing to quit");
    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    check(menu_item(@"quit-instance").enabled, "running: an instance can be quit");
    check_str(menu_item(@"open").title, @"Show in Terminal", @"running: or shown");
    snapshot(window, dir, @"running");
    choose(@"quit-instance");
    check(window_with(@"Quit Instance") != nil, "running: quitting asks first");
    [find(window_with(@"Quit Instance").contentView, NSButton.class, @"Cancel") performClick:nil];

    list = show(window, 1, 2);
    snapshot(window, dir, @"sessions");
    for (NSInteger row = 0; row < 2; row++) {
        BOOL live = [cell_text(list, row, @"title") hasPrefix:@"● "];

        [list selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
        check_str(menu_item(@"open").title, live ? @"Show in Terminal" : @"Resume in Terminal",
                  live ? @"sessions: an open one is shown" : @"sessions: another is resumed");
    }
    check_str(cell_text(list, 0, @"folder"), @"~/Development/meadow", @"sessions: the folder");
}

/*
 * test_editor — a context file changed, looked away from, reverted, changed
 * again and saved.
 *
 * Inputs:
 *   window — the window
 *   dir    — the snapshots' folder
 */
static void
test_editor(NSWindow *window, NSString *dir)
{
    NSTableView *list = show(window, 4, 2);
    NSInteger row = [cell_text(list, 0, @"name") isEqualToString:@"CLAUDE.md"] ? 0 : 1;
    NSIndexSet *ours = [NSIndexSet indexSetWithIndex:(NSUInteger)row];
    NSIndexSet *other = [NSIndexSet indexSetWithIndex:(NSUInteger)(1 - row)];
    NSTextView *text;

    [list selectRowIndexes:ours byExtendingSelection:NO];
    text = find(window.contentView, NSTextView.class, nil);
    check([text.string hasPrefix:@"# Style"], "editor: the file selected");
    check(!menu_item(@"save").enabled, "editor: nothing to save");
    [window makeFirstResponder:text];
    [text insertText:@"New. " replacementRange:NSMakeRange(0, 0)];
    check(menu_item(@"save").enabled && window.documentEdited, "editor: typing is a change");
    check_str(cell_text(list, row, @"name"), @"CLAUDE.md — edited", @"editor: marked in the list");
    check(!menu_item(@"trash").enabled, "editor: ⌘⌫ is the text's while typing");
    snapshot(window, dir, @"context");

    [list selectRowIndexes:other byExtendingSelection:NO];
    check([text.string isEqualToString:@"{}\n"], "editor: another file");
    [list selectRowIndexes:ours byExtendingSelection:NO];
    check([text.string hasPrefix:@"New. # Style"], "editor: the change is still there");
    choose(@"revert");
    check([text.string hasPrefix:@"# Style"] && !window.documentEdited, "editor: reverted");

    [text insertText:@"Kept. " replacementRange:NSMakeRange(0, 0)];
    choose(@"save");
    check([[NSString stringWithContentsOfFile:claude_path(@"CLAUDE.md") encoding:NSUTF8StringEncoding error:NULL]
              hasPrefix:@"Kept. # Style"] && !window.documentEdited, "editor: saved");

    [text insertText:@"Ours. " replacementRange:NSMakeRange(0, 0)];
    check_write(@".claude/CLAUDE.md", @"theirs, and newer");
    choose(@"save");
    check(window_with(@"Save Anyway") != nil, "editor: a file changed meanwhile is not replaced without asking");
    [find(window_with(@"Save Anyway").contentView, NSButton.class, @"Cancel") performClick:nil];
    choose(@"revert");

    [list selectRowIndexes:other byExtendingSelection:NO];
    [text insertText:@"{" replacementRange:NSMakeRange(0, 0)];
    choose(@"save");
    check(window_with(@"Save Anyway") != nil, "editor: nor is JSON with a mistake saved");
    [find(window_with(@"Save Anyway").contentView, NSButton.class, @"Cancel") performClick:nil];
    choose(@"revert");
    check(!window.documentEdited, "editor: nothing left to save");
}

/*
 * test_backups — the archives, and that a restore asks first.
 *
 * Inputs:
 *   window — the window
 *   dir    — the snapshots' folder
 */
static void
test_backups(NSWindow *window, NSString *dir)
{
    NSTableView *list = show(window, 2, 1);
    NSWindow *panel;

    check(!menu_item(@"restore").enabled, "backups: nothing selected, nothing to restore");
    [list selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    snapshot(window, dir, @"backups");
    choose(@"restore");
    panel = window_with(@"Restore");
    if (check(panel != nil, "restore: asks first")) {
        NSButton *restore = find(panel.contentView, NSButton.class, @"Restore");
        NSButton *wait = find(panel.contentView, NSButton.class, @"Wait for Claude Code to quit first");

        check(restore.keyEquivalent.length == 0, "restore: Return does not start it");
        check(wait.state == NSControlStateValueOn, "restore: it waits unless told not to");
        snapshot(panel, dir, @"restore");
        [find(panel.contentView, NSButton.class, @"Cancel") performClick:nil];
    }
}

/*
 * check_sign — give the instance a state, and see the menu bar say so.
 *
 * Inputs:
 *   button — the menu bar item's
 *   status — the state, as Claude Code writes it
 *   title  — what the menu bar should show
 */
static void
check_sign(NSButton *button, NSString *status, NSString *title)
{
    NSString *path = claude_path(@"sessions/1.json");
    NSMutableDictionary *entry = [claude_json_object([NSData dataWithContentsOfFile:path]) mutableCopy];

    entry[@"status"] = status;
    [[NSJSONSerialization dataWithJSONObject:entry options:0 error:NULL] writeToFile:path atomically:YES];
    check_wait(^bool { return [button.title isEqualToString:title]; }, read_limit);
    check_str(button.title, title, [@"menu bar: " stringByAppendingString:status]);
}

/*
 * test_menu_bar — the item, what Settings makes of it, and the window hidden
 * into it.
 *
 * Inputs:
 *   window — the window
 */
static void
test_menu_bar(NSWindow *window)
{
    NSStatusBarButton *button = nil;
    NSButton *icon = find(settings_window.shared.window.contentView, NSButton.class, @"Shepherd’s icon");
    NSButton *tokens = find(settings_window.shared.window.contentView, NSButton.class, @"The tokens used today");

    for (NSWindow *each in NSApp.windows) {
        button = button ?: find(each.contentView, NSStatusBarButton.class, nil);
    }
    if (!check(button != nil && icon != nil && tokens != nil, "menu bar: the item, and its choice in Settings")) {
        return;
    }
    check_wait(^bool { return [button.title isEqualToString:@"🟢 24.6k"]; }, read_limit);
    check_str(button.title, @"🟢 24.6k", @"menu bar: the tokens used today");
    [icon performClick:nil];
    check_str(button.title, @"🟢", @"menu bar: the icon, in place of the tokens");
    [tokens performClick:nil];
    check_wait(^bool { return [button.title isEqualToString:@"🟢 24.6k"]; }, read_limit);
    check_str(button.title, @"🟢 24.6k", @"menu bar: the tokens again");

    [settings_window.shared close];
    [window performMiniaturize:nil];
    check_spin(0.3);
    check(!window.visible && !window.miniaturized, "minimize: the window is hidden, not in the Dock");
    check(NSApp.activationPolicy == NSApplicationActivationPolicyAccessory, "minimize: nor is Shepherd");
    check_sign(button, @"waiting", @"⚠️ 24.6k");
    check_sign(button, @"idle", @"🔴 24.6k");
    check_sign(button, @"busy", @"🟢 24.6k");
    [button performClick:nil];
    check_spin(0.3);
    check(window.visible && NSApp.activationPolicy == NSApplicationActivationPolicyRegular,
          "menu bar: a click brings both back");
    [window performClose:nil];
    check_spin(0.3);
    check(!window.visible, "close: hides it too");
    choose(@"show-window");
    check(window.visible, "menu bar: so does Show Shepherd");
}

/*
 * main — build the app on the made-up configuration and run the checks.
 *
 * Inputs:
 *   argv[1] — the snapshots' folder
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        app_delegate *delegate = [[app_delegate alloc] init];
        NSString *dir = argc > 1 ? @(argv[1]) : @".";
        NSWindow *window = nil;

        check_sandbox();
        [NSUserDefaults.standardUserDefaults
            removePersistentDomainForName:NSProcessInfo.processInfo.processName];   /* the test has no bundle */
        make_up();
        [NSApplication sharedApplication].activationPolicy = NSApplicationActivationPolicyAccessory;
        NSApp.delegate = delegate;
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"test" object:nil]];
        check_spin(1.0);
        check([delegate applicationShouldTerminate:NSApp] == NSTerminateNow, "quit: at once when nothing is going on");
        for (NSWindow *each in NSApp.windows) {
            window = [each.title isEqualToString:@SHEPHERD_APP_NAME] ? each : window;
        }
        if (check(window != nil, "window: it is there")) {
            test_chrome(window);
            test_lists(window, dir);
            test_editor(window, dir);
            test_backups(window, dir);
            [settings_window.shared showWindow:nil];
            check_spin(0.3);
            snapshot(settings_window.shared.window, dir, @"settings");
            test_menu_bar(window);
        }
    }
    return check_result();
}
