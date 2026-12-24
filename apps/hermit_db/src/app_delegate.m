/*
 * app_delegate.m — the application (see app_delegate.h)
 */

#import "app_delegate.h"
#import "db_window.h"

#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menus.h"
#import "shared_ui.h"

#include "identity.h"
#include "service.h"

/* Every command: the lantern's menu, the menu bar and the window's toolbar
 * are made from this table. */
static const shared_command_t commands[] = {
    { @"show-window", @"Show Database Window", @"", 0, SharedCommandScopeApp, nil, nil },
    { @"check", @"Check Databases Now", @"r", NSEventModifierFlagCommand, SharedCommandScopeApp, @"checkmark.shield",
      @"Check both databases, and read their sizes and SHA-256 again.  No password is needed for Vault's: Vault "
       "verifies the contents itself when it unlocks or saves the file." },
    { @"backup", @"Back Up Now", @"b", NSEventModifierFlagCommand, SharedCommandScopeApp, @"externaldrive.badge.plus",
      @"Back up both databases now, whatever the schedule" },
    { @"restore", @"Restore from Backup…", @"", 0, SharedCommandScopeApp, @"clock.arrow.circlepath",
      @"Put back a backup you choose: the shared data, the Vault database or the apps’ files.  What it replaces is "
       "kept." },
    { @"settings", @"Settings…", @",", NSEventModifierFlagCommand, SharedCommandScopeApp, @"gearshape",
      @"The backups’ schedule and folder, and starting at login" },
    { @"about", @"About " @CDB_APP_NAME, @"", 0, SharedCommandScopeApp, nil, nil },
};

/* The About panel's credits. */
static NSString * const about_motto = @"The database your apps share, and Vault's, looked after.";

/* The menu bar item's artwork: the lantern, at the menu bar's icon size. */
static const CGFloat item_icon_size = 18.0;

@interface cdb_app_delegate () <NSUserInterfaceValidations>
@property (nonatomic, strong) NSStatusItem *status_item;
@property (nonatomic, strong) NSMenu       *item_menu;       /* on a right or ⌃ click */
@property (nonatomic, strong) cdb_window   *window;
@property (nonatomic, strong) cdb_settings_window *settings;  /* nil until first shown */
@property (nonatomic, assign) cdb_service  *service;         /* owned; NULL before start */
@property (nonatomic, copy)   NSString     *vault_to_manage; /* a file Vault handed over, until it is taken on */
- (void)take_on_vault;
@end

/* ── The service's hooks ────────────────────────────────────────────────── */

/*
 * hook_state_changed — a fact the windows show moved: repaint those that are
 * up. One that is hidden is read afresh when it is shown.
 *
 * Inputs:
 *   service — the service (unused)
 *   ctx     — the delegate
 */
static void
hook_state_changed(cdb_service *service, void *ctx)
{
    cdb_app_delegate *d = (__bridge cdb_app_delegate *)ctx;
    if (d.window.window.isVisible || d.window.window.isMiniaturized) {
        [d.window refresh];
    }
    if (d.settings.window.isVisible) {
        [d.settings refresh];
    }
    if (d.vault_to_manage != nil) {
        /* Not from here: the service is still telling what just ended. */
        dispatch_async(dispatch_get_main_queue(), ^{ [d take_on_vault]; });
    }
}

/*
 * hook_problem — something the user must see (the integrity check found
 * damage): a tool panel, over the window when it is up.
 *
 * Inputs:
 *   service — the service (unused)
 *   title   — the headline
 *   message — the detail
 *   ctx     — the delegate
 */
static void
hook_problem(cdb_service *service, const char *title, const char *message, void *ctx)
{
    cdb_app_delegate *d = (__bridge cdb_app_delegate *)ctx;
    [NSApp activate];
    shared_ui_notice(d.window.window.isVisible ? d.window.window : nil, @(title), @(message), nil);
}

@implementation cdb_app_delegate

/* ── Launch ──────────────────────────────────────────────────────────────── */

/*
 * applicationDidFinishLaunching: — the menu bar, the signals, the service
 * (which adopts or creates the database), then the menu bar item.  A
 * service that cannot start is reported in a tool panel and the app quits:
 * there is deliberately no fallback to another location.
 *
 * Inputs:
 *   n — NSApplicationDidFinishLaunchingNotification (unused)
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)n
{
    shared_commands_install(commands, sizeof(commands) / sizeof(commands[0]));
    [self build_menu_bar];
    shared_ui_quit_on_signals(nil);

    cdb_service_hooks hooks = {
        .state_changed = hook_state_changed,
        .problem       = hook_problem,
        .ctx           = (__bridge void *)self,
    };
    char         *why  = NULL;       /* why the service did not start       */
    cdb_open_kind kind = cdb_open_adopted;
    self.service = cdb_service_start(&hooks, &kind, &why);
    if (self.service == NULL) {
        [NSApp activate];
        shared_ui_notice(nil, @"Could not start " @CDB_APP_NAME, why != NULL ? @(why) : @"Unknown error.",
                         ^{ [NSApp terminate:nil]; });
        free(why);
        return;
    }
    NSLog(@"[launch] %s %s", kind == cdb_open_created ? "created" : "adopted", cdb_service_path(self.service, cdb_shared));

    [self build_status_item];
    self.window = [[cdb_window alloc] init_with_service:self.service];
    [self take_on_vault];
}

/* ── A file from Vault ───────────────────────────────────────────────────── */

/*
 * application:openURLs: — Vault hands over a database the user has just
 * created and wants looked after (apps/vault, manager_offer.m).  At launch
 * this comes before applicationDidFinishLaunching:.
 *
 * Inputs:
 *   app  — NSApplication (unused)
 *   urls — the file; of several, the last one
 */
- (void)
application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls
{
    if (urls.lastObject.isFileURL) {
        self.vault_to_manage = urls.lastObject.path;
        [self take_on_vault];
    }
}

/*
 * take_on_vault — make the file handed over the Vault database, as choosing
 * it in Settings does.  While the service has not started, or is busy with
 * the present one, the file waits: hook_state_changed calls again.
 */
- (void)
take_on_vault
{
    NSString *path = self.vault_to_manage;
    if (path == nil || self.service == NULL || cdb_service_db(self.service) == NULL ||
        cdb_service_busy(self.service, cdb_vault)) {
        return;
    }
    self.vault_to_manage = nil;
    cdb_service_set_vault(self.service, path.fileSystemRepresentation);
}

/*
 * build_status_item — the lantern in the menu bar.  A left click toggles the
 * window; a right or ⌃ click opens the menu.
 */
- (void)
build_status_item
{
    self.status_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSStatusBarButton *button = self.status_item.button;
    button.image  = shared_ui_app_icon(@CDB_MENU_BAR_ICON, item_icon_size);
    button.target = self;
    button.action = @selector(item_clicked:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    button.toolTip = @CDB_APP_NAME;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@CDB_APP_NAME];
    shared_command_add_items(menu, @[@"show-window", @"check", @"backup", @"restore", shared_command_rule,
                                     @"settings", shared_command_rule, @"about", shared_command_rule]);
    [menu addItemWithTitle:@"Quit " @CDB_APP_NAME action:@selector(terminate:) keyEquivalent:@"q"];
    self.item_menu = menu;
}

/*
 * build_menu_bar — a menu bar for the window's sake: an app without one
 * has no ⌘Q, no ⌘W and no Edit shortcuts in its text fields.  It is never
 * seen (LSUIElement).
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@""];

    NSMenu *app_menu = shared_menu_add(bar, @CDB_APP_NAME);
    shared_command_add_items(app_menu, @[@"about", shared_command_rule, @"settings", shared_command_rule]);
    shared_menu_add_app_items(app_menu, @CDB_APP_NAME);
    shared_command_add_items(shared_menu_add(bar, @"Database"), @[@"check", @"backup", @"restore"]);

    shared_menu_add_edit_items(shared_menu_add(bar, @"Edit"));
    shared_menu_add_window_menu(bar, @[
        shared_menu_item(@"Close", @selector(performClose:), @"w", NSEventModifierFlagCommand),
    ]);

    NSApp.mainMenu = bar;
}

/* ── The item ────────────────────────────────────────────────────────────── */

/*
 * item_clicked: — the menu bar item: a right or ⌃ click pops the menu, a
 * left click hides the window when it is on screen in this Space, even
 * behind another app's, and otherwise shows it in front, under the item.
 *
 * Inputs:
 *   sender — the item's button
 */
- (void)
item_clicked:(id)sender
{
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        /* The item shows its menu itself when it has one: lend it the
         * menu for this click, so a plain click still reaches here.       */
        self.status_item.menu = self.item_menu;
        [self.status_item.button performClick:nil];
        self.status_item.menu = nil;
        return;
    }
    NSWindow *win = self.window.window;
    if (win.isVisible && win.isOnActiveSpace) {
        [self.window close];         /* as its close button: the scan stops too */
    } else {
        [self.window show_below:self.status_item.button];
    }
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * run_show_window — Show Database Window.
 *
 * Inputs (as each of these):
 *   target — the delegate
 *   sender — the item
 */
static void
run_show_window(id target, id sender)
{
    cdb_app_delegate *d = target;
    [d.window show_below:d.status_item.button];
}

/*
 * run_check — Check Databases Now: both, the verdicts in the window (and a
 * tool panel when one is bad).
 */
static void
run_check(id target, id sender)
{
    cdb_app_delegate *d = target;
    cdb_service_check_now(d.service, cdb_shared);
    cdb_service_check_now(d.service, cdb_vault);
}

/*
 * run_backup — Back Up Now: both; the window says when they land.
 */
static void
run_backup(id target, id sender)
{
    cdb_app_delegate *d = target;
    cdb_service_backup_now(d.service);
    [d.window refresh];
}

/*
 * run_restore — Restore from Backup…: over the window, brought up first if
 * it is not.
 */
static void
run_restore(id target, id sender)
{
    cdb_app_delegate *d = target;
    if (!d.window.window.isVisible) {
        run_show_window(d, sender);
    }
    [d.window restore_from_backup:sender];
}

/*
 * run_settings — Settings….
 */
static void
run_settings(id target, id sender)
{
    cdb_app_delegate *d = target;
    if (d.settings == nil) {
        d.settings = [[cdb_settings_window alloc] init_with_service:d.service];
    }
    [NSApp activate];
    [d.settings refresh];
    [d.settings showWindow:nil];
}

/*
 * run_about — the standard About panel, as the other apps show it.
 */
static void
run_about(id target, id sender)
{
    [NSApp activate];
    shared_ui_show_about(about_motto, nil);
}

/*
 * may_check — while the shared database is open (it is closed during its
 * restore) and neither is being checked.
 *
 * Inputs (as each of these):
 *   target — the delegate
 *   item   — the item
 *   state  — its look, left as it is
 *
 * Output: YES when the command can run.
 */
static BOOL
may_check(id target, id item, SharedCommandState *state)
{
    cdb_service *s = ((cdb_app_delegate *)target).service;
    return s != NULL && cdb_service_db(s) != NULL &&
           !cdb_service_checking(s, cdb_shared) &&
           !cdb_service_checking(s, cdb_vault);
}

/*
 * may_back_up — while the shared database is open and no backup is running.
 */
static BOOL
may_back_up(id target, id item, SharedCommandState *state)
{
    cdb_service *s = ((cdb_app_delegate *)target).service;
    return s != NULL && cdb_service_db(s) != NULL && !cdb_service_backing_up(s, cdb_shared) &&
           !cdb_service_backing_up(s, cdb_vault);
}

/*
 * may_restore — while the shared database is open and nothing is reading or
 * replacing either file.
 */
static BOOL
may_restore(id target, id item, SharedCommandState *state)
{
    cdb_service *s = ((cdb_app_delegate *)target).service;
    return s != NULL && cdb_service_db(s) != NULL && !cdb_service_busy(s, cdb_shared) &&
           !cdb_service_busy(s, cdb_vault);
}

/*
 * is_running — once the service has started.
 */
static BOOL
is_running(id target, id item, SharedCommandState *state)
{
    return ((cdb_app_delegate *)target).service != NULL;
}

static const shared_command_handler_t handlers[] = {
    { @"show-window", run_show_window, is_running },
    { @"check", run_check, may_check },
    { @"backup", run_backup, may_back_up },
    { @"restore", run_restore, may_restore },
    { @"settings", run_settings, is_running },
    { @"about", run_about, NULL },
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
 * Output: YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── Quit ────────────────────────────────────────────────────────────────── */

/*
 * applicationShouldTerminate: — THE way out (the menu, logout, SIGTERM,
 * SIGINT and SIGHUP all arrive here): the service stops — timers gone,
 * database closed, lock released.
 *
 * Inputs:
 *   sender — NSApplication (unused)
 *
 * Output: NSTerminateNow; NSTerminateCancel while a restore runs, which
 *         must not be cut off between moving the old file aside and
 *         putting the restored one in its place.
 */
- (NSApplicationTerminateReply)
applicationShouldTerminate:(NSApplication *)sender
{
    if (self.service != NULL && (cdb_service_restoring(self.service, cdb_shared) ||
                                 cdb_service_restoring(self.service, cdb_vault))) {
        shared_ui_notice(self.window.window.isVisible ? self.window.window : nil,
                         @"A restore is running",
                         @CDB_APP_NAME @" quits once you ask again after the restore ends.", nil);
        return NSTerminateCancel;
    }
    cdb_service_stop(self.service);
    self.service = NULL;
    NSLog(@"[quit] database closed");
    return NSTerminateNow;
}

/*
 * applicationSupportsSecureRestorableState: — the app keeps no restorable
 * state; answering YES avoids AppKit's launch warning.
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

@end
