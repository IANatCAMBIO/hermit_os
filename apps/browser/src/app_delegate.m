/*
 * app_delegate.m — see app_delegate.h.
 */

#import "app_delegate.h"
#import "bookmarks_bar.h"
#import "browser_window.h"
#import "commands.h"
#import "cookie_import.h"
#import "library_window.h"
#import "look.h"
#import "session.h"
#import "settings_window.h"
#import "shared_look.h"
#import "shared_tool_panel.h"

#include "browser_paths.h"
#include "firefox_import.h"
#include "identity.h"

#include <signal.h>

/* The About panel's credits: its quote.                                     */
static NSString *const about_lead =
    @"There is no cloud, it's just someone else's computer...\n— Anonymous";

/* The help page in Contents/Resources (resources/help.html).                */
static NSString *const help_page_name = @"help";
static NSString *const help_page_type = @"html";

/* The size of the app icon in the Dock tile and the About panel.           */
static const CGFloat app_icon_size = 128.0;

@interface browser_app_delegate () <NSUserInterfaceValidations, NSMenuDelegate>
@property (nonatomic, strong) browser_library_window *library;
@property (nonatomic, strong) browser_settings_window *settings;
@property (nonatomic, strong) NSTimer *poll;
@property (nonatomic, strong) browser_session *session;          /* the open tabs on disk, for the next launch */
@property (nonatomic, strong) dispatch_source_t sigterm_source;
@property (nonatomic, strong) NSMutableArray<NSURL *> *pending_urls;    /* asked for before launch finished */
@end

static const shared_command_handler_t *app_commands(size_t *n);

@implementation browser_app_delegate

/* ── Launch ─────────────────────────────────────────────────────────────── */

/*
 * watch_sigterm — turn SIGTERM (make install, logout, `kill`) into a normal
 * quit, so the database is closed.
 */
- (void)
watch_sigterm
{
    signal(SIGTERM, SIG_IGN);
    self.sigterm_source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.sigterm_source, ^{
        [NSApp terminate:nil];
    });
    dispatch_resume(self.sigterm_source);
}

/*
 * applicationWillFinishLaunching: — the menu bar and the command table,
 * before any URL the system hands over arrives.
 *
 * Inputs:
 *   note — unused
 */
- (void)
applicationWillFinishLaunching:(NSNotification *)note
{
    NSImage *icon = browser_app_icon(app_icon_size);
    if (icon != nil) {
        NSApp.applicationIconImage = icon;
    }
    browser_commands_install();
    [self build_menu_bar];
    self.pending_urls = [NSMutableArray array];
}

/*
 * applicationDidFinishLaunching: — open the shared database (never created
 * here: Hermit OS Database Manager owns it), build the context, start the
 * content blocker and the automation socket, reopen the last session's
 * tabs (session.h) or open the first tab, start the poll, which also keeps the
 * session file.
 *
 * Inputs:
 *   note — unused
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    [self watch_sigterm];
    char *err = NULL;
    browser_store *store = browser_store_open(0, &err);
    if (store == NULL) {
        NSString *reason = browser_string(err != NULL ? err : "The database cannot be opened.");
        free(err);
        shared_ui_notice(nil, @"Could not open the database",
                         [NSString stringWithFormat:
                             @"%@\n\nThe database Notes, Tasks and %@ share is created and looked after by "
                             @"Hermit OS Database Manager (hermit_db.app), which lives in the menu bar. "
                             @"Start it once to create the database, then open %@ again.",
                             reason, @BROWSER_APP_NAME, @BROWSER_APP_NAME],
                         ^{ [NSApp terminate:nil]; });
        return;
    }
    self.context = [[browser_context alloc] init_with_store:store];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(filter_updates_found:)
                                               name:browser_adblock_updates_found object:self.context.adblock];
    [self.context.adblock start];
    [self.context.control start];

    char *dir = browser_data_dir();
    if (dir != NULL) {
        char *path = browser_path_join(dir, BROWSER_SESSION_FILE);
        self.session = path != NULL ? [[browser_session alloc] init_with_path:@(path)] : nil;
        free(path);
        free(dir);
    }
    browser_window *restored = [self.session restore_with_context:self.context];
    if (restored != nil) {
        for (NSURL *url in self.pending_urls) {
            [restored open_tab_with_url:url in_front:YES];
        }
    } else {
        browser_window *first = [browser_window open_window_with_context:self.context private:NO];
        if (self.pending_urls.count > 0) {
            [first load_url:self.pending_urls.firstObject];
            for (NSUInteger i = 1; i < self.pending_urls.count; i++) {
                [first open_tab_with_url:self.pending_urls[i] in_front:NO];
            }
        } else {
            [first show_start_page];
        }
    }
    [self.pending_urls removeAllObjects];
    [NSApp activate];

    __weak browser_app_delegate *weak_self = self;
    self.poll = [NSTimer scheduledTimerWithTimeInterval:browser_look_poll_s repeats:YES block:^(NSTimer *timer) {
        [weak_self check_outside];
        [weak_self.session save_if_changed];
    }];
    self.poll.tolerance = browser_look_poll_s / 2;
    NSLog(@"[launch] database %s", shared_db_file(browser_store_db(store)));
}

/*
 * check_outside — did another app change Browser's rows?  Then every
 * window is told.
 */
- (void)
check_outside
{
    if (self.context != nil && browser_store_changed(self.context.store)) {
        browser_store_touched();
    }
}

/*
 * applicationDidBecomeActive: — back from another app: look for changes now.
 *
 * Inputs:
 *   note — unused
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    [self check_outside];
}

/*
 * application:openURLs: — the system hands over web addresses (Browser is
 * the default browser, or a file was opened): tabs, in the front window.
 *
 * Inputs:
 *   app  — unused
 *   urls — the addresses
 */
- (void)
application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls
{
    if (self.context == nil) {
        [self.pending_urls addObjectsFromArray:urls];
        return;
    }
    browser_window *front = [browser_window front_window];
    for (NSURL *url in urls) {
        if (front == nil) {
            front = [browser_window open_window_with_context:self.context private:NO];
            [front load_url:url];
        } else {
            [front open_tab_with_url:url in_front:YES];
        }
    }
    [NSApp activate];
}

/*
 * applicationShouldHandleReopen:hasVisibleWindows: — the Dock icon was
 * clicked with every window closed: a new one.
 *
 * Inputs:
 *   app     — unused
 *   visible — whether a window is showing
 *
 * Output:
 *   YES.
 */
- (BOOL)
applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible
{
    if (!visible && self.context != nil) {
        [[browser_window open_window_with_context:self.context private:NO] show_start_page];
    }
    return YES;
}

/*
 * applicationSupportsSecureRestorableState: — no restorable state of its
 * own; YES avoids AppKit's launch warning.
 *
 * Inputs:
 *   app — unused
 *
 * Output:
 *   YES.
 */
- (BOOL)
applicationSupportsSecureRestorableState:(NSApplication *)app
{
    return YES;
}

/*
 * applicationWillTerminate: — the one place the app comes down: the open
 * tabs are written for the next launch (session.h), the plugins
 * stop, the automation socket goes, the windows close, the database is
 * closed.
 *
 * Inputs:
 *   note — unused
 */
- (void)
applicationWillTerminate:(NSNotification *)note
{
    [self.poll invalidate];
    self.poll = nil;
    if (self.context == nil) {
        return;
    }
    [self.session finish];
    [self.context.plugins shutdown];
    [self.context.control stop];
    for (browser_window *window in [browser_window all_windows]) {
        [window.window close];
    }
    [self.library.window close];
    [self.settings.window close];
    browser_store_close(self.context.store);
    self.context = nil;
    NSLog(@"[quit] database closed");
}

/* ── Windows ────────────────────────────────────────────────────────────── */

/*
 * open_url:new_tab: — see app_delegate.h.
 */
- (void)
open_url:(NSURL *)url new_tab:(BOOL)new_tab
{
    browser_window *front = [browser_window front_window];
    if (front == nil) {
        front = [browser_window open_window_with_context:self.context private:NO];
        [front load_url:url];
    } else if (new_tab) {
        [front open_tab_with_url:url in_front:YES];
    } else {
        [front load_url:url];
    }
    [NSApp activate];
}

/*
 * library_window — the library, made on first use.
 *
 * Output:
 *   the controller.
 */
- (browser_library_window *)
library_window
{
    if (self.library == nil) {
        self.library = [[browser_library_window alloc] init_with_context:self.context];
    }
    return self.library;
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * run_app_command: — the action of every app-scope command item.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)
run_app_command:(id)sender
{
    size_t n = 0;
    shared_command_run(app_commands(&n), n, self, sender);
}

/*
 * validateUserInterfaceItem: — the app's commands are available once the
 * database is open.
 *
 * Inputs:
 *   item — an item whose target is the delegate
 *
 * Output:
 *   YES to enable.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    if (self.context == nil) {
        return NO;
    }
    size_t n = 0;
    BOOL   handled = NO;
    BOOL   enabled = shared_command_validate(app_commands(&n), n, self, item, &handled);
    return handled ? enabled : YES;
}

/*
 * run_about — About.
 */
static void
run_about(id target, id sender)
{
    shared_ui_show_about(about_lead, browser_app_icon(app_icon_size), @BROWSER_BUILD_DATE_KEY);
}

/*
 * run_settings — Settings.
 */
static void
run_settings(id target, id sender)
{
    browser_app_delegate *self = target;
    if (self.settings == nil) {
        self.settings = [[browser_settings_window alloc] init_with_context:self.context];
    }
    [self.settings show];
}

/*
 * run_help — Help: the bundled page, in a new tab.
 */
static void
run_help(id target, id sender)
{
    NSURL *page = [NSBundle.mainBundle URLForResource:help_page_name withExtension:help_page_type];
    if (page != nil) {
        [(browser_app_delegate *)target open_url:page new_tab:YES];
    }
}

/*
 * run_new_window — New Window.
 */
static void
run_new_window(id target, id sender)
{
    [[browser_window open_window_with_context:((browser_app_delegate *)target).context private:NO] show_start_page];
}

/*
 * run_new_private_window — New Private Window.
 */
static void
run_new_private_window(id target, id sender)
{
    [[browser_window open_window_with_context:((browser_app_delegate *)target).context private:YES] show_start_page];
}

/*
 * run_show_library — Show Library (on the bookmarks).
 */
static void
run_show_library(id target, id sender)
{
    [[(browser_app_delegate *)target library_window] show_page:browser_library_bookmarks];
}

/*
 * run_show_history — Show History.
 */
static void
run_show_history(id target, id sender)
{
    [[(browser_app_delegate *)target library_window] show_page:browser_library_history];
}

/*
 * run_clear_history — Clear History, after asking.
 */
static void
run_clear_history(id target, id sender)
{
    browser_app_delegate *self = target;
    shared_ui_confirm(nil, @"Clear your browsing history?",
                      @"Every visited page is removed from the shared database. Bookmarks stay.", @"Clear", YES,
                      ^(BOOL confirmed) {
        if (confirmed) {
            char *err = NULL;
            if (browser_store_history_clear(self.context.store, 0, &err) != 0) {
                browser_show_error(nil, @"Could not clear the history", err);
            }
            browser_store_touched();
        }
    });
}

/*
 * import_summary — the sentence a finished Firefox import shows.
 *
 * Inputs:
 *   r         — the counts
 *   bookmarks — whether bookmarks were asked for
 *   history   — whether history was
 *   cookies   — how many cookies were set, or -1 when not asked for
 *   addresses — how many addresses were added, or -1
 *
 * Output:
 *   the text.
 */
static NSString *
import_summary(const firefox_import_result *r, BOOL bookmarks, BOOL history, NSInteger cookies, NSInteger addresses)
{
    NSNumberFormatter *fmt = [[NSNumberFormatter alloc] init];
    fmt.numberStyle = NSNumberFormatterDecimalStyle;
    NSString *(^count)(size_t, NSString *) = ^NSString *(size_t n, NSString *noun) {
        return [NSString stringWithFormat:@"%@ %@%@", [fmt stringFromNumber:@(n)], noun, n == 1 ? @"" : @"s"];
    };
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (bookmarks) {
        NSString *part = count(r->bookmarks_added, @"bookmark");
        if (r->bookmarks_skipped > 0) {
            part = [part stringByAppendingFormat:@" (%@ already here or not pages)", [fmt stringFromNumber:@(r->bookmarks_skipped)]];
        }
        [parts addObject:part];
    }
    if (history) {
        [parts addObject:[NSString stringWithFormat:@"%@ with %@", count(r->history_pages, @"history page"),
                                                    count(r->history_visits, @"visit")]];
    }
    if (cookies >= 0) {
        [parts addObject:count((size_t)cookies, @"cookie")];
    }
    if (addresses >= 0) {
        [parts addObject:count((size_t)addresses, @"address")];
    }
    NSString *list = parts.count > 1
        ? [NSString stringWithFormat:@"%@ and %@", [[parts subarrayWithRange:NSMakeRange(0, parts.count - 1)] componentsJoinedByString:@", "], parts.lastObject]
        : parts.firstObject;
    return [NSString stringWithFormat:@"Imported %@.", list];
}

/*
 * run_import_firefox — Import from Firefox…: choose a profile and what to
 * bring over, then import on a background queue with a store of its own
 * (a store belongs to one thread), and report the counts.  Firefox need
 * not be quit: the importer reads a copy of its database.
 */
static void
run_import_firefox(id target, id sender)
{
    firefox_profile *profiles = NULL;
    size_t n = 0;
    char  *err = NULL;
    if (firefox_profiles(NULL, &profiles, &n, &err) != 0) {
        browser_show_error(nil, @"Could not look for Firefox profiles", err);
        return;
    }
    if (n == 0) {
        shared_ui_notice(nil, @"No Firefox profiles found",
                         @"Firefox keeps its bookmarks and history in ~/Library/Application Support/Firefox; "
                         @"there is no profile there with any.", nil);
        return;
    }
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    NSMutableArray<NSString *> *paths  = [NSMutableArray array];
    for (size_t i = 0; i < n; i++) {
        [titles addObject:profiles[i].is_default ? [NSString stringWithFormat:@"%s (default)", profiles[i].name]
                                                 : browser_string(profiles[i].name)];
        [paths addObject:browser_string(profiles[i].path)];
    }
    firefox_profiles_free(profiles, n);

    NSPopUpButton *profile   = browser_popup_button(titles, nil, NULL);
    NSButton      *bookmarks = [NSButton checkboxWithTitle:@"Bookmarks, with their folders" target:nil action:NULL];
    NSButton      *history   = [NSButton checkboxWithTitle:@"History, with visit counts and dates" target:nil action:NULL];
    NSButton      *cookies   = [NSButton checkboxWithTitle:@"Cookies (signed-in sessions)" target:nil action:NULL];
    NSButton      *addresses = [NSButton checkboxWithTitle:@"Saved addresses, for autofill" target:nil action:NULL];
    for (NSButton *box in @[bookmarks, history, cookies, addresses]) {
        box.state       = NSControlStateValueOn;
        box.font        = [NSFont systemFontOfSize:shared_look_ui_font];
        box.controlSize = NSControlSizeSmall;
    }
    NSTextField *note = shared_ui_note(@"Pages already bookmarked here are left alone; history is merged. "
                                       @"Firefox encrypts its saved cards, so those cannot come over. "
                                       @"Firefox can stay open.", browser_look_settings_field_w);
    NSStackView *content = shared_ui_vstack(@[profile, bookmarks, history, cookies, addresses, note], shared_look_settings_row_gap);

    browser_app_delegate *self = target;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:@"Import from Firefox" headline:@"Import from Firefox"
                                                      subtitle:n == 1 ? @"Firefox has one profile." : @"Choose the Firefox profile to import."
                                                        symbol:@"square.and.arrow.down" content:content
                                                       buttons:@[@"Import", @"Cancel"] destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        BOOL want_bookmarks = bookmarks.state == NSControlStateValueOn;
        BOOL want_history   = history.state == NSControlStateValueOn;
        BOOL want_cookies   = cookies.state == NSControlStateValueOn;
        BOOL want_addresses = addresses.state == NSControlStateValueOn;
        if (!want_bookmarks && !want_history && !want_cookies && !want_addresses) {
            return @"Choose something to import.";
        }
        NSString *path = paths[(NSUInteger)MAX(profile.indexOfSelectedItem, 0)];
        /* Addresses go through the main store (autofill's), the rest on a
         * background queue with a store of their own; cookies last, on the
         * main queue, as WebKit's cookie store requires. */
        NSUInteger added_addresses = 0;
        NSString  *address_error   = nil;
        if (want_addresses && ![self.context.autofill import_firefox_addresses:path added:&added_addresses error:&address_error]) {
            return address_error;
        }
        NSInteger addresses_count = want_addresses ? (NSInteger)added_addresses : -1;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            char *why = NULL;
            firefox_import_result result = { 0 };
            int rc = 0;
            if (want_bookmarks || want_history) {
                browser_store *store = browser_store_open(0, &why);
                rc = store != NULL ? firefox_import(store, path.fileSystemRepresentation, want_bookmarks, want_history,
                                                    &result, &why) : -1;
                browser_store_close(store);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                browser_store_touched();
                if (rc != 0) {
                    browser_show_error(nil, @"Could not import from Firefox", why);
                    return;
                }
                if (!want_cookies) {
                    shared_ui_notice(nil, @"Import finished",
                                     import_summary(&result, want_bookmarks, want_history, -1, addresses_count), nil);
                    return;
                }
                browser_import_firefox_cookies(path, ^(NSUInteger added, NSString *error) {
                    if (error != nil) {
                        shared_ui_notice(nil, @"Could not import the cookies", error, nil);
                        return;
                    }
                    shared_ui_notice(nil, @"Import finished",
                                     import_summary(&result, want_bookmarks, want_history, (NSInteger)added, addresses_count), nil);
                });
            });
        });
        return nil;
    }];
    [panel show_over:nil];
}

/*
 * filter_updates_found: — a launch check found newer filter lists and holds
 * them: ask whether to update now.  Update installs them (the merge
 * compiles in the background, the rules in force blocking meanwhile);
 * Later, or closing the panel, forgets them until the next launch's check.
 *
 * Inputs:
 *   note — browser_adblock_updates_found
 */
- (void)
filter_updates_found:(NSNotification *)note
{
    browser_adblock *adblock = self.context.adblock;
    NSArray<browser_filter_list *> *lists = adblock.updates_waiting;
    if (lists.count == 0) {
        return;
    }
    NSArray<NSString *> *titles = [lists valueForKey:@"title"];
    NSString *named = titles.count == 1 ? titles[0]
                    : [NSString stringWithFormat:@"%@ and %@",
                          [[titles subarrayWithRange:NSMakeRange(0, titles.count - 1)] componentsJoinedByString:@", "],
                          titles.lastObject];
    NSString *message = [NSString stringWithFormat:
        @"%@ %@ changed since Browser last downloaded %@. Updating recompiles the content blocker in the "
        @"background, which takes about a minute; the current rules keep blocking meanwhile.",
        named, titles.count == 1 ? @"has" : @"have", titles.count == 1 ? @"it" : @"them"];
    [SharedToolPanel show_message:@"Newer filter lists are available" message:message symbol:@"shield.lefthalf.filled"
                          buttons:@[@"Update", @"Later"] destructive:-1 over:NSApp.mainWindow
                          handler:^(NSInteger index) {
        if (index == 0) {
            [adblock install_updates];
        } else {
            [adblock drop_updates];
        }
    }];
}

/*
 * run_update_filters — Update Filter Lists.
 */
static void
run_update_filters(id target, id sender)
{
    [((browser_app_delegate *)target).context.adblock update_now];
}

/*
 * run_reload_plugins — Reload Plugins.
 */
static void
run_reload_plugins(id target, id sender)
{
    [((browser_app_delegate *)target).context.plugins reload];
}

/*
 * run_open_plugins_folder — Open Plugins Folder.
 */
static void
run_open_plugins_folder(id target, id sender)
{
    NSString *dir = ((browser_app_delegate *)target).context.plugins.directory;
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:dir isDirectory:YES]];
}

/*
 * run_toggle_bookmarks_bar — View ▸ Show/Hide Bookmarks Bar: the setting
 * flips and every window follows.
 */
static void
run_toggle_bookmarks_bar(id target, id sender)
{
    browser_context *context = ((browser_app_delegate *)target).context;
    context.bookmarks_bar_shown = !context.bookmarks_bar_shown;
}

/*
 * validate_toggle_bookmarks_bar — the item names what a click will do.
 */
static BOOL
validate_toggle_bookmarks_bar(id target, id item, SharedCommandState *state)
{
    browser_context *context = ((browser_app_delegate *)target).context;
    shared_command_state_set(state, context.bookmarks_bar_shown ? @"Hide Bookmarks Bar" : @"Show Bookmarks Bar", nil, NO);
    return context != nil;
}

/*
 * run_open_url — a bookmark or history item, from a menu: its URL is the
 * parameter.  It opens in the current tab, or a new one with ⌘ held.
 */
static void
run_open_url(id target, id sender)
{
    id param = shared_command_param(sender);
    NSURL *url = [param isKindOfClass:NSString.class] ? [NSURL URLWithString:param] : nil;
    if (url != nil) {
        [(browser_app_delegate *)target open_url:url new_tab:browser_in_new_tab()];
    }
}

static const shared_command_handler_t handlers[] = {
    { @"about",               run_about,               NULL },
    { @"settings",            run_settings,            NULL },
    { @"help",                run_help,                NULL },
    { @"new-window",          run_new_window,          NULL },
    { @"new-private-window",  run_new_private_window,  NULL },
    { @"show-library",        run_show_library,        NULL },
    { @"show-bookmarks",      run_show_library,        NULL },
    { @"show-history",        run_show_history,        NULL },
    { @"clear-history",       run_clear_history,       NULL },
    { @"import-firefox",      run_import_firefox,      NULL },
    { @"update-filters",      run_update_filters,      NULL },
    { @"reload-plugins",      run_reload_plugins,      NULL },
    { @"open-plugins-folder", run_open_plugins_folder, NULL },
    { @"open-url",            run_open_url,            NULL },
    { @"toggle-bookmarks-bar", run_toggle_bookmarks_bar, validate_toggle_bookmarks_bar },
};

/*
 * app_commands — the handler table.
 *
 * Inputs:
 *   n — receives how many
 *
 * Output:
 *   the table.
 */
static const shared_command_handler_t *
app_commands(size_t *n)
{
    *n = sizeof handlers / sizeof handlers[0];
    return handlers;
}

/* ── Menu bar ───────────────────────────────────────────────────────────── */

/* Shorthand for the standard items' modifier masks, as in commands.m.      */
enum {
    cmd       = NSEventModifierFlagCommand,
    cmd_shift = NSEventModifierFlagCommand | NSEventModifierFlagShift,
    cmd_ctrl  = NSEventModifierFlagCommand | NSEventModifierFlagControl,
    cmd_opt   = NSEventModifierFlagCommand | NSEventModifierFlagOption,
};

/*
 * standard_item — a menu item for one of AppKit's own actions, sent down
 * the responder chain.
 *
 * Inputs:
 *   title  — the title
 *   action — AppKit's selector
 *   key    — key equivalent, @"" for none
 *   mods   — the full modifier mask
 *
 * Output:
 *   a new item with a nil target.
 */
static NSMenuItem *
standard_item(NSString *title, SEL action, NSString *key, NSEventModifierFlags mods)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = mods;
    return item;
}

/*
 * add_menu — append a titled menu to the menu bar.
 *
 * Inputs:
 *   bar   — the menu bar
 *   title — the menu's title
 *
 * Output:
 *   the new, empty menu.
 */
static NSMenu *
add_menu(NSMenu *bar, NSString *title)
{
    NSMenuItem *holder = [[NSMenuItem alloc] init];
    NSMenu *menu       = [[NSMenu alloc] initWithTitle:title];
    holder.submenu = menu;
    [bar addItem:holder];
    return menu;
}

/*
 * menuNeedsUpdate: — the Bookmarks or History menu is opening: list what
 * the database has now, below its fixed items.
 *
 * Inputs:
 *   menu — the menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    NSInteger fixed = [menu indexOfItemWithTag:1];
    while (menu.numberOfItems > fixed + 1) {
        [menu removeItemAtIndex:menu.numberOfItems - 1];
    }
    if (self.context == nil) {
        return;
    }
    if ([menu.identifier isEqualToString:@"bookmarks"]) {
        browser_bookmark_list list = { 0 };
        browser_store_bookmarks(self.context.store, NULL, &list, NULL);
        browser_bookmark_menu_fill(menu, &list, 0, self.context.favicons);
        BOOL empty = list.count == 0;
        browser_bookmark_list_free(&list);
        if (empty) {
            NSMenuItem *none = [[NSMenuItem alloc] initWithTitle:@"No Bookmarks" action:NULL keyEquivalent:@""];
            none.enabled = NO;
            [menu addItem:none];
        }
    } else {
        browser_visit_list list = { 0 };
        browser_store_history(self.context.store, NULL, (size_t)browser_look_history_menu, &list, NULL);
        for (size_t i = 0; i < list.count; i++) {
            NSString *title = browser_string(list.items[i].title);
            NSMenuItem *item = shared_command_menu_item(@"open-url", browser_string(list.items[i].url));
            item.title   = title.length > 0 ? title : browser_string(list.items[i].url);
            item.toolTip = browser_string(list.items[i].url);
            [menu addItem:item];
        }
        browser_visit_list_free(&list);
    }
}

/*
 * menuHasKeyEquivalent:forEvent:target:action: — the dynamic items have no
 * shortcuts; saying so stops AppKit filling the menu on every key press.
 *
 * Inputs:
 *   menu, event, target, action — unused
 *
 * Output:
 *   NO.
 */
- (BOOL)
menuHasKeyEquivalent:(NSMenu *)menu forEvent:(NSEvent *)event target:(id *)target action:(SEL *)action
{
    return NO;
}

/*
 * build_menu_bar — the whole menu bar, in code.  Every command in the
 * command table is in one of its menus.
 */
- (void)
build_menu_bar
{
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *(^command)(NSString *) = ^NSMenuItem *(NSString *ident) {
        return shared_command_menu_item(ident, nil);
    };

    /* ── App menu ── */
    NSMenu *app_menu = add_menu(bar, @BROWSER_APP_NAME);
    [app_menu addItem:command(@"about")];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:command(@"settings")];
    [app_menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *services = [[NSMenuItem alloc] initWithTitle:@"Services" action:NULL keyEquivalent:@""];
    services.submenu     = [[NSMenu alloc] initWithTitle:@"Services"];
    NSApp.servicesMenu   = services.submenu;
    [app_menu addItem:services];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:standard_item(@"Hide " @BROWSER_APP_NAME, @selector(hide:), @"h", cmd)];
    [app_menu addItem:standard_item(@"Hide Others", @selector(hideOtherApplications:), @"h", cmd_opt)];
    [app_menu addItem:standard_item(@"Show All", @selector(unhideAllApplications:), @"", cmd)];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:standard_item(@"Quit " @BROWSER_APP_NAME, @selector(terminate:), @"q", cmd)];

    /* ── File ── */
    NSMenu *file_menu = add_menu(bar, @"File");
    [file_menu addItem:command(@"new-tab")];
    [file_menu addItem:command(@"new-window")];
    [file_menu addItem:command(@"new-private-window")];
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:command(@"open-location")];
    [file_menu addItem:command(@"open-file")];
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:command(@"import-firefox")];
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:command(@"close-tab")];
    [file_menu addItem:standard_item(@"Close Window", @selector(performClose:), @"w", cmd_shift)];
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:command(@"save-page")];
    [file_menu addItem:command(@"print")];

    /* ── Edit ── */
    NSMenu *edit_menu = add_menu(bar, @"Edit");
    [edit_menu addItem:standard_item(@"Undo", @selector(undo:), @"z", cmd)];
    [edit_menu addItem:standard_item(@"Redo", @selector(redo:), @"z", cmd_shift)];
    [edit_menu addItem:NSMenuItem.separatorItem];
    [edit_menu addItem:standard_item(@"Cut", @selector(cut:), @"x", cmd)];
    [edit_menu addItem:standard_item(@"Copy", @selector(copy:), @"c", cmd)];
    [edit_menu addItem:standard_item(@"Paste", @selector(paste:), @"v", cmd)];
    [edit_menu addItem:standard_item(@"Delete", @selector(delete:), @"", cmd)];
    [edit_menu addItem:standard_item(@"Select All", @selector(selectAll:), @"a", cmd)];
    [edit_menu addItem:NSMenuItem.separatorItem];
    [edit_menu addItem:command(@"find")];
    [edit_menu addItem:command(@"find-next")];
    [edit_menu addItem:command(@"find-previous")];
    [edit_menu addItem:NSMenuItem.separatorItem];
    [edit_menu addItem:command(@"copy-url")];
    [edit_menu addItem:command(@"delete-item")];
    [edit_menu addItem:NSMenuItem.separatorItem];
    [edit_menu addItem:command(@"fill-address")];
    [edit_menu addItem:command(@"fill-card")];
    [edit_menu addItem:command(@"fill-vault")];

    /* ── View ── */
    NSMenu *view_menu = add_menu(bar, @"View");
    [view_menu addItem:command(@"reload")];
    [view_menu addItem:command(@"stop")];
    [view_menu addItem:NSMenuItem.separatorItem];
    [view_menu addItem:command(@"zoom-in")];
    [view_menu addItem:command(@"zoom-out")];
    [view_menu addItem:command(@"zoom-actual")];
    [view_menu addItem:NSMenuItem.separatorItem];
    [view_menu addItem:command(@"reader-mode")];
    [view_menu addItem:command(@"view-source")];
    [view_menu addItem:NSMenuItem.separatorItem];
    [view_menu addItem:command(@"toggle-bookmarks-bar")];
    [view_menu addItem:standard_item(@"Show Tab Bar", @selector(toggleTabBar:), @"", 0)];
    [view_menu addItem:standard_item(@"Show All Tabs", @selector(toggleTabOverview:), @"\\", cmd_shift)];
    [view_menu addItem:standard_item(@"Enter Full Screen", @selector(toggleFullScreen:), @"f", cmd_ctrl)];

    /* ── History ── the fixed items, then the recent pages (menuNeedsUpdate:). */
    NSMenu *history_menu = add_menu(bar, @"History");
    history_menu.identifier = @"history";
    history_menu.delegate   = self;
    [history_menu addItem:command(@"back")];
    [history_menu addItem:command(@"forward")];
    [history_menu addItem:command(@"home")];
    [history_menu addItem:NSMenuItem.separatorItem];
    [history_menu addItem:command(@"show-history")];
    [history_menu addItem:command(@"clear-history")];
    NSMenuItem *history_mark = NSMenuItem.separatorItem;
    history_mark.tag = 1;
    [history_menu addItem:history_mark];

    /* ── Bookmarks ── */
    NSMenu *bookmarks_menu = add_menu(bar, @"Bookmarks");
    bookmarks_menu.identifier = @"bookmarks";
    bookmarks_menu.delegate   = self;
    [bookmarks_menu addItem:command(@"bookmark-page")];
    [bookmarks_menu addItem:command(@"show-bookmarks")];
    [bookmarks_menu addItem:command(@"edit-item")];
    [bookmarks_menu addItem:command(@"new-folder")];
    NSMenuItem *bookmarks_mark = NSMenuItem.separatorItem;
    bookmarks_mark.tag = 1;
    [bookmarks_menu addItem:bookmarks_mark];

    /* ── Tools ── */
    NSMenu *tools_menu = add_menu(bar, @"Tools");
    [tools_menu addItem:command(@"content-blocker")];
    [tools_menu addItem:command(@"toggle-site-adblock")];
    [tools_menu addItem:command(@"update-filters")];
    [tools_menu addItem:NSMenuItem.separatorItem];
    [tools_menu addItem:command(@"reload-plugins")];
    [tools_menu addItem:command(@"open-plugins-folder")];
    [tools_menu addItem:NSMenuItem.separatorItem];
    [tools_menu addItem:command(@"show-automation")];
    [tools_menu addItem:NSMenuItem.separatorItem];
    [tools_menu addItem:command(@"show-downloads")];

    /* ── Window ── AppKit lists the open windows below these.                */
    NSMenu *window_menu = add_menu(bar, @"Window");
    [window_menu addItem:standard_item(@"Minimize", @selector(performMiniaturize:), @"m", cmd)];
    [window_menu addItem:standard_item(@"Zoom", @selector(performZoom:), @"", cmd)];
    [window_menu addItem:NSMenuItem.separatorItem];
    [window_menu addItem:command(@"show-library")];
    [window_menu addItem:NSMenuItem.separatorItem];
    [window_menu addItem:command(@"next-tab")];
    [window_menu addItem:command(@"previous-tab")];
    [window_menu addItem:command(@"sort-tabs")];
    [window_menu addItem:standard_item(@"Move Tab to New Window", @selector(moveTabToNewWindow:), @"", 0)];
    [window_menu addItem:standard_item(@"Merge All Windows", @selector(mergeAllWindows:), @"", 0)];
    [window_menu addItem:NSMenuItem.separatorItem];
    [window_menu addItem:standard_item(@"Bring All to Front", @selector(arrangeInFront:), @"", cmd)];
    NSApp.windowsMenu = window_menu;

    /* ── Help ── */
    NSMenu *help_menu = add_menu(bar, @"Help");
    [help_menu addItem:command(@"help")];
    NSApp.helpMenu = help_menu;

    NSApp.mainMenu = bar;
}

@end
