/*
 * cleaner_window.m — AppCleaner's window and its two jobs: deleting apps with
 * their files, and clearing up after apps that are gone.
 */
#import "cleaner_window.h"

#import "app_cell.h"
#import "app_inventory.h"
#import "app_prefs.h"
#import "delete_plan.h"
#import "drop_view.h"
#import "orphan_search.h"
#import "review_panel.h"
#import "shared_commands.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"
#import "trash.h"

#include "identity.h"
#include "look.h"
#include "scan.h"

static const NSUInteger inline_names = 6;       /* more apps than this are counted, not named */
static const NSUInteger listed_failures = 8;    /* paths shown in the report of what could not be moved */
static const NSTimeInterval quit_limit = 10.0;  /* an app asked to quit has this long */
static const NSTimeInterval quit_poll  = 0.25;

static NSString *const app_management_url =
    @"x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles";

@interface cleaner_window () <NSWindowDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate,
                              NSMenuDelegate>
@property (nonatomic, assign, readwrite) BOOL deleting;
@end

@implementation cleaner_window {
    drop_view *_dropzone;
    NSScrollView *_list_scroll;
    SharedTable *_table;
    NSArray<app_item *> *_items;
    NSSize _list_size;        /* the list's content size while the dropzone is shown */
    BOOL _list_mode;
    BOOL _busy;               /* from the start of a scan to the end of the deletion it leads to */
    NSUInteger _generation;   /* of the app list; an older read is dropped */
}

/*
 * init — see cleaner_window.h.
 */
- (instancetype)
init
{
    NSRect bounds = NSMakeRect(0, 0, look_dropzone_side, look_dropzone_side);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:bounds
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"appcleaner"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = toolbar;
    window.title = @CLEANER_APP_NAME;
    window.releasedWhenClosed = NO;
    window.delegate = self;
    window.contentView = [[NSView alloc] initWithFrame:bounds];

    __weak cleaner_window *weak_self = self;

    _dropzone = [[drop_view alloc] initWithFrame:bounds];
    _dropzone.enabled = YES;
    _dropzone.on_drop = ^(NSArray<NSString *> *paths) {
        [weak_self delete_paths:paths];
    };
    _list_size = NSMakeSize(look_list_w, look_list_h);
    [self build_list:bounds];
    for (NSView *view in @[ _dropzone, _list_scroll ]) {
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [window.contentView addSubview:view];
    }
    [self show_list:[NSUserDefaults.standardUserDefaults boolForKey:pref_list_mode]];
    [window center];
    return self;
}

/*
 * build_list: — the table of apps.
 *
 * Inputs:
 *   frame — its first frame
 */
- (void)
build_list:(NSRect)frame
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"app"];

    column.resizingMask = NSTableColumnAutoresizingMask;
    _table = [[SharedTable alloc] initWithFrame:frame];
    [_table addTableColumn:column];
    _table.headerView = nil;
    _table.rowHeight = look_row_h;
    _table.style = NSTableViewStyleFullWidth;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _table.allowsMultipleSelection = YES;
    _table.menu = [[NSMenu alloc] init];
    _table.menu.delegate = self;
    _table.dataSource = self;
    _table.delegate = self;

    _list_scroll = [[NSScrollView alloc] initWithFrame:frame];
    _list_scroll.hasVerticalScroller = YES;
    _list_scroll.documentView = _table;
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * run_scan — Scan for Orphan Files….
 */
static void
run_scan(id target, id sender)
{
    [(cleaner_window *)target scan_orphans];
}

/*
 * run_delete — Delete App…: the selected rows.
 */
static void
run_delete(id target, id sender)
{
    [(cleaner_window *)target delete_selected];
}

/*
 * run_toggle_list — the list or the dropzone.
 */
static void
run_toggle_list(id target, id sender)
{
    cleaner_window *window = target;

    [window show_list:!window->_list_mode];
}

/*
 * may_scan — not while something is being scanned or deleted.
 */
static BOOL
may_scan(id target, id item, SharedCommandState *state)
{
    return !((cleaner_window *)target)->_busy;
}

/*
 * may_delete — with rows selected, which the title counts.
 */
static BOOL
may_delete(id target, id item, SharedCommandState *state)
{
    cleaner_window *window = target;
    NSInteger count = window->_list_mode ? window->_table.numberOfSelectedRows : 0;

    if (count > 1) {
        shared_command_state_set(state, [NSString stringWithFormat:@"Delete %ld Apps…", (long)count], nil, NO);
    }
    return count > 0 && !window->_busy;
}

/*
 * may_toggle_list — always; the title says what is not shown now.
 */
static BOOL
may_toggle_list(id target, id item, SharedCommandState *state)
{
    if (!((cleaner_window *)target)->_list_mode) {
        shared_command_state_set(state, @"Show List", @"list.bullet", NO);
    }
    return YES;
}

static const shared_command_handler_t handlers[] = {
    { @"scan-orphans", run_scan, may_scan },
    { @"delete-apps", run_delete, may_delete },
    { @"toggle-list", run_toggle_list, may_toggle_list },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_command: — see cleaner_window.h.
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validate_command: — see cleaner_window.h.
 */
- (BOOL)
validate_command:(id)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/*
 * toolbarDefaultItemIdentifiers: — the buttons, the list's toggle at the right.
 *
 * Inputs:
 *   toolbar — the toolbar
 * Output:
 *   the identifiers, the commands' own.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"delete-apps", @"scan-orphans", NSToolbarFlexibleSpaceItemIdentifier, @"toggle-list" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 * Output:
 *   the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's button.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the command's identifier
 *   inserted — whether it goes in the toolbar
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    return shared_command_toolbar_item(ident);
}

/* ── The window ─────────────────────────────────────────────────────────── */

/*
 * windowShouldClose: — closing the window is quitting, which waits for a
 * deletion under way (the delegate's applicationShouldTerminate:).
 *
 * Inputs:
 *   sender — the window
 * Output:
 *   NO: Quit takes the window with it.
 */
- (BOOL)
windowShouldClose:(NSWindow *)sender
{
    [NSApp terminate:nil];
    return NO;
}

/*
 * show_list: — show the list or the dropzone, sizing the window to it with its
 * top-left corner staying put, and remember which.
 *
 * Inputs:
 *   list — YES for the list
 */
- (void)
show_list:(BOOL)list
{
    NSWindow *window = self.window;
    NSRect old_frame = window.frame, frame;
    NSSize dropzone = NSMakeSize(look_dropzone_side, look_dropzone_side);

    if (_list_mode && !list) {
        _list_size = window.contentLayoutRect.size;
    }

    NSSize content = list ? _list_size : dropzone;

    _list_mode = list;
    _dropzone.hidden = list;
    _list_scroll.hidden = !list;
    [NSUserDefaults.standardUserDefaults setBool:list forKey:pref_list_mode];
    if (list) {
        window.styleMask |= NSWindowStyleMaskResizable;
        window.contentMinSize = NSMakeSize(look_list_min_w, look_list_min_h);
        window.contentMaxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    } else {
        window.contentMinSize = dropzone;
        window.contentMaxSize = dropzone;
        window.styleMask &= ~NSWindowStyleMaskResizable;
    }
    frame = [window frameRectForContentRect:NSMakeRect(0, 0, content.width, content.height)];
    frame.origin = NSMakePoint(NSMinX(old_frame), NSMaxY(old_frame) - NSHeight(frame));
    [window setFrame:frame display:YES animate:window.visible];
    [_table sizeLastColumnToFit];
    [window.toolbar validateVisibleItems];
    [self reload_apps];
}

/*
 * reload_apps — see cleaner_window.h. The selection follows the apps, not the
 * row numbers.
 */
- (void)
reload_apps
{
    if (!_list_mode) {
        return;
    }
    NSUInteger generation = ++_generation;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<app_item *> *found = app_items_scan();

        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) {
                return;
            }
            NSArray *before = [self->_items valueForKey:@"path"] ?: @[];

            self->_items = found;
            shared_ui_reload_keeping_selection(self->_table, before, [found valueForKey:@"path"]);
        });
    });
}

/*
 * work: — start or end a job: the title says what is going on, and nothing
 * else can be started meanwhile.
 *
 * Inputs:
 *   doing — what is going on; nil = nothing any more
 */
- (void)
work:(NSString *)doing
{
    _busy = doing != nil;
    _dropzone.enabled = !_busy;
    self.window.title = doing ?: @CLEANER_APP_NAME;
    [self.window.toolbar validateVisibleItems];
}

/* ── Deleting apps ──────────────────────────────────────────────────────── */

/*
 * delete_selected — delete the selected rows' apps.
 */
- (void)
delete_selected
{
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        [paths addObject:self->_items[row].path];
    }];
    [self delete_paths:paths];
}

/*
 * trash_clicked: — a row's trash button: that app alone.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
trash_clicked:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];

    if (row >= 0) {
        [self delete_paths:@[ _items[(NSUInteger)row].path ]];
    }
}

/*
 * delete_paths: — find what the given apps own, in the background, and ask.
 *
 * Inputs:
 *   paths — app bundle paths
 */
- (void)
delete_paths:(NSArray<NSString *> *)paths
{
    int sensitivity = app_prefs_sensitivity();

    if (_busy || paths.count == 0) {
        return;
    }
    [self work:@"Scanning…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<delete_plan *> *plans = [NSMutableArray array];
        NSMutableArray<NSImage *> *icons = [NSMutableArray array];
        int count = 0;
        app_info_t *installed = app_inventory_read(&count);

        for (NSString *path in paths) {
            [plans addObject:plan_build(path, installed, count, sensitivity)];
            [icons addObject:[NSWorkspace.sharedWorkspace iconForFile:path]];
        }
        free(installed);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self review_apps:plans icons:icons sensitivity:sensitivity];
        });
    });
}

/*
 * review_apps:icons:sensitivity: — show what would go, and delete what the
 * user leaves ticked.
 *
 * Inputs:
 *   plans       — one per app
 *   icons       — the apps' icons
 *   sensitivity — the level the plans came from
 */
- (void)
review_apps:(NSArray<delete_plan *> *)plans icons:(NSArray<NSImage *> *)icons sensitivity:(int)sensitivity
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    review_panel *panel = [[review_panel alloc] init_with_plans:plans];

    panel.title = plans.count > 1 ? @"Delete Apps" : @"Delete App";
    panel.question = plans.count <= inline_names
        ? [NSString stringWithFormat:@"Delete %@?", [[plans valueForKey:@"name"] componentsJoinedByString:@", "]]
        : [NSString stringWithFormat:@"Delete these %lu apps?", (unsigned long)plans.count];
    if (sensitivity >= SCAN_SENSITIVITY_ENHANCED) {
        panel.warning = [NSString stringWithFormat:
            @"%@ matching goes by part of a name, and can include unrelated files. Those start unticked: tick only "
             "what is part of this app.", sensitivity == SCAN_SENSITIVITY_DEEP ? @"Deep" : @"Enhanced"];
    }
    panel.icons = icons;
    panel.list_h = look_review_list_h;
    panel.width_key = pref_review_width;
    panel.offers_stub = YES;
    panel.leaves_stub = [defaults boolForKey:pref_leave_stub];

    __weak review_panel *shown = panel;

    [self work:@"Reviewing…"];
    [panel show_over:self.window done:^(BOOL confirmed) {
        BOOL leave_stub = shown.leaves_stub;

        if (!confirmed) {
            [self work:nil];
            return;
        }
        [defaults setBool:leave_stub forKey:pref_leave_stub];
        [self quit_open_apps:plans then:^{
            [self delete_plans:plans leave_stub:leave_stub];
        }];
    }];
}

/*
 * quit_open_apps:then: — an app that is open goes on writing its files, or
 * keeps a database open in the Trash, so it is quit first, if the user agrees.
 *
 * Inputs:
 *   plans — the confirmed plans
 *   next  — called when none of the apps to delete is open; not called when
 *           the user says no or an app will not quit
 */
- (void)
quit_open_apps:(NSArray<delete_plan *> *)plans then:(void (^)(void))next
{
    NSMutableArray<NSRunningApplication *> *open = [NSMutableArray array];

    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        for (delete_plan *plan in plans) {
            if (plan.bundle_path != nil && [plan.entries.firstObject.path isEqualToString:plan.bundle_path] &&
                [app.bundleURL.path isEqualToString:plan.bundle_path]) {
                [open addObject:app];
            }
        }
    }
    if (open.count == 0) {
        next();
        return;
    }
    NSString *names = [[open valueForKey:@"localizedName"] componentsJoinedByString:@", "];

    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Quit %@ first?", names],
                      open.count > 1 ? @"They are open. AppCleaner quits them before deleting them."
                                     : @"It is open. AppCleaner quits it before deleting it.",
                      @"Quit and Delete", NO, ^(BOOL confirmed) {
        if (!confirmed) {
            [self work:nil];
            return;
        }
        for (NSRunningApplication *app in open) {
            [app terminate];
        }
        [self wait_for:open until:[NSDate dateWithTimeIntervalSinceNow:quit_limit] then:next];
    });
}

/*
 * wait_for:until:then: — look now and then whether some apps have quit.
 *
 * Inputs:
 *   apps  — the apps, asked to quit
 *   limit — when to give up, saying which would not
 *   next  — called once all have
 */
- (void)
wait_for:(NSArray<NSRunningApplication *> *)apps until:(NSDate *)limit then:(void (^)(void))next
{
    NSArray<NSRunningApplication *> *left =
        [apps filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"terminated == NO"]];

    if (left.count == 0) {
        next();
        return;
    }
    if (limit.timeIntervalSinceNow <= 0) {
        [self work:nil];
        shared_ui_notice(self.window, [NSString stringWithFormat:@"%@ did not quit",
                                                                 left.firstObject.localizedName],
                         @"Nothing was deleted. It may be asking whether to save something: quit it, then try again.",
                         nil);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(quit_poll * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self wait_for:left until:limit then:next];
    });
}

/* ── Clearing up after apps that are gone ───────────────────────────────── */

/*
 * scan_orphans — search the disk for files no installed app owns, and show
 * them for review.
 */
- (void)
scan_orphans
{
    if (_busy) {
        return;
    }
    [self work:@"Scanning…"];
    orphan_search_run(self.window, app_prefs_sensitivity(),
                      [NSUserDefaults.standardUserDefaults boolForKey:pref_ask_claude], ^(orphan_result *result) {
        if (result.problem == nil) {
            [self review_orphans:result];
            return;
        }
        shared_ui_notice(self.window, result.problem, result.problem_detail, ^{
            [self review_orphans:result];
        });
    });
}

/*
 * review_orphans: — show what a search found, and delete what the user ticks.
 *
 * Inputs:
 *   result — the search's result
 */
- (void)
review_orphans:(orphan_result *)result
{
    NSArray<delete_plan *> *plans = result.plans;
    NSUInteger files = 0;

    if (plans.count == 0) {
        [self work:nil];
        if (plans != nil) {
            shared_ui_notice(self.window, @"No orphan files found",
                             @"Every support file AppCleaner looked at belongs to an application or a command-line "
                              "program that is still installed.", nil);
        }
        return;
    }
    for (delete_plan *plan in plans) {
        files += plan.entries.count;
    }
    review_panel *panel = [[review_panel alloc] init_with_plans:plans];

    panel.title = @"Orphan Files";
    panel.question = [NSString stringWithFormat:@"%lu file%s left behind by %lu app%s no longer installed.%@",
                                                (unsigned long)files, files == 1 ? "" : "s",
                                                (unsigned long)plans.count, plans.count == 1 ? "" : "s",
                                                result.dropped > 0
                                                    ? [NSString stringWithFormat:@"\nClaude ruled out %lu more.",
                                                                                 (unsigned long)result.dropped]
                                                    : @""];
    panel.icons = @[ shared_ui_symbol(@"folder.badge.questionmark", look_review_icon_side) ];
    panel.list_h = look_orphan_list_h;
    panel.width_key = pref_orphan_width;
    [self work:@"Reviewing…"];
    [panel show_over:self.window done:^(BOOL confirmed) {
        if (confirmed) {
            [self delete_plans:plans leave_stub:NO];
        } else {
            [self work:nil];
        }
    }];
}

/* ── The deletion ───────────────────────────────────────────────────────── */

/*
 * delete_plans:leave_stub: — move every entry of the confirmed plans to the
 * Trash. Each item is first moved as the current user, in the background;
 * those that cannot be (owned by root: an app installed by an administrator,
 * its package receipt) are moved together after one administrator password
 * prompt. A stub then takes the place of each app that is gone, if asked for.
 *
 * Inputs:
 *   plans      — confirmed plans, bundle first in each
 *   leave_stub — whether to put a stub where each deleted bundle was
 */
- (void)
delete_plans:(NSArray<delete_plan *> *)plans leave_stub:(BOOL)leave_stub
{
    self.deleting = YES;
    [self work:@"Moving to Trash…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *protected_paths = [NSMutableArray array];

        for (delete_plan *plan in plans) {
            for (plan_entry *entry in plan.entries) {
                if (!trash_path(entry.path)) {
                    [protected_paths addObject:entry.path];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *reason = protected_paths.count > 0 ? trash_as_admin(protected_paths) : nil;

            [self leave_stubs:leave_stub ? plans : @[] unmoved:protected_paths reason:reason];
        });
    });
}

/*
 * leave_stubs:unmoved:reason: — put a stub where each ticked app bundle was,
 * in the background (making its icon runs sips and iconutil), and see what is
 * left. A bundle still in place gets no stub: it would replace a real app.
 *
 * Inputs:
 *   plans   — the plans to leave stubs for; may be empty
 *   unmoved — items that needed an administrator, and may still be there
 *   reason  — why the administrator's move failed, or nil
 */
- (void)
leave_stubs:(NSArray<delete_plan *> *)plans unmoved:(NSArray<NSString *> *)unmoved reason:(NSString *)reason
{
    NSString *icon = [NSBundle.mainBundle pathForResource:@"stub_icon" ofType:@"png"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableArray<NSString *> *left = [NSMutableArray array];
        NSMutableArray<NSString *> *stubless = [NSMutableArray array];

        for (NSString *path in unmoved) {
            if ([fm attributesOfItemAtPath:path error:NULL] != nil) {
                [left addObject:path];
            }
        }
        for (delete_plan *plan in plans) {
            stub_identity_t identity = plan.stub_identity;

            if (plan.bundle_path == nil || ![plan.entries.firstObject.path isEqualToString:plan.bundle_path]) {
                continue;
            }
            if ([fm attributesOfItemAtPath:plan.bundle_path error:NULL] != nil ||
                stub_create(plan.bundle_path.fileSystemRepresentation, &identity, icon.fileSystemRepresentation) != 0) {
                [stubless addObject:plan.bundle_path];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self deleted_but:left stubless:stubless reason:reason];
        });
    });
}

/*
 * deleted_but:stubless:reason: — the deletion is over: say what is still
 * there, and answer a Quit that was waiting.
 *
 * Inputs:
 *   left     — items that could not be moved
 *   stubless — app paths that were to get a stub and did not
 *   reason   — why the administrator's move failed, or nil
 */
- (void)
deleted_but:(NSArray<NSString *> *)left stubless:(NSArray<NSString *> *)stubless reason:(NSString *)reason
{
    self.deleting = NO;
    [self work:nil];
    if (self.quit_when_done) {
        self.quit_when_done = NO;
        [NSApp replyToApplicationShouldTerminate:left.count == 0 && stubless.count == 0];
    }
    [self reload_apps];

    void (^report_stubs)(void) = ^{
        if (stubless.count > 0) {
            shared_ui_notice(self.window, @"Could not leave every stub .app",
                             [[stubless componentsJoinedByString:@"\n"] stringByAppendingString:
                                 @"\n\nEither the app is still there, or AppCleaner may not write to its folder."], nil);
        }
    };

    if (left.count == 0) {
        report_stubs();
        return;
    }
    /* macOS has no way to ask whether App Management is allowed, so it is
     * explained when a move fails. */
    NSArray<NSString *> *shown = [left subarrayWithRange:NSMakeRange(0, MIN(left.count, listed_failures))];
    NSString *message = [NSString stringWithFormat:
        @"%@%@\n\n%@If the items are protected, AppCleaner asks for an administrator password; try again and enter "
         "it. Otherwise macOS may be stopping AppCleaner from changing other apps: open System Settings ▸ Privacy & "
         "Security ▸ App Management and switch AppCleaner on (use + to add it).",
        [shown componentsJoinedByString:@"\n"],
        left.count > shown.count ? [NSString stringWithFormat:@"\nand %lu more",
                                                              (unsigned long)(left.count - shown.count)] : @"",
        reason != nil ? [reason stringByAppendingString:@"\n\n"] : @""];

    [SharedToolPanel show_message:[NSString stringWithFormat:@"Could not move %lu item%s to the Trash",
                                                             (unsigned long)left.count, left.count == 1 ? "" : "s"]
                          message:message symbol:@"exclamationmark.triangle"
                          buttons:@[ @"OK", @"Open App Management" ] destructive:-1 over:self.window
                          handler:^(NSInteger index) {
        if (index == 1) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:app_management_url]];
        }
        report_stubs();
    }];
}

/* ── The list ───────────────────────────────────────────────────────────── */

/*
 * menuNeedsUpdate: — the rows' context menu, built as it opens. A right click
 * on a row that is not selected selects it first, as in Finder.
 *
 * Inputs:
 *   menu — the menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    NSInteger clicked = _table.clickedRow;

    [menu removeAllItems];
    if (clicked < 0) {
        return;
    }
    if (![_table isRowSelected:clicked]) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clicked] byExtendingSelection:NO];
    }
    shared_command_add_items(menu, @[ @"delete-apps" ]);
}

/*
 * numberOfRowsInTableView: — one row per app.
 *
 * Inputs:
 *   table — the table
 * Output:
 *   how many.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)_items.count;
}

/*
 * tableView:viewForTableColumn:row: — an app's row.
 *
 * Inputs:
 *   table  — the table
 *   column — its one column
 *   row    — row index
 * Output:
 *   the row's view.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    app_cell *cell = [table makeViewWithIdentifier:@"app" owner:self];
    app_item *item = _items[(NSUInteger)row];

    if (cell == nil) {
        cell = [[app_cell alloc] init];
        cell.identifier = @"app";
        cell.trash_button.target = self;
        cell.trash_button.action = @selector(trash_clicked:);
    }
    cell.imageView.image = item.icon;
    cell.textField.stringValue = item.name;
    cell.path_field.stringValue = item.path.stringByAbbreviatingWithTildeInPath;
    return cell;
}

/*
 * tableViewSelectionDidChange: — the toolbar's Delete follows the selection.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    [self.window.toolbar validateVisibleItems];
}

@end
