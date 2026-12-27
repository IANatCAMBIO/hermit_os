/*
 * main_window.m — Shepherd's window and what its commands do.
 */
#import "main_window.h"

#import "app_prefs.h"
#import "backup.h"
#import "context_editor.h"
#import "instances.h"
#import "panes.h"
#import "session_history.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_progress.h"
#import "shared_sidebar.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"
#import "terminal.h"

#include "identity.h"
#include "look.h"
#include "processes.h"

/* The lists. */
typedef NS_ENUM(NSInteger, pane_kind) {
    pane_running,
    pane_sessions,
    pane_usage,
    pane_context,
    pane_backups,
    pane_count,
};

/* A row of the sidebar.  A context row shows the files of one kind; a pane of
 * pane_count is a heading. */
typedef struct {
    pane_kind    pane;
    context_kind kind;
    NSString * __unsafe_unretained label;   /* nil: the kind's name */
} side_row;

static const side_row side_rows[] = {
    { pane_running, context_kind_count, @"Running" },
    { pane_sessions, context_kind_count, @"Sessions" },
    { pane_usage, context_kind_count, @"Usage" },
    { pane_backups, context_kind_count, @"Backups" },
    { pane_count, context_kind_count, @"Context" },
    { pane_context, context_kind_count, @"All Files" },
    { pane_context, context_kind_instructions, nil },
    { pane_context, context_kind_memory, nil },
    { pane_context, context_kind_skill, nil },
    { pane_context, context_kind_agent, nil },
    { pane_context, context_kind_plan, nil },
    { pane_context, context_kind_settings, nil },
};
static const NSInteger side_row_count = sizeof(side_rows) / sizeof(side_rows[0]);

static const NSTimeInterval wait_poll = 0.5;    /* between looks at whether Claude Code has closed */
enum { claude_pids_max = 256 };

@interface main_window () <NSWindowDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate,
                           NSSearchFieldDelegate>
@end

@implementation main_window {
    SharedTable *_sidebar;
    NSSplitViewItem *_sidebar_item;
    SharedSplitController *_split;
    NSSplitView *_context_split;
    NSSearchToolbarItem *_search;
    NSTextField *_status;

    dashboard_pane *_running;
    sessions_pane *_sessions;
    usage_pane *_usage;
    BOOL _usage_read;           /* the tokens used have been counted                */
    context_pane *_context;
    backups_pane *_backups;
    context_editor *_editor;
    pane_kind _shown;
    BOOL _context_read;         /* the context files have been looked for            */

    dispatch_queue_t _reader;   /* serial: every reading, and _monitor, is on it     */
    instance_monitor *_monitor;
    NSTimer *_timer;
    BOOL _reading;              /* a read of the instances is under way              */
    NSDate *_instances_at;      /* when that last began                         */
    NSDate *_sessions_read;     /* when the sessions were last read                  */

    NSString *_work;            /* the long work under way: "The restore"; nil for none */
    BOOL _quit_when_done;
}

/*
 * init — see main_window.h.
 */
- (instancetype)
init
{
    NSWindow *window = [[shared_menu_bar_window alloc]
        initWithContentRect:NSMakeRect(0, 0, look_window_w, look_window_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _reader = dispatch_queue_create("io.camb.hermit.shepherd.reader",
                                    dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                            QOS_CLASS_USER_INITIATED, 0));
    _monitor = [[instance_monitor alloc] init];
    window.title = @SHEPHERD_APP_NAME;
    window.minSize = NSMakeSize(look_window_min_w, look_window_min_h);
    window.releasedWhenClosed = NO;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.delegate = self;
    [self build_panes];
    [self build_layout];
    [self build_toolbar];
    [window center];
    window.frameAutosaveName = @"main";
    [_sidebar selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [self read_sessions];
    [self read_backups];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(read_backups) name:backup_dir_changed
                                             object:nil];

    __weak main_window *weak_self = self;

    _timer = [NSTimer timerWithTimeInterval:look_refresh_s repeats:YES block:^(NSTimer *timer) {
        [weak_self tick];
    }];
    /* The common modes: an open menu or a scroll does not stop the clock. */
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self read_instances];
    return self;
}

/*
 * dealloc — stop the clock.
 */
- (void)
dealloc
{
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/* ── Building ───────────────────────────────────────────────────────────── */

/*
 * build_panes — the lists and the editor.
 */
- (void)
build_panes
{
    __weak main_window *weak_self = self;

    _running = [[dashboard_pane alloc] init];
    _sessions = [[sessions_pane alloc] init];
    _usage = [[usage_pane alloc] init];
    _context = [[context_pane alloc] init];
    _backups = [[backups_pane alloc] init];
    _editor = [[context_editor alloc] init];
    for (shared_list_pane *pane in @[ _running, _sessions, _usage, _context, _backups ]) {
        pane.activated = ^{
            [weak_self open_selected];
        };
        pane.selection_changed = ^{
            [weak_self.window.toolbar validateVisibleItems];
        };
    }
    _usage.days_changed = ^{
        [weak_self show_status];
    };
    _backups.activated = ^{
        [weak_self restore_selected];
    };
    _context.activated = ^{
        [weak_self.window makeFirstResponder:nil];
        [weak_self open_selected];
    };
    _context.selection_changed = ^{
        [weak_self show_selected_file];
    };
    _editor.edited_changed = ^{
        [weak_self edited_changed];
    };
}

/*
 * build_layout — the sidebar, the lists on top of each other in the other
 * pane, and the status bar.
 */
- (void)
build_layout
{
    NSView *root = self.window.contentView;
    NSView *host = [[NSView alloc] initWithFrame:NSZeroRect];
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    NSViewController *side = [[NSViewController alloc] init];
    CGFloat width = [NSUserDefaults.standardUserDefaults integerForKey:pref_sidebar_width];

    _context_split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    _context_split.dividerStyle = NSSplitViewDividerStyleThin;
    _context_split.translatesAutoresizingMaskIntoConstraints = NO;
    [_context_split addArrangedSubview:_context.view];
    [_context_split addArrangedSubview:_editor.view];
    [_context.view.heightAnchor constraintGreaterThanOrEqualToConstant:look_editor_min_h].active = YES;
    [_editor.view.heightAnchor constraintGreaterThanOrEqualToConstant:look_editor_min_h].active = YES;
    for (NSView *view in @[ _running.view, _sessions.view, _usage.view, _context_split, _backups.view ]) {
        view.hidden = YES;
        [host addSubview:view];
        shared_ui_pin_edges(view, host);
    }

    _sidebar = [[SharedTable alloc] initWithFrame:NSZeroRect];
    _sidebar.dataSource = self;
    _sidebar.delegate = self;
    side.view = shared_sidebar_host(_sidebar);
    _sidebar_item = [NSSplitViewItem sidebarWithViewController:side];
    _sidebar_item.canCollapse = YES;
    _sidebar_item.minimumThickness = shared_look_sidebar_min_w;
    _sidebar_item.holdingPriority = NSLayoutPriorityDefaultLow + 1;
    _split = [[SharedSplitController alloc] init];
    [_split addSplitViewItem:_sidebar_item];
    [_split addSplitViewItem:shared_ui_pane_item(host, look_pane_min_w)];
    _split.width_changed = ^(NSInteger index, NSInteger pane_width) {
        [NSUserDefaults.standardUserDefaults setInteger:pane_width forKey:pref_sidebar_width];
    };

    rule.boxType = NSBoxSeparator;
    for (NSView *view in @[ _split.view, rule, bar ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor].active = YES;
    }
    _status = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentLeft);
    [NSLayoutConstraint activateConstraints:@[
        [_split.view.topAnchor constraintEqualToAnchor:root.topAnchor],
        [rule.topAnchor constraintEqualToAnchor:_split.view.bottomAnchor],
        [rule.heightAnchor constraintEqualToConstant:1],
        [bar.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [bar.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [_status.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:shared_look_status_inset],
        [_status.trailingAnchor constraintLessThanOrEqualToAnchor:bar.trailingAnchor
                                                         constant:-shared_look_status_inset],
    ]];
    [root layoutSubtreeIfNeeded];
    [_split.splitView setPosition:width ofDividerAtIndex:0];
    [_context_split setPosition:NSHeight(_context_split.bounds) * look_list_share ofDividerAtIndex:0];
}

/*
 * build_toolbar — the commands' buttons and the search field.
 */
- (void)
build_toolbar
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"shepherd"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbarStyle = NSWindowToolbarStyleExpanded;
    self.window.toolbar = toolbar;
}

/*
 * toolbarDefaultItemIdentifiers: — the buttons, left to right.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers, the commands' own.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"toggle-sidebar", @"new-session", @"open", @"copy-id", @"reveal", @"save", @"quit-instance", @"trash",
              NSToolbarSpaceItemIdentifier, @"back-up", @"restore", @"clean-up",
              NSToolbarFlexibleSpaceItemIdentifier, @"search" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's
 * button, or the search field.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the identifier
 *   inserted — whether it goes in the toolbar
 *
 * Output: the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    if (![ident isEqualToString:@"search"]) {
        return shared_command_toolbar_item(ident);
    }
    _search = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
    _search.searchField.delegate = self;
    _search.searchField.placeholderString = @"Search";
    [_search.searchField.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
    return _search;
}

/*
 * controlTextDidChange: — the search has been typed in.
 *
 * Inputs:
 *   note — the notification, from the search field
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    [self pane].search = _search.searchField.stringValue;
    [self show_status];
}

/* ── The sidebar ────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — the sidebar's rows.
 *
 * Inputs:
 *   table — the sidebar
 *
 * Output: the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return side_row_count;
}

/*
 * tableView:viewForTableColumn:row: — a row of the sidebar, with its count.
 *
 * Inputs:
 *   table  — the sidebar
 *   column — its column
 *   row    — the row
 *
 * Output: the cell.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    const side_row *entry = &side_rows[row];
    NSNumber *count = nil;

    if (entry->pane == pane_running) {
        count = @(_running.all_rows.count);
    } else if (entry->pane == pane_sessions) {
        count = @(_sessions.all_rows.count);
    } else if (entry->pane == pane_backups) {
        count = @(_backups.all_rows.count);
    } else if (entry->pane == pane_context && _context_read) {
        NSUInteger files = 0;

        for (context_file *file in _context.all_rows) {
            files += entry->kind == context_kind_count || file.kind == entry->kind;
        }
        count = @(files);
    }
    return shared_sidebar_cell(table, entry->label ?: context_kind_text(entry->kind, YES), entry->pane == pane_count,
                               count, NO);
}

/*
 * tableView:shouldSelectRow: — any row but the heading.
 *
 * Inputs:
 *   table — the sidebar
 *   row   — the row
 *
 * Output: YES to allow it.
 */
- (BOOL)
tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row
{
    return side_rows[row].pane != pane_count;
}

/*
 * tableViewSelectionDidChange: — show the list picked.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    NSInteger row = _sidebar.selectedRow;

    if (row < 0) {
        return;
    }
    _shown = side_rows[row].pane;
    if (_shown == pane_context) {
        _context.kind = side_rows[row].kind;
    }
    _running.view.hidden = _shown != pane_running;
    _sessions.view.hidden = _shown != pane_sessions;
    _usage.view.hidden = _shown != pane_usage;
    _context_split.hidden = _shown != pane_context;
    _backups.view.hidden = _shown != pane_backups;
    [self pane].search = _search.searchField.stringValue ?: @"";
    [self show_status];
    [self refresh];
    [self.window.toolbar validateVisibleItems];
}

/*
 * pane — the list shown.
 *
 * Output: the list.
 */
- (shared_list_pane *)
pane
{
    switch (_shown) {
    case pane_sessions:
        return _sessions;
    case pane_usage:
        return _usage;
    case pane_context:
        return _context;
    case pane_backups:
        return _backups;
    default:
        return _running;
    }
}

/*
 * show_counts — bring the sidebar's counts up to date.
 */
- (void)
show_counts
{
    [_sidebar reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)side_row_count)]
                        columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

/*
 * show_status — say in the status bar what the list holds.
 */
- (void)
show_status
{
    shared_list_pane *pane = [self pane];
    NSString *text;

    if (_shown == pane_running) {
        text = [_running summary];
    } else if (_shown == pane_sessions) {
        text = shared_list_count_text(pane.rows.count, @"session");
    } else if (_shown == pane_usage) {
        text = _usage_read ? [_usage summary] : @"Counting the tokens used…";
    } else if (_shown == pane_context) {
        text = _context_read ? shared_list_count_text(pane.rows.count, @"file") : @"Looking for files…";
    } else {
        text = [NSString stringWithFormat:@"%@ in %@", shared_list_count_text(pane.rows.count, @"backup"),
                                          app_prefs_backup_dir().stringByAbbreviatingWithTildeInPath];
    }
    shared_ui_status_show(_status, text, NO);
}

/* ── Reading ────────────────────────────────────────────────────────────── */

/*
 * tick — the clock: read the instances, less often if only the menu bar
 * shows them, and now and then the sessions while the window can be seen.
 */
- (void)
tick
{
    if ((self.window.occlusionState & NSWindowOcclusionStateVisible) == 0) {
        if (-_instances_at.timeIntervalSinceNow >= look_hidden_s) {
            [self read_instances];
        }
        return;
    }
    [self read_instances];
    if (_shown == pane_sessions && -_sessions_read.timeIntervalSinceNow > look_sessions_s) {
        [self read_sessions];
    }
}

/*
 * windowDidChangeOcclusionState: — the window has come into view, or gone
 * out of it: what it shows may be old.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
windowDidChangeOcclusionState:(NSNotification *)note
{
    [self tick];
}

/*
 * show_usage: — see main_window.h.
 */
- (void)
show_usage:(NSArray<usage_day *> *)days
{
    _usage_read = YES;
    [_usage show_rows:days];
    if (_shown == pane_usage) {
        [self show_status];
    }
}

/*
 * refresh — see main_window.h.
 */
- (void)
refresh
{
    [self read_instances];
    if (_shown == pane_sessions) {
        [self read_sessions];
    } else if (_shown == pane_context) {
        [self read_context];
    } else if (_shown == pane_backups) {
        [self read_backups];
    }
}

/*
 * read_instances — read what is running, unless that is being done already.
 */
- (void)
read_instances
{
    if (_reading) {
        return;
    }
    _reading = YES;
    _instances_at = NSDate.date;
    dispatch_async(_reader, ^{
        NSArray<instance_record *> *found = [self->_monitor read];

        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL recount = found.count != self->_running.all_rows.count;

            self->_reading = NO;
            [self->_running show_rows:found];
            self->_sessions.open_ids = [NSSet setWithArray:[found valueForKey:@"session_id"]];
            if (self.instances_read != nil) {
                self.instances_read(found);
            }
            if (recount) {
                [self show_counts];
            }
            if (self->_shown == pane_running) {
                [self show_status];
                [self.window.toolbar validateVisibleItems];
            }
        });
    });
}

/*
 * read_sessions — read the session history.
 */
- (void)
read_sessions
{
    NSArray<session_record *> *known = _sessions.all_rows;

    _sessions_read = NSDate.date;
    dispatch_async(_reader, ^{
        NSArray<session_record *> *found = session_history_read(known);

        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_sessions show_rows:found];
            [self show_counts];
            [self show_status];
        });
    });
}

/*
 * read_context — look for the context files.  Not before that list is first
 * shown: projects in Documents, Downloads or on the Desktop have macOS ask
 * whether Shepherd may look there.
 */
- (void)
read_context
{
    NSArray<NSString *> *folders = [_sessions.all_rows valueForKey:@"folder"];

    dispatch_async(_reader, ^{
        NSArray<context_file *> *found = context_files_read(folders);

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_context_read = YES;
            [self->_context show_rows:found];
            [self show_counts];
            [self show_status];
        });
    });
}

/*
 * read_backups — list the archives.
 */
- (void)
read_backups
{
    NSString *dir = app_prefs_backup_dir();

    dispatch_async(_reader, ^{
        NSArray<backup_archive *> *found = backup_list(dir);

        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_backups show_rows:found];
            [self show_counts];
            [self show_status];
        });
    });
}

/* ── Running instances and sessions ─────────────────────────────────────── */

/*
 * instance_of: — the instance that has a session open.
 *
 * Inputs:
 *   session_id — the session
 *
 * Output: the instance, or nil.
 */
- (instance_record *)
instance_of:(NSString *)session_id
{
    for (instance_record *instance in _running.all_rows) {
        if ([instance.session_id isEqualToString:session_id]) {
            return instance;
        }
    }
    return nil;
}

/*
 * open_selected — the one row selected: bring an instance's terminal to the
 * front, resume a session, open a file.
 */
- (void)
open_selected
{
    id row = [self pane].selected.firstObject;

    if (row == nil) {
        return;
    }
    if (_shown == pane_running) {
        [self show_terminal_of:row];
    } else if (_shown == pane_sessions) {
        [self resume:row];
    } else if (_shown == pane_context) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:((context_file *)row).path]];
    }
}

/*
 * show_terminal_of: — bring the terminal an instance runs in to the front.
 *
 * Inputs:
 *   instance — the instance
 */
- (void)
show_terminal_of:(instance_record *)instance
{
    NSString *problem = nil;

    if (!terminal_show_tty(instance.tty, &problem)) {
        shared_ui_notice(self.window, [NSString stringWithFormat:@"Could not show “%@”", instance.name], problem, nil);
    }
}

/*
 * resume: — open a session in Terminal; one that is open already is shown.
 *
 * Inputs:
 *   session — the session
 */
- (void)
resume:(session_record *)session
{
    instance_record *instance = [self instance_of:session.session_id];
    BOOL is_dir = NO;

    if (instance != nil) {
        [self show_terminal_of:instance];
        return;
    }
    if ([NSFileManager.defaultManager fileExistsAtPath:session.folder isDirectory:&is_dir] && is_dir) {
        [self open_claude_in:session.folder session:session.session_id];
        return;
    }
    shared_ui_confirm(self.window, @"This session's folder is gone",
                      [NSString stringWithFormat:@"It was started in %@. Choose where that project is now, or another "
                                                  "folder, to resume it there.",
                                                 session.folder.length > 0
                                                     ? session.folder.stringByAbbreviatingWithTildeInPath
                                                     : @"a folder that is not known"],
                      @"Choose Folder…", NO, ^(BOOL confirmed) {
        if (confirmed) {
            [self resume_elsewhere:session];
        }
    });
}

/*
 * resume_elsewhere: — resume a session in a folder the user picks.
 *
 * Inputs:
 *   session — the session
 */
- (void)
resume_elsewhere:(session_record *)session
{
    shared_ui_pick_path(SharedPickFolder, @"Choose the folder to resume the session in", @"Resume", nil, nil, nil,
                        ^(NSString *folder) {
        NSError *error = nil;

        if (folder == nil) {
            return;
        }
        if (!session_adopt(session, folder, &error)) {
            shared_ui_notice(self.window, @"Could not move the session", error.localizedDescription, nil);
            return;
        }
        [self open_claude_in:folder session:session.session_id];
        [self read_sessions];
    });
}

/*
 * open_claude_in:session: — open Claude Code in Terminal.
 *
 * Inputs:
 *   folder     — the folder
 *   session_id — the session to resume, or nil for a new one
 */
- (void)
open_claude_in:(NSString *)folder session:(NSString *)session_id
{
    terminal_open_claude(folder, session_id, ^(NSString *problem) {
        if (problem != nil) {
            shared_ui_notice(self.window, @"Could not open Terminal", problem, nil);
        }
    });
}

/*
 * new_session — start Claude Code in a folder the user picks.
 */
- (void)
new_session
{
    shared_ui_pick_path(SharedPickFolder, @"Choose the folder to start Claude Code in", @"Start", nil, nil, nil,
                        ^(NSString *folder) {
        if (folder != nil) {
            [self open_claude_in:folder session:nil];
        }
    });
}

/*
 * quit_instances — ask, then have the instances selected quit.
 */
- (void)
quit_instances
{
    NSArray<instance_record *> *chosen = _running.selected;
    NSUInteger busy = 0;

    for (instance_record *instance in chosen) {
        busy += instance.state != instance_state_idle;
    }
    NSString *title = chosen.count == 1 ? [NSString stringWithFormat:@"Quit “%@”?", chosen[0].name]
                                        : [NSString stringWithFormat:@"Quit %lu instances?",
                                                                     (unsigned long)chosen.count];
    NSString *message = busy == 0 ? @"The session is kept and can be resumed from Sessions."
                                  : @"It is in the middle of something, which will be cut short. The session is kept "
                                     "and can be resumed from Sessions.";

    shared_ui_confirm(self.window, title, message, @"Quit Instance", YES, ^(BOOL confirmed) {
        NSMutableArray<NSString *> *left = [NSMutableArray array];

        if (!confirmed) {
            return;
        }
        for (instance_record *instance in chosen) {
            if (!instance_quit(instance)) {
                [left addObject:instance.name];
            }
        }
        if (left.count > 0) {
            shared_ui_notice(self.window, @"Could not quit every instance",
                             [[left componentsJoinedByString:@", "] stringByAppendingString:
                                 @" had quit already, or belongs to another user."], nil);
        }
        [self read_instances];
    });
}

/*
 * copy_ids — put the selected rows' session ids on the clipboard.
 */
- (void)
copy_ids
{
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[[[self pane].selected valueForKey:@"session_id"]
                                                  componentsJoinedByString:@"\n"]
                                      forType:NSPasteboardTypeString];
    shared_ui_status_show(_status, @"Copied", YES);
}

/*
 * selected_paths — the files the selected rows stand for.
 *
 * Output: their paths; none for days, which are no files.
 */
- (NSArray<NSString *> *)
selected_paths
{
    NSString *key = _shown == pane_running || _shown == pane_sessions ? @"transcript" : @"path";
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    for (id row in _shown != pane_usage ? [self pane].selected : @[]) {
        NSString *path = [row valueForKey:key];

        if (path != nil) {
            [paths addObject:path];
        }
    }
    return paths;
}

/*
 * reveal — show the selected rows' files in the Files app.
 */
- (void)
reveal
{
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];

    for (NSString *path in [self selected_paths]) {
        [urls addObject:[NSURL fileURLWithPath:path]];
    }
    shared_ui_open_in_files(urls);
}

/*
 * trash_selected — ask, then move the selected sessions, files or archives to
 * the Trash.  A session that is open stays.
 */
- (void)
trash_selected
{
    NSArray *chosen = [self pane].selected;
    pane_kind shown = _shown;
    NSString *noun = shown == pane_sessions ? @"session" : shown == pane_context ? @"file" : @"backup";
    NSString *name = [chosen.firstObject valueForKey:shown == pane_sessions ? @"title" : @"name"];

    for (session_record *session in shown == pane_sessions ? chosen : @[]) {
        if ([self instance_of:session.session_id] != nil) {
            shared_ui_notice(self.window, [NSString stringWithFormat:@"“%@” is open", session.title],
                             @"Quit its instance first.", nil);
            return;
        }
    }
    shared_ui_confirm(self.window,
                      chosen.count == 1 ? [NSString stringWithFormat:@"Move “%@” to the Trash?", name]
                                        : [NSString stringWithFormat:@"Move %@ to the Trash?",
                                                                     shared_list_count_text(chosen.count, noun)],
                      @"You can put it back from the Trash until you empty it.", @"Move to Trash", YES,
                      ^(BOOL confirmed) {
        if (confirmed) {
            [self trash:chosen of:shown];
        }
    });
}

/*
 * trash:of: — move records' files to the Trash.
 *
 * Inputs:
 *   chosen — the records
 *   shown  — the list they are from
 */
- (void)
trash:(NSArray *)chosen of:(pane_kind)shown
{
    for (id row in chosen) {
        NSError *error = nil;
        BOOL gone;

        if (shown == pane_sessions) {
            gone = session_trash(row, &error);
        } else {
            NSString *path = [row valueForKey:@"path"];

            gone = [NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:path] resultingItemURL:NULL
                                                          error:&error];
            if (gone && shown == pane_context) {
                [_editor forget:path];
            }
        }
        if (!gone) {
            shared_ui_notice(self.window, @"Could not move everything to the Trash", error.localizedDescription, nil);
            break;
        }
    }
    [self refresh];
}

/* ── Context files ──────────────────────────────────────────────────────── */

/*
 * show_selected_file — put the one file selected in the editor.  A list read
 * again selects its rows again: the file shown already is left alone.
 */
- (void)
show_selected_file
{
    NSArray<context_file *> *chosen = _context.selected;
    NSString *path = chosen.count == 1 ? chosen[0].path : nil;

    if (path != _editor.path && ![path isEqualToString:_editor.path]) {
        [_editor show:path];
    }
    [self.window.toolbar validateVisibleItems];
}

/*
 * edited_changed — files have been changed or saved: mark them.
 */
- (void)
edited_changed
{
    _context.edited = _editor.edited;
    self.window.documentEdited = _editor.edited.count > 0;
    [self.window.toolbar validateVisibleItems];
}

/* ── Backups ────────────────────────────────────────────────────────────── */

/*
 * work:headline:symbol:body:then: — do something long on another thread, with
 * a panel that says how far it is.  One at a time.
 *
 * Inputs:
 *   name     — what it is, for when the user wants to quit: @"The backup"
 *   headline — the panel's
 *   symbol   — the panel's SF Symbol
 *   body     — the work; calls its report, and stops when that says NO
 *   then     — called on the main thread when it is over
 */
- (void)
work:(NSString *)name headline:(NSString *)headline symbol:(NSString *)symbol
body:(void (^)(backup_report report))body then:(void (^)(void))then
{
    shared_progress *progress = [[shared_progress alloc] init_with_headline:headline symbol:symbol];

    _work = name;
    [progress show_over:self.window];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        body(^BOOL(NSString *status) {
            return [progress report:status fraction:-1];
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            [progress close];
            self->_work = nil;
            then();
            [self refresh];
            if (self->_quit_when_done) {
                [NSApp replyToApplicationShouldTerminate:YES];
            }
        });
    });
}

/*
 * wait_for_claude — wait until no Claude Code is running: one that is writes
 * its configuration as it quits, over what was restored.
 *
 * Inputs:
 *   report — told what is waited for; returning NO gives up
 *
 * Output: YES when none is running, NO if given up.
 */
static BOOL
wait_for_claude(backup_report report)
{
    pid_t pids[claude_pids_max];
    size_t count;

    while ((count = process_claude_pids(pids, claude_pids_max)) > 0) {
        if (!report([NSString stringWithFormat:@"Waiting for Claude Code to quit: %@ running",
                                               shared_list_count_text(count, @"process")])) {
            return NO;
        }
        [NSThread sleepForTimeInterval:wait_poll];
    }
    return YES;
}

/*
 * back_up — make a backup.
 */
- (void)
back_up
{
    NSString *dir = app_prefs_backup_dir();
    __block NSString *archive, *warning, *problem;

    [self work:@"The backup" headline:@"Backing up Claude Code…" symbol:@"archivebox" body:^(backup_report report) {
        NSString *caution = nil, *failure = nil;

        archive = backup_create(dir, report, &caution, &failure);
        warning = caution;
        problem = failure;
    } then:^{
        if (problem != nil) {
            shared_ui_notice(self.window, @"The backup failed", problem, nil);
        } else if (archive != nil) {
            shared_ui_status_show(self->_status, [archive.lastPathComponent stringByAppendingString:warning != nil
                ? @" is made. Some files changed while they were read, as a running session's do."
                : @" is made."], YES);
        }
    }];
}

/*
 * ask:message:rows:action:then: — ask before something that changes the
 * configuration, and whether to wait for Claude Code to quit first.
 *
 * Inputs:
 *   title   — the question
 *   message — the consequence
 *   rows    — what else to show, above the box about waiting
 *   action  — the button that does it
 *   then    — called on it, with whether to wait
 */
- (void)
ask:(NSString *)title message:(NSString *)message rows:(NSArray<NSView *> *)rows action:(NSString *)action
then:(void (^)(BOOL wait))then
{
    NSButton *wait = [NSButton checkboxWithTitle:@"Wait for Claude Code to quit first" target:nil action:NULL];
    NSStackView *content = shared_ui_vstack([@[ shared_ui_note(message, shared_look_tool_msg_w) ]
        arrayByAddingObjectsFromArray:[rows arrayByAddingObject:wait]], shared_look_tool_btn_gap);
    SharedToolPanel *panel;

    wait.state = NSControlStateValueOn;
    wait.toolTip = @"An instance that is running can write its old configuration back as it quits.";
    shared_ui_use_ui_font(content);
    panel = [SharedToolPanel panel_with_title:@SHEPHERD_APP_NAME headline:title subtitle:nil
                                       symbol:@"exclamationmark.triangle" content:content
                                      buttons:@[ @"Cancel", action ] destructive:1
                                      handler:^NSString *(NSInteger index) {
        BOOL waits = wait.state == NSControlStateValueOn;

        if (index == 1) {
            /* Once this panel is gone. */
            dispatch_async(dispatch_get_main_queue(), ^{
                then(waits);
            });
        }
        return nil;
    }];
    [panel show_over:self.window];
}

/*
 * restore: — ask how, then restore an archive.
 *
 * Inputs:
 *   path — the archive
 */
- (void)
restore:(NSString *)path
{
    NSButton *clean = [NSButton checkboxWithTitle:@"Clean restore: also remove everything added since the backup"
                                           target:nil action:NULL];

    [self ask:[NSString stringWithFormat:@"Restore %@?", path.lastPathComponent]
      message:@"What it holds replaces ~/.claude.json and what is in ~/.claude. Files that are not in it are kept, "
               "unless you choose a clean restore. Back up first if you may want to come back."
         rows:@[ clean ] action:@"Restore" then:^(BOOL wait) {
        BOOL cleanly = clean.state == NSControlStateValueOn;
        __block BOOL done = NO;
        __block NSString *problem = nil;

        [self work:@"The restore" headline:@"Restoring Claude Code…" symbol:@"clock.arrow.circlepath"
              body:^(backup_report report) {
            NSString *failure = nil;

            done = (!wait || wait_for_claude(report)) && backup_restore(path, cleanly, report, &failure);
            problem = failure;
        } then:^{
            if (problem != nil) {
                shared_ui_notice(self.window, @"The restore did not finish", problem, nil);
            } else if (done) {
                shared_ui_status_show(self->_status, [path.lastPathComponent stringByAppendingString:
                                                         @" is restored."], YES);
            }
        }];
    }];
}

/*
 * restore_selected — restore the archive selected.
 */
- (void)
restore_selected
{
    backup_archive *archive = _backups.selected.firstObject;

    if (archive != nil && _work == nil) {
        [self restore:archive.path];
    }
}

/*
 * restore_file — restore an archive from anywhere.
 */
- (void)
restore_file
{
    shared_ui_pick_path(SharedPickOpenFile, @"Choose a Claude Code backup", @"Restore",
                        @[ [UTType typeWithFilenameExtension:@"tgz"] ], app_prefs_backup_dir(), nil,
                        ^(NSString *path) {
        if (path != nil) {
            [self restore:path];
        }
    });
}

/*
 * clean_up — show what a backup leaves out, and delete it if the user agrees.
 */
- (void)
clean_up
{
    __block NSArray<NSString *> *cruft;
    __block int64_t size = 0;

    [self work:@"The search" headline:@"Looking for what can go…" symbol:@"sparkles" body:^(backup_report report) {
        int64_t bytes = 0;

        cruft = backup_cruft(&bytes);
        size = bytes;
    } then:^{
        if (cruft.count == 0) {
            shared_ui_notice(self.window, @"There is nothing to clean up", nil, nil);
            return;
        }
        NSScrollView *scroll = [NSTextView scrollableTextView];
        NSTextView *list = scroll.documentView;
        NSMutableArray<NSString *> *names = [NSMutableArray array];

        for (NSString *path in cruft) {
            [names addObject:path.stringByAbbreviatingWithTildeInPath];
        }
        list.editable = NO;
        list.font = [NSFont systemFontOfSize:shared_look_ui_font];
        list.string = [names componentsJoinedByString:@"\n"];
        scroll.borderType = NSBezelBorder;
        [scroll.widthAnchor constraintEqualToConstant:shared_look_tool_msg_w].active = YES;
        [scroll.heightAnchor constraintEqualToConstant:shared_look_tool_msg_max_h / 2].active = YES;
        [self ask:[NSString stringWithFormat:@"Delete %@, %@?", shared_list_count_text(cruft.count, @"item"),
                                             shared_ui_format_bytes(size)]
          message:@"Caches, state and leftovers that no backup includes. Claude Code makes again what it needs. The "
                   "undo history of file edits (/rewind) and Claude Code's own copies of ~/.claude.json go too. This "
                   "cannot be undone."
             rows:@[ scroll ] action:@"Delete" then:^(BOOL wait) {
            [self remove_cruft:cruft wait:wait];
        }];
    }];
}

/*
 * remove_cruft:wait: — delete what clean_up showed.
 *
 * Inputs:
 *   cruft — the paths
 *   wait  — whether Claude Code has to quit first
 */
- (void)
remove_cruft:(NSArray<NSString *> *)cruft wait:(BOOL)wait
{
    __block NSArray<NSString *> *left = nil;

    [self work:@"The clean-up" headline:@"Cleaning up…" symbol:@"sparkles" body:^(backup_report report) {
        if (!wait || wait_for_claude(report)) {
            left = backup_remove_cruft(cruft);
        }
    } then:^{
        if (left.count > 0) {
            shared_ui_notice(self.window, @"Some items could not be deleted",
                             [left componentsJoinedByString:@"\n"], nil);
        } else if (left != nil) {
            shared_ui_status_show(self->_status, @"Cleaned up.", YES);
        }
    }];
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * The handlers' run functions: each is the command of its name.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_new_session(id target, id sender)
{
    [(main_window *)target new_session];
}

static void
run_open(id target, id sender)
{
    [(main_window *)target open_selected];
}

static void
run_copy_id(id target, id sender)
{
    [(main_window *)target copy_ids];
}

static void
run_reveal(id target, id sender)
{
    [(main_window *)target reveal];
}

static void
run_quit_instance(id target, id sender)
{
    [(main_window *)target quit_instances];
}

static void
run_trash(id target, id sender)
{
    [(main_window *)target trash_selected];
}

static void
run_save(id target, id sender)
{
    main_window *window = target;

    [window->_editor save:window.window];
}

static void
run_revert(id target, id sender)
{
    [((main_window *)target)->_editor revert];
}

static void
run_back_up(id target, id sender)
{
    [(main_window *)target back_up];
}

static void
run_restore(id target, id sender)
{
    [(main_window *)target restore_selected];
}

static void
run_restore_file(id target, id sender)
{
    [(main_window *)target restore_file];
}

static void
run_clean_up(id target, id sender)
{
    [(main_window *)target clean_up];
}

static void
run_refresh(id target, id sender)
{
    [(main_window *)target refresh];
}

static void
run_search(id target, id sender)
{
    [((main_window *)target)->_search beginSearchInteraction];
}

static void
run_toggle_sidebar(id target, id sender)
{
    NSSplitViewItem *item = ((main_window *)target)->_sidebar_item;

    item.animator.collapsed = !item.collapsed;
}

/*
 * The handlers' validate functions: whether the command of the name can run.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — its look, to adjust
 *
 * Output: YES if it can.
 */
static BOOL
may_open(id target, id item, SharedCommandState *state)
{
    main_window *window = target;
    NSArray *chosen = [window pane].selected;

    if (window->_shown == pane_running) {
        shared_command_state_set(state, @"Show in Terminal", nil, NO);
    } else if (window->_shown == pane_context) {
        shared_command_state_set(state, @"Open in Default App", @"arrow.up.forward.app", NO);
    } else if (window->_shown == pane_sessions && chosen.count == 1 &&
               [window instance_of:((session_record *)chosen[0]).session_id] != nil) {
        shared_command_state_set(state, @"Show in Terminal", nil, NO);
    }
    return chosen.count == 1 && window->_shown != pane_backups && window->_shown != pane_usage;
}

static BOOL
may_copy_id(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    return (window->_shown == pane_running || window->_shown == pane_sessions) && [window pane].selected.count > 0;
}

static BOOL
may_reveal(id target, id item, SharedCommandState *state)
{
    return [(main_window *)target selected_paths].count > 0;
}

static BOOL
may_quit_instance(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    return window->_shown == pane_running && window->_running.selected.count > 0;
}

static BOOL
may_trash(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    /* In text, ⌘⌫ deletes to the start of the line. */
    return window->_shown != pane_running && window->_shown != pane_usage && [window pane].selected.count > 0 &&
           window->_work == nil && ![window.window.firstResponder isKindOfClass:NSText.class];
}

static BOOL
may_save(id target, id item, SharedCommandState *state)
{
    context_editor *editor = ((main_window *)target)->_editor;

    return editor.path != nil && [editor.edited containsObject:editor.path];
}

static BOOL
may_work(id target, id item, SharedCommandState *state)
{
    return ((main_window *)target)->_work == nil;
}

static BOOL
may_restore(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    return window->_work == nil && window->_shown == pane_backups && window->_backups.selected.count == 1;
}

static BOOL
may_toggle_sidebar(id target, id item, SharedCommandState *state)
{
    if (((main_window *)target)->_sidebar_item.collapsed) {
        shared_command_state_set(state, @"Show Sidebar", nil, NO);
    }
    return YES;
}

static const shared_command_handler_t handlers[] = {
    { @"new-session", run_new_session, NULL },
    { @"open", run_open, may_open },
    { @"copy-id", run_copy_id, may_copy_id },
    { @"reveal", run_reveal, may_reveal },
    { @"quit-instance", run_quit_instance, may_quit_instance },
    { @"trash", run_trash, may_trash },
    { @"save", run_save, may_save },
    { @"revert", run_revert, may_save },
    { @"back-up", run_back_up, may_work },
    { @"restore", run_restore, may_restore },
    { @"restore-file", run_restore_file, may_work },
    { @"clean-up", run_clean_up, may_work },
    { @"refresh", run_refresh, NULL },
    { @"search", run_search, NULL },
    { @"toggle-sidebar", run_toggle_sidebar, may_toggle_sidebar },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_command: — see main_window.h.
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validate_command: — see main_window.h.
 */
- (BOOL)
validate_command:(id)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── Quitting ───────────────────────────────────────────────────────────── */

/*
 * may_quit — see main_window.h.
 */
- (NSApplicationTerminateReply)
may_quit
{
    if (_work != nil) {
        _quit_when_done = YES;
        [self.window orderFront:nil];
        shared_ui_status_show(_status, [_work stringByAppendingString:@" is finished first; then Shepherd quits."], NO);
        return NSTerminateLater;
    }
    if (_editor.edited.count == 0) {
        return NSTerminateNow;
    }
    [self.window orderFront:nil];
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Quit without saving %@?",
                                                              shared_list_count_text(_editor.edited.count, @"file")],
                      @"Their changes will be lost. The files are marked “edited” under Context.", @"Quit Anyway", YES,
                      ^(BOOL confirmed) {
        [NSApp replyToApplicationShouldTerminate:confirmed];
    });
    return NSTerminateLater;
}

@end
