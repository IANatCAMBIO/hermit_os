#import "app_delegate.h"
#import "commands.h"
#import "shared_hotkey.h"
#import "shared_menus.h"
#import "editor_window.h"
#import "library_window.h"
#import "settings_window.h"
#import "task_notify.h"
#import "ui_util.h"

#include "cleanup.h"
#include "core_views.h"
#include "db.h"
#import "cal_eventkit.h"
#include "cal_sync.h"
#include "recur.h"
#include "task_config.h"
#include "task_paths.h"
#include "task_worker.h"

#include <glib.h>

/* The About panel's credits: the app's motto (carried from the GTK build),
 * then two links. */
static NSString * const about_motto       = @"Gettin' shit done since 2026!";

/* The help page in Contents/Resources (resources/help.html). */
static NSString * const help_page_name = @"help";
static NSString * const help_page_type = @"html";

/* The Info.plist key the Makefile stamps with the build time (UTC, ISO 8601). */
static NSString * const build_date_key = @"TasksBuildDate";

/* The size of the app icon in the Dock tile and the About panel. */
static const CGFloat app_icon_size = 128.0;

/*
 * quick_task_wanted — whether the Quick Task setting is on.
 *
 * Output: the setting.
 */
static BOOL
quick_task_wanted(void)
{
    return task_config_get_bool(TASK_CFG_QUICK_TASK_HOTKEY);
}

/* Quick Task's system-wide shortcut, ⌃⌥⌘T.  The menu item's copy is in commands.m. */
static const shared_hotkey_t quick_task_hotkey = {
    kVK_ANSI_T, controlKey | optionKey | cmdKey, 'TskQ', quick_task_wanted,
};

@interface TasksAppDelegate () <NSUserInterfaceValidations, NSMenuDelegate>
/* The application context: the open database and the event bus.  Owned;
 * NULL before start_core succeeds and after tear_down. */
@property (nonatomic, assign) TaskApp *app;
/* The one library window.  Owned; nil until the core has started. */
@property (nonatomic, strong) TasksLibraryWindow *library;
/* Delivers SIGTERM on the main queue as a normal quit. */
@end

static const shared_command_handler_t *app_commands(size_t *n);

@implementation TasksAppDelegate

/* ── Launch ──────────────────────────────────────────────────────────── */

/*
 * start_config — bring the config and the registries up.  Called at launch
 * before the database is opened.  The database path is resolved here
 * (shared_db_path: $HERMIT_SHARED_DB, else the pointer file both apps
 * follow, else the per-user default) and returned.
 *
 * Inputs:
 *   out_path — receives the resolved database path (caller must free);
 *              NULL on failure.
 *
 * Output:
 *   nil on success (self.app is set, config is open); otherwise a message
 *   saying what failed.
 */
- (NSString *)
start_config:(char **)out_path
{
    *out_path = NULL;

    if (!task_config_init()) {
        char *dir = task_data_dir();
        NSString *message = [NSString stringWithFormat:
            @"The data folder cannot be used:\n%@", tasks_string(dir)];
        free(dir);
        return message;
    }

    TaskApp *app = task_app_new();
    task_core_views_init();
    task_recur_init(app);
    task_cleanup_init(app);
    task_notify_init(app);
    cal_eventkit_init(app);
    cal_sync_init(app, cal_eventkit_backend());
    self.app = app;

    char *why = NULL;
    *out_path = shared_db_path(&why);
    if (*out_path == NULL) {
        NSString *message = [NSString stringWithFormat:
            @"The shared database cannot be located:\n%@", tasks_string(why)];
        free(why);
        return message;
    }
    return nil;
}

/*
 * applicationDidFinishLaunching: — start the core and build the menu bar,
 * open the shared database, build the library window, then arm the
 * workers.  The workers are armed AFTER the window exists so that a status
 * message posted while arming has somewhere to land.
 *
 * The database is never created here: Hermit OS Database Manager (hermit_db.app,
 * the menu bar app that owns the shared file, its integrity check and its
 * backups) creates it, and Tasks only opens what is there
 * (task_db_open_existing).  A database that is missing or cannot be
 * opened is reported in one notice and the app quits.  If the core cannot
 * start, the reason is shown and the app quits likewise; by then the data
 * directory may have been created, but no existing data has been changed.
 *
 * Inputs:
 *   note — NSApplicationDidFinishLaunchingNotification (unused)
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    NSImage *icon = tasks_app_icon(app_icon_size);
    if (icon) NSApp.applicationIconImage = icon;
    tasks_commands_install();
    [self build_menu_bar];
    shared_ui_quit_on_signals(nil);

    char     *path       = NULL;
    NSString *config_err = [self start_config:&path];
    if (config_err) {
        shared_ui_notice(nil, @"Could not start", config_err, ^{
            [NSApp terminate:nil];
        });
        return;
    }

    GError *err  = NULL;
    self.app->db = task_db_open_existing(path, &err);
    free(path);
    if (self.app->db == NULL) {
        NSString *reason = tasks_string(err != NULL ? err->message
                                                    : "The database cannot be opened.");
        g_clear_error(&err);
        shared_ui_notice(nil, @"Could not open the database",
                         [NSString stringWithFormat:
                             @"%@\n\nThe database Notes and Tasks share is created and looked "
                             @"after by Hermit OS Database Manager (hermit_db.app), which lives in the "
                             @"menu bar. Start it once to create the database, then open Tasks "
                             @"again.", reason],
                         ^{ [NSApp terminate:nil]; });
        return;
    }

    self.library = [[TasksLibraryWindow alloc] init_with_app:self.app];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(library_will_close:)
                                               name:NSWindowWillCloseNotification
                                             object:self.library.window];
    [self.library showWindow:nil];
    [NSApp activate];

    task_worker_arm_all(self.app, shared_db_file(self.app->db->shared));
    task_app_watch_start(self.app);
    [self start_hotkey];

    gint n_tasks = 0, n_tags = 0;
    task_db_totals(self.app->db, &n_tasks, &n_tags);
    NSLog(@"[launch] config %@, database %@: %d tasks with %d tags",
          tasks_string(task_config_path()), tasks_string(shared_db_file(self.app->db->shared)),
          n_tasks, n_tags);
    if (task_config_problem() != NULL) {
        shared_ui_notice(nil, @"Settings could not be read", tasks_string(task_config_problem()), nil);
    }
}

/*
 * start_hotkey — arm Quick Task's system-wide shortcut (shared_hotkey.h), which
 * runs Quick Task in the library window from any app.  A shortcut another
 * app already holds is reported in the status bar.
 */
- (void)
start_hotkey
{
    __weak TasksAppDelegate *ws = self;
    BOOL ok = shared_hotkey_start(&quick_task_hotkey, ^{
        [ws.library perform_command:@"quick-task" param:nil];
    });
    if (!ok) {
        task_app_status(self.app, "The Quick Task shortcut is in use by another app");
    }
}

/*
 * applicationDidBecomeActive: — the user has come back to the app, perhaps
 * from Notes: look for outside changes now rather than at the next tick of
 * the watch.
 *
 * Inputs:
 *   note — NSApplicationDidBecomeActiveNotification (unused)
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    if (self.library != nil) task_app_check_outside(self.app);
}

/*
 * applicationSupportsSecureRestorableState: — the app keeps no restorable
 * state of its own (window sizes are in the config); answering YES is what
 * AppKit asks of every app and avoids its launch warning.
 *
 * Inputs:
 *   app — NSApplication (unused)
 *
 * Output: YES.
 */
- (BOOL)
applicationSupportsSecureRestorableState:(NSApplication *)app
{
    return YES;
}

/* ── Quit ────────────────────────────────────────────────────────────── */

/*
 * library_will_close: — the library window is closing, which ends the app.
 * The quit is queued for the next run-loop pass rather than made from
 * inside the notification, so the window finishes closing (and shutting
 * itself down, which closes every editor) before the app comes down.
 *
 * Inputs:
 *   note — NSWindowWillCloseNotification for the library window (unused)
 */
- (void)
library_will_close:(NSNotification *)note
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp terminate:nil];
    });
}

/*
 * applicationShouldTerminate: — not while a task editor holds an edit that
 * could not be saved; its window then asks.
 *
 * Inputs:
 *   app — NSApplication (unused)
 *
 * Output: NSTerminateNow, or NSTerminateCancel while there is one.
 */
- (NSApplicationTerminateReply)
applicationShouldTerminate:(NSApplication *)app
{
    return tasks_editor_save_all() ? NSTerminateNow : NSTerminateCancel;
}

/*
 * applicationWillTerminate: — the one place the app comes down, whichever
 * way it was asked to quit (the menu, the Dock, the window closing,
 * SIGTERM).  In order: the library window shuts down (flushing every
 * editor's pending save while the database is still open), the workers'
 * timers are cancelled, the database is closed, the config is freed.
 *
 * Inputs:
 *   note — NSApplicationWillTerminateNotification (unused)
 */
- (void)
applicationWillTerminate:(NSNotification *)note
{
    if (self.app == NULL) return;

    [NSNotificationCenter.defaultCenter removeObserver:self];
    shared_hotkey_stop();
    task_app_watch_stop(self.app);
    [self.library shut_down];
    self.library = nil;
    task_worker_disarm_all();
    cal_sync_shut_down();
    cal_eventkit_shut_down();
    task_app_free(self.app);
    self.app = NULL;
    task_config_close();
    NSLog(@"[quit] database closed");
}

/* ── Commands ────────────────────────────────────────────────────────── */

/*
 * run_app_command: — the action of every command item (commands.h: all of
 * them are app scope).  The app's own commands are carried out here; every
 * other command goes to the library window, whichever window is key.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)
run_app_command:(id)sender
{
    size_t n = 0;
    const shared_command_handler_t *table = app_commands(&n);
    if (!shared_command_run(table, n, self, sender)) [self.library run_command:sender];
}

/*
 * validateUserInterfaceItem: — enables the command items.  The app's own
 * commands are available whenever the core is up; the rest are the
 * library window's to answer.  Items with other actions (Quit, Close, the
 * Edit menu) are validated by AppKit and never reach here.
 *
 * Inputs:
 *   item — an item whose target is the delegate
 *
 * Output:
 *   YES to enable the item.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (self.app == NULL) return NO;
    size_t n = 0;
    BOOL   handled = NO;
    BOOL   enabled = shared_command_validate(app_commands(&n), n, self, item, &handled);
    if (handled) return enabled;
    return self.library != nil && [self.library validateUserInterfaceItem:item];
}

/*
 * show_about — the standard About panel.  Its version line reads
 * "Version <VERSION> (built <date>)": the version comes from Info.plist and
 * the date from its TasksBuildDate key, both written by the Makefile.  The
 * icon is passed explicitly so the panel does not put it on the grey
 * backdrop macOS 26 gives a non-squircle bundle icon.
 */
- (void)
show_about
{
    shared_ui_show_about(about_motto, tasks_app_icon(app_icon_size), build_date_key);
}

/*
 * show_help — Help > Tasks Help: open the bundled help page in the
 * user's browser.  (A Help Book would need an indexed help bundle; one
 * page does not earn that.)
 */
- (void)
show_help
{
    NSURL *page = [NSBundle.mainBundle URLForResource:help_page_name withExtension:help_page_type];

    if (page) [NSWorkspace.sharedWorkspace openURL:page];
}

/* ── Menu bar ────────────────────────────────────────────────────────── */

/*
 * destinations_item: — an "Add Tag" item for the main menu: its submenu is
 * left empty here and filled each time it opens (menuNeedsUpdate:), so it
 * always lists the tags there are now.  The submenu carries the
 * command's identifier, which is how menuNeedsUpdate: knows what to fill
 * it with.
 *
 * Inputs:
 *   ident — "add-tag"
 *
 * Output:
 *   new NSMenuItem holding the submenu.
 */
- (NSMenuItem *)
destinations_item:(NSString *)ident
{
    const shared_command_t *command = shared_command_find(ident);
    NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:command->title
                                                    action:NULL
                                             keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:command->title];

    menu.identifier = ident;
    menu.delegate   = self;
    holder.submenu  = menu;
    return holder;
}

/*
 * menuNeedsUpdate: — the "Add Tag" submenu is about to open: have the library
 * window fill it with the current destinations.
 *
 * Inputs:
 *   menu — a submenu made by destinations_item:
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    if (shared_command_find(menu.identifier)) {
        [self.library fill_menu:menu with_destinations_of:menu.identifier];
    }
}

/*
 * menuHasKeyEquivalent:forEvent:target:action: — AppKit asks whether a
 * "Add Tag" submenu claims a key press.  Its items have no shortcuts, and
 * saying so here stops AppKit filling the submenu (a database query) on
 * every key press just to look.
 *
 * Inputs:
 *   menu   — a submenu made by destinations_item: (unused)
 *   event  — the key press (unused)
 *   target — would receive the claiming item's target (unused)
 *   action — would receive the claiming item's action (unused)
 *
 * Output: NO.
 */
- (BOOL)
menuHasKeyEquivalent:(NSMenu *)menu
            forEvent:(NSEvent *)event
              target:(id *)target
              action:(SEL *)action
{
    return NO;
}

/*
 * build_menu_bar — the whole menu bar, in code: the standard App, File,
 * Edit, View, Window and Help menus.  Every command in the command table
 * is in one of them.
 *
 * Command items come from the command table and target the delegate
 * (run_app_command:), so they work whichever window is key.  The Edit menu's items use AppKit's
 * standard selectors with a nil target: a focused text field's editor gets
 * them, which is what makes Cut/Copy/Paste/Undo work in every field.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];

    /* ── App menu ── */
    NSMenu *app_menu = shared_menu_add(bar, @TASKS_APP_NAME);
    shared_command_add_items(app_menu, @[
        @"about", shared_command_rule, @"settings", shared_command_rule,
    ]);
    shared_menu_add_app_items(app_menu, @TASKS_APP_NAME);

    /* ── File menu ── what is created, then the selected task, then the
     * selected tag. */
    NSMenu *file_menu = shared_menu_add(bar, @"File");
    shared_command_add_items(file_menu, @[
        @"new-task", @"quick-task", shared_command_rule, @"task-info", @"delete-task",
        @"clear-completed", shared_command_rule, @"edit-tag", @"add-favorite", @"remove-favorite",
        @"clear-tag", shared_command_rule,
    ]);
    [file_menu addItem:shared_menu_item(@"Close Window", @selector(performClose:), @"w", NSEventModifierFlagCommand)];

    /* ── Edit menu ── the standard items, then what changes the selected
     * tasks.  Both directions of each flag are offered: the selection may
     * hold tasks in either state. */
    NSMenu *edit_menu = shared_menu_add(bar, @"Edit");
    shared_menu_add_edit_items(edit_menu);
    shared_command_add_items(edit_menu, @[shared_command_rule, @"find", shared_command_rule]);
    for (NSString *flag in @[@"mark-done", @"set-priority"]) {
        [edit_menu addItem:tasks_command_flag_item(flag, YES, TASKS_FLAG_ONE)];
        [edit_menu addItem:tasks_command_flag_item(flag, NO, TASKS_FLAG_ONE)];

    }
    [edit_menu addItem:[self destinations_item:@"add-tag"]];

    /* ── View menu ── what the task pane shows, then how the window looks. */
    NSMenu *view_menu = shared_menu_add(bar, @"View");
    shared_command_add_items(view_menu, @[@"toggle-completed", @"toggle-subtasks"]);
    NSMenu *columns = shared_menu_add(view_menu, @"Columns");
    shared_command_add_items(columns, @[
        @"column-done", @"column-tags", @"column-status", @"column-due", @"column-schedule",
        @"column-completed", @"column-created",
    ]);
    shared_command_add_items(view_menu, @[
        shared_command_rule, @"toggle-sidebar", @"toggle-favorites-bar", @"toggle-compact",
        @"toggle-pane", @"toggle-day-planner", shared_command_rule,
    ]);
    shared_menu_add_full_screen(view_menu);

    shared_menu_add_window_menu(bar, nil);

    /* ── Help menu ── AppKit adds the menu-search field above the item. */
    NSMenu *help_menu = shared_menu_add(bar, @"Help");
    shared_command_add_items(help_menu, @[@"help"]);
    NSApp.helpMenu = help_menu;

    NSApp.mainMenu = bar;
}

@end

/* ── The app's own command handlers ──────────────────────────────────── */

/*
 * run_about — About.
 *
 * Inputs:
 *   target — the delegate
 *   sender — the item (unused)
 */
static void
run_about(id target, id sender)
{
    [(TasksAppDelegate *)target show_about];
}

/*
 * run_settings — Settings…
 *
 * Inputs:
 *   target — the delegate
 *   sender — the item (unused)
 */
static void
run_settings(id target, id sender)
{
    tasks_settings_window_open(((TasksAppDelegate *)target).app);
}

/*
 * run_help — the bundled help page.
 *
 * Inputs:
 *   target — the delegate
 *   sender — the item (unused)
 */
static void
run_help(id target, id sender)
{
    [(TasksAppDelegate *)target show_help];
}

/*
 * app_commands — the delegate's handler table.
 *
 * Inputs:
 *   n — receives how many
 *
 * Output: the table (static).
 */
static const shared_command_handler_t *
app_commands(size_t *n)
{
    static const shared_command_handler_t table[] = {
        { @"about",    run_about,    NULL },
        { @"settings", run_settings, NULL },
        { @"help",     run_help,     NULL },
    };
    *n = sizeof table / sizeof table[0];
    return table;
}
