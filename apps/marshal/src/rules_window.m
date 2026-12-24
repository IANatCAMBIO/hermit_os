/*
 * rules_window.m — see rules_window.h.
 */
#import "rules_window.h"

#import "rule_files.h"
#import "rule_list.h"
#import "rule_panels.h"
#import "rule_sidebar.h"
#import "rule_text.h"
#import "shared_commands.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"

#include "look.h"

static NSString *const search_ident  = @"search";
static NSString *const sidebar_w_key = @"sidebar_width";   /* its width when last dragged */

/* The table's columns, left to right. */
static const struct {
    NSString *const __unsafe_unretained *ident;
    NSString *__unsafe_unretained title;
    CGFloat min_w;
    BOOL fills;
} columns[] = {
    { &rule_column_program, @"Program",     160.0, YES },
    { &rule_column_address, @"Connects To", 100.0, NO },
    { &rule_column_port,    @"Port",        40.0,  NO },
    { &rule_column_action,  @"Action",      50.0,  NO },
    { &rule_column_origin,  @"Added By",    70.0,  NO },
    { &rule_column_created, @"Created",     90.0,  NO },
};

/*
 * toolbar_idents — the toolbar, left to right.
 *
 * Output:
 *   the items' identifiers.
 */
static NSArray<NSToolbarItemIdentifier> *
toolbar_idents(void)
{
    return @[ @"toggle-sidebar", @"toggle-firewall", @"add-rule", @"edit-rule", @"toggle-rule", @"delete-rule",
              @"program-details", NSToolbarFlexibleSpaceItemIdentifier, search_ident ];
}

/*
 * load_icons — programs' icons at the table's size.  It reads the disk, so
 * never on the main thread.
 *
 * Inputs:
 *   rules — the rules whose programs
 *
 * Output:
 *   the icons by path.
 */
static NSDictionary<NSString *, NSImage *> *
load_icons(NSArray<Rule *> *rules)
{
    NSMutableDictionary<NSString *, NSImage *> *icons = [NSMutableDictionary dictionary];

    for (Rule *rule in rules) {
        /* A program inside an app has the app's icon; programs in a folder,
         * the folder's. */
        NSString *file = rule.isDirectory.boolValue ? rule.path.stringByDeletingLastPathComponent : rule.path;
        NSRange app = file == nil ? NSMakeRange(NSNotFound, 0) : [file rangeOfString:@".app/"];
        NSImage *icon;

        if (file == nil || icons[rule.path] != nil) {
            continue;
        }
        icon = [[NSWorkspace.sharedWorkspace iconForFile:app.location == NSNotFound
                                                             ? file
                                                             : [file substringToIndex:NSMaxRange(app) - 1]] copy];
        icon.size = NSMakeSize(look_row_icon, look_row_icon);
        icons[rule.path] = icon;
    }
    return icons;
}

@interface rules_window () <NSWindowDelegate, NSToolbarDelegate, NSTableViewDataSource, NSTableViewDelegate,
                            NSSearchFieldDelegate, NSUserInterfaceValidations>
@end

@implementation rules_window {
    firewall *_firewall;
    rule_sidebar *_sidebar;
    NSSplitViewItem *_sidebar_item;
    SharedSplitController *_split;
    SharedTable *_table;
    NSSearchField *_search;
    NSTextField *_status;                               /* the bar's left: what is shown        */
    NSTextField *_message;                              /* its right: what a command did        */
    NSDictionary *_programs;                            /* the engine's rules, by program       */
    NSArray<Rule *> *_all;                              /* every rule                           */
    NSArray<Rule *> *_rows;                             /* those in the table                   */
    NSDictionary<NSString *, NSImage *> *_icons;        /* by path                              */
    NSUInteger _reads;                                  /* counts reads: an older one is dropped */
}

/*
 * init_with_firewall: — see rules_window.h.
 */
- (instancetype)
init_with_firewall:(firewall *)firewall
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, look_window_w, look_window_h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable |
                                                             NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered defer:YES];
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"marshal.rules"];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _firewall = firewall;
    _all = _rows = @[];
    window.title = @"Rules";
    window.releasedWhenClosed = NO;
    window.delegate = self;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.contentMinSize = NSMakeSize(look_window_min_w, look_window_min_h);
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbar = toolbar;
    [self build_content];
    if (![window setFrameUsingName:@"rules"]) {
        [window center];
    }
    window.frameAutosaveName = @"rules";
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(firewall_changed:)
                                               name:firewall_changed object:firewall];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(rules_changed:)
                                               name:firewall_rules_changed object:firewall];
    [self fill];
    return self;
}

/*
 * build_content — the sidebar, the table, and the status bar under both.
 */
- (void)
build_content
{
    __weak rules_window *weak_self = self;
    NSView *content = self.window.contentView;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    NSLayoutGuide *bar = [[NSLayoutGuide alloc] init];
    CGFloat sidebar_w = [NSUserDefaults.standardUserDefaults doubleForKey:sidebar_w_key];

    _sidebar = [[rule_sidebar alloc] init];
    _sidebar.kind_chosen = ^{ [weak_self fill]; };
    [self build_table];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = YES;
    scroll.autohidesScrollers = YES;

    _split = [[SharedSplitController alloc] init];
    _split.width_changed = ^(NSInteger index, NSInteger width) {
        [NSUserDefaults.standardUserDefaults setDouble:width forKey:sidebar_w_key];
    };
    _sidebar_item = shared_ui_pane_item(_sidebar, shared_look_sidebar_min_w);
    _sidebar_item.canCollapse = YES;
    _sidebar_item.holdingPriority = NSLayoutPriorityDefaultLow + 1;
    [_split addSplitViewItem:_sidebar_item];
    [_split addSplitViewItem:shared_ui_pane_item(scroll, look_pane_min_w)];
    _split.view.translatesAutoresizingMaskIntoConstraints = NO;
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_split.view];
    [content addSubview:line];
    [content addLayoutGuide:bar];
    _status = shared_ui_status_label(content, bar.centerYAnchor, NSTextAlignmentLeft);
    _message = shared_ui_status_label(content, bar.centerYAnchor, NSTextAlignmentRight);
    [NSLayoutConstraint activateConstraints:@[
        [_split.view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_split.view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_split.view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_split.view.bottomAnchor constraintEqualToAnchor:line.topAnchor],
        [line.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [line.heightAnchor constraintEqualToConstant:1],
        [line.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [bar.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [bar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [_status.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:shared_look_status_inset],
        [_message.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-shared_look_status_inset],
        [_message.leadingAnchor constraintGreaterThanOrEqualToAnchor:_status.trailingAnchor
                                                            constant:shared_look_status_inset],
    ]];
    [content layoutSubtreeIfNeeded];
    [_split.splitView setPosition:sidebar_w > 0 ? sidebar_w : shared_look_sidebar_w ofDividerAtIndex:0];
}

/*
 * build_table — the rules' table and its menu.
 */
- (void)
build_table
{
    _table = [[SharedTable alloc] initWithFrame:NSZeroRect];
    _table.rowHeight = look_row_h;
    _table.style = NSTableViewStyleFullWidth;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    _table.allowsMultipleSelection = YES;
    for (size_t i = 0; i < sizeof(columns) / sizeof(columns[0]); i++) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:*columns[i].ident];

        column.title = columns[i].title;
        column.minWidth = columns[i].min_w;
        column.resizingMask = columns[i].fills ? NSTableColumnAutoresizingMask : NSTableColumnUserResizingMask;
        column.sortDescriptorPrototype = [NSSortDescriptor
            sortDescriptorWithKey:*columns[i].ident
                        ascending:![*columns[i].ident isEqualToString:rule_column_created]];
        [_table addTableColumn:column];
    }
    _table.sortDescriptors = @[ _table.tableColumns[0].sortDescriptorPrototype ];
    _table.menu = [[NSMenu alloc] initWithTitle:@""];
    shared_command_add_items(_table.menu, @[ @"edit-rule", @"toggle-rule", @"program-details", @"show-in-finder",
                                             shared_command_rule, @"delete-rule" ]);
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(row_activated:);
}

/* ── What it shows ─────────────────────────────────────────────────────── */

/*
 * show — see rules_window.h.
 */
- (void)
show
{
    [NSApp activate];
    [self showWindow:nil];
    [self read_rules];
}

/*
 * show_kind: — see rules_window.h.
 */
- (void)
show_kind:(NSInteger)kind
{
    [_sidebar choose_kind:kind];
    [self show];
}

/*
 * firewall_changed: — it went on or off, or to another profile.
 *
 * Inputs:
 *   notification — the firewall's
 */
- (void)
firewall_changed:(NSNotification *)notification
{
    if (_firewall.state != firewall_on && _all.count > 0) {
        _programs = nil;
        _all = @[];
        [self fill];
    }
    [self show_status];
    [self.window.toolbar validateVisibleItems];
}

/*
 * rules_changed: — the rules did: read them again if they can be seen.
 *
 * Inputs:
 *   notification — the firewall's
 */
- (void)
rules_changed:(NSNotification *)notification
{
    if (self.window.isVisible) {
        [self read_rules];
    }
}

/*
 * read_rules — read the rules and their programs' icons, and show them.
 */
- (void)
read_rules
{
    NSUInteger read = ++_reads;

    if (_firewall.state != firewall_on) {
        return;
    }
    [_firewall.engine read_rules:^(NSDictionary *programs) {
        if (read != self->_reads || programs == nil) {
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSArray<Rule *> *all = rule_list_flatten(programs);
            NSDictionary<NSString *, NSImage *> *icons = load_icons(all);

            dispatch_async(dispatch_get_main_queue(), ^{
                if (read != self->_reads) {
                    return;
                }
                self->_programs = programs;
                self->_all = all;
                self->_icons = icons;
                [self fill];
            });
        });
    }];
}

/*
 * fill — the table's rows: the kind chosen, what the search finds, in the
 * order chosen.  The selection stays on its rules.
 */
- (void)
fill
{
    NSSortDescriptor *order = _table.sortDescriptors.firstObject;
    NSArray<Rule *> *before = _rows;
    NSArray<Rule *> *found = rule_list_matching(rule_list_of_kind(_all, _sidebar.kind), _search.stringValue ?: @"");

    _rows = rule_list_sorted(found, order.key, order.ascending);
    shared_ui_reload_keeping_selection(_table, [before valueForKey:@"uuid"], [_rows valueForKey:@"uuid"]);
    shared_ui_fit_columns(_table, NO, ^NSString *(NSTableColumn *column, NSInteger row) {
        return rule_list_cell(self->_rows[(NSUInteger)row], column.identifier);
    });
    [_sidebar count_rules:_all];
    [self show_status];
}

/*
 * show_status — the status bar's left: the rules shown, or why there are
 * none, and the profile.
 */
- (void)
show_status
{
    NSString *text;

    if (_firewall.state != firewall_on) {
        text = @"The firewall is off. Turn it on to see its rules.";
    } else {
        text = [NSString stringWithFormat:@"%lu of %lu rules", (unsigned long)_rows.count, (unsigned long)_all.count];
        if (_table.selectedRowIndexes.count > 1) {
            text = [NSString stringWithFormat:@"%lu selected, %@", (unsigned long)_table.selectedRowIndexes.count,
                                              text];
        }
        if (_firewall.profile != nil) {
            text = [text stringByAppendingFormat:@" in the profile “%@”", _firewall.profile];
        }
    }
    shared_ui_status_show(_status, text, NO);
}

/*
 * numberOfRowsInTableView: — a row per rule shown.
 *
 * Inputs:
 *   table — the table
 *
 * Output:
 *   how many.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)_rows.count;
}

/*
 * tableView:viewForTableColumn:row: — a cell: its text, for a program with
 * the icon.  A rule that is switched off is grey; Block is red.
 *
 * Inputs:
 *   table  — the table
 *   column — the column
 *   row    — the row
 *
 * Output:
 *   the cell.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSTableCellView *cell = [table makeViewWithIdentifier:column.identifier owner:nil];
    BOOL has_icon = [column.identifier isEqualToString:rule_column_program];
    Rule *rule = _rows[(NSUInteger)row];
    BOOL blocks = rule.action.integerValue != RULE_STATE_ALLOW;

    if (cell == nil) {
        NSTextField *text = [NSTextField labelWithString:@""];

        cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
        cell.identifier = column.identifier;
        text.font = [NSFont systemFontOfSize:shared_look_ui_font];
        text.lineBreakMode = NSLineBreakByTruncatingMiddle;
        text.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:text];
        cell.textField = text;
        if (has_icon) {
            NSImageView *icon = shared_ui_image_view(nil, look_row_icon, look_row_icon);

            icon.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:icon];
            cell.imageView = icon;
            [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:shared_look_cell_pad_h].active = YES;
            [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
            [text.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:look_cell_gap].active = YES;
        } else {
            [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:shared_look_cell_pad_h].active = YES;
        }
        [text.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-shared_look_cell_pad_h].active = YES;
        [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
    }
    cell.textField.stringValue = rule_list_cell(rule, column.identifier);
    cell.textField.textColor = rule.isDisabled.boolValue ? NSColor.tertiaryLabelColor
                             : blocks && [column.identifier isEqualToString:rule_column_action] ? NSColor.systemRedColor
                             : NSColor.labelColor;
    cell.imageView.image = has_icon ? _icons[rule.path ?: @""] : nil;
    cell.toolTip = rule_tooltip(rule);
    return cell;
}

/*
 * tableView:sortDescriptorsDidChange: — a header was clicked.
 *
 * Inputs:
 *   table — the table
 *   old   — the order before
 */
- (void)
tableView:(NSTableView *)table sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)old
{
    [self fill];
}

/*
 * tableViewSelectionDidChange: — other rules are selected.
 *
 * Inputs:
 *   notification — the table's
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)notification
{
    [self show_status];
}

/*
 * controlTextDidChange: — typing in the search field: search once it pauses.
 *
 * Inputs:
 *   notification — the field's
 */
- (void)
controlTextDidChange:(NSNotification *)notification
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fill) object:nil];
    [self performSelector:@selector(fill) withObject:nil afterDelay:look_search_wait_s];
}

/* ── Its commands ──────────────────────────────────────────────────────── */

/*
 * targets — the rules a command applies to: the row right-clicked, unless it
 * is among those selected; else the selection.
 *
 * Output:
 *   the rules.
 */
- (NSArray<Rule *> *)
targets
{
    NSInteger clicked = _table.clickedRow;

    if (clicked >= 0 && clicked < (NSInteger)_rows.count && ![_table isRowSelected:clicked]) {
        return @[ _rows[(NSUInteger)clicked] ];
    }
    return [_rows objectsAtIndexes:_table.selectedRowIndexes];
}

/*
 * warn_about:action:then: — ask first when a rule macOS needs is about to go.
 *
 * Inputs:
 *   rules  — the rules
 *   action — the button's word: "Delete", "Change"
 *   then   — what to do, at once when none is macOS's
 */
- (void)
warn_about:(NSArray<Rule *> *)rules action:(NSString *)action then:(dispatch_block_t)then
{
    NSArray<Rule *> *needed = rule_list_of_kind(rules, RULE_TYPE_DEFAULT);

    if (needed.count == 0) {
        then();
        return;
    }
    shared_ui_confirm(self.window,
                      [NSString stringWithFormat:@"%@ a rule macOS needs?", action],
                      [NSString stringWithFormat:@"Without its rule %@ may not connect, and parts of macOS may stop "
                                                  "working.", rule_program(needed.firstObject)],
                      action, YES, ^(BOOL confirmed) {
        if (confirmed) {
            then();
        }
    });
}

/*
 * add_rule — see rules_window.h.
 */
- (void)
add_rule
{
    [self show];
    rule_editor_show(self.window, nil, ^(NSDictionary *info) {
        [self->_firewall.engine add_rule:info];
        [self read_rules];
    });
}

/*
 * edit_rule: — change a rule: the engine has no such call, so the old one is
 * deleted and one with the new fields added.
 *
 * Inputs:
 *   rule — the rule
 */
- (void)
edit_rule:(Rule *)rule
{
    [self warn_about:@[ rule ] action:@"Change" then:^{
        rule_editor_show(self.window, rule, ^(NSDictionary *info) {
            [self->_firewall.engine delete_rule:rule.key uuid:rule.uuid];
            [self->_firewall.engine add_rule:info];
            [self read_rules];
        });
    }];
}

/*
 * delete_rules: — delete rules; more than one only after asking.
 *
 * Inputs:
 *   rules — the rules
 */
- (void)
delete_rules:(NSArray<Rule *> *)rules
{
    dispatch_block_t delete = ^{
        for (Rule *rule in rules) {
            [self->_firewall.engine delete_rule:rule.key uuid:rule.uuid];
        }
        [self read_rules];
    };

    if (rules.count > 1 && rule_list_of_kind(rules, RULE_TYPE_DEFAULT).count == 0) {
        shared_ui_confirm(self.window, [NSString stringWithFormat:@"Delete %lu rules?", (unsigned long)rules.count],
                          nil, @"Delete", YES, ^(BOOL confirmed) {
            if (confirmed) {
                delete();
            }
        });
        return;
    }
    [self warn_about:rules action:@"Delete" then:delete];
}

/*
 * row_activated: — a double-click or Return on a rule: edit it.
 *
 * Inputs:
 *   sender — the table
 */
- (void)
row_activated:(SharedTable *)sender
{
    NSIndexSet *rows = shared_ui_activated_rows(sender);

    if (rows.count == 1) {
        [self edit_rule:_rows[rows.firstIndex]];
    }
}

/*
 * import_rules — see rules_window.h.
 */
- (void)
import_rules
{
    [self show];
    shared_ui_pick_path(SharedPickOpenFile, @"Choose a file of rules, from " @MARSHAL_APP_NAME " or LuLu", @"Import",
                        @[ UTTypeJSON ], nil, nil, ^(NSString *path) {
        if (path != nil) {
            [self import_file:path];
        }
    });
}

/*
 * import_file: — import a file, after asking: rules it replaces are gone.
 *
 * Inputs:
 *   path — the file
 */
- (void)
import_file:(NSString *)path
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSString *problem = nil;
        BOOL user_only = NO;
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:&error];
        NSDictionary *rules = data == nil ? nil : rule_file_rules(data, &user_only, &problem);
        NSUInteger count = rule_list_flatten(rules).count;

        dispatch_async(dispatch_get_main_queue(), ^{
            if (rules == nil) {
                shared_ui_notice(self.window, @"The rules were not imported", problem ?: error.localizedDescription,
                                 nil);
                return;
            }
            shared_ui_confirm(self.window,
                              [NSString stringWithFormat:@"Import %lu rules?", (unsigned long)count],
                              user_only ? @"They replace the rules made by you. The others stay."
                                        : @"They replace every rule there is now.",
                              @"Import", YES, ^(BOOL confirmed) {
                if (!confirmed) {
                    return;
                }
                [self->_firewall.engine import_rules:rules user_only:user_only done:^(BOOL imported) {
                    if (imported) {
                        shared_ui_status_show(self->_message, @"Rules imported", YES);
                    } else {
                        shared_ui_notice(self.window, @"The rules were not imported",
                                         @"The network extension did not take them.", nil);
                    }
                    [self read_rules];
                }];
            });
        });
    });
}

/*
 * export_rules — see rules_window.h.
 */
- (void)
export_rules
{
    [self show];
    [SharedToolPanel show_message:@"Export rules"
                          message:@"The file can be imported here or in LuLu, on this Mac or another."
                           symbol:@"square.and.arrow.up"
                          buttons:@[ @"Made by You", @"All Rules", @"Cancel" ] destructive:-1 over:self.window
                          handler:^(NSInteger index) {
        if (index == 0 || index == 1) {
            [self export_only_user:index == 0];
        }
    }];
}

/*
 * export_only_user: — ask where to, and write the rules there.
 *
 * Inputs:
 *   user_only — YES for only those the user made
 */
- (void)
export_only_user:(BOOL)user_only
{
    shared_ui_pick_path(SharedPickSaveFile, @"Export rules to", @"Export", @[ UTTypeJSON ], nil, @"rules.json",
                        ^(NSString *path) {
        if (path == nil) {
            return;
        }
        [self->_firewall.engine read_rules:^(NSDictionary *rules) {
            NSString *problem = nil;
            NSError *error = nil;
            NSUInteger count = 0;
            NSData *data = rules == nil ? nil : rule_file_data(rules, user_only, &count, &problem);

            if (data == nil || ![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
                shared_ui_notice(self.window, @"The rules were not exported",
                                 problem ?: error.localizedDescription ?: @"The network extension did not answer.",
                                 nil);
                return;
            }
            shared_ui_status_show(self->_message,
                                  [NSString stringWithFormat:@"%lu rules exported", (unsigned long)count], YES);
        }];
    });
}

/*
 * clean_up_rules — see rules_window.h.
 */
- (void)
clean_up_rules
{
    [self show];
    shared_ui_confirm(self.window, @"Delete the rules of programs that are gone?",
                      @"Rules whose program is no longer on this Mac are deleted, and those that have expired. A "
                       "program on a disk that is not connected counts as gone.",
                      @"Delete", YES, ^(BOOL confirmed) {
        if (!confirmed) {
            return;
        }
        [self->_firewall.engine clean_up_rules:YES done:^(NSInteger count) {
            NSString *text = count < 0  ? @"The network extension did not answer"
                           : count == 0 ? @"There were no such rules"
                                        : [NSString stringWithFormat:@"%ld rules deleted", (long)count];

            shared_ui_status_show(self->_message, text, YES);
            [self read_rules];
        }];
    });
}

/*
 * run_edit — Edit Rule….
 *
 * Inputs (as each of these):
 *   target — the controller
 *   sender — the item
 */
static void
run_edit(id target, id sender)
{
    [target edit_rule:[target targets].firstObject];
}

/*
 * run_delete — Delete Rule.
 */
static void
run_delete(id target, id sender)
{
    [target delete_rules:[target targets]];
}

/*
 * run_toggle — Disable Rule or Enable Rule: all of them one way, the first
 * one's other.
 */
static void
run_toggle(id target, id sender)
{
    rules_window *window = target;
    NSArray<Rule *> *rules = [window targets];
    BOOL enable = rules.firstObject.isDisabled.boolValue;

    for (Rule *rule in rules) {
        [window->_firewall.engine set_rule:rule.key uuid:rule.uuid enabled:enable];
    }
    [window read_rules];
}

/*
 * run_details — Program Details.
 */
static void
run_details(id target, id sender)
{
    rules_window *window = target;
    Rule *rule = [window targets].firstObject;

    program_details_show(window.window, rule, window->_programs[rule.key]);
}

/*
 * run_show_in_finder — Show Program in Finder.
 */
static void
run_show_in_finder(id target, id sender)
{
    Rule *rule = [target targets].firstObject;

    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:rule.path] ]];
}

/*
 * run_sidebar — Hide Sidebar or Show Sidebar.
 */
static void
run_sidebar(id target, id sender)
{
    rules_window *window = target;

    window->_sidebar_item.animator.collapsed = !window->_sidebar_item.collapsed;
}

/*
 * run_find — Find…: to the search field.
 */
static void
run_find(id target, id sender)
{
    rules_window *window = target;

    [window.window makeFirstResponder:window->_search];
}

/*
 * one_rule — for a command on one rule.
 *
 * Inputs (as each of these):
 *   target — the controller
 *   item   — the item
 *   state  — its look
 *
 * Output:
 *   YES when it can run.
 */
static BOOL
one_rule(id target, id item, SharedCommandState *state)
{
    return [target targets].count == 1;
}

/*
 * one_program — for a command on the program itself: one there is a path of.
 */
static BOOL
one_program(id target, id item, SharedCommandState *state)
{
    NSArray<Rule *> *rules = [target targets];

    return rules.count == 1 && [rules.firstObject.path hasPrefix:@"/"] && !rules.firstObject.isDirectory.boolValue;
}

/*
 * some_rules — for Delete Rule.
 */
static BOOL
some_rules(id target, id item, SharedCommandState *state)
{
    NSUInteger count = [target targets].count;

    if (count > 1) {
        shared_command_state_set(state, [NSString stringWithFormat:@"Delete %lu Rules…", (unsigned long)count], nil, NO);
    }
    return count > 0;
}

/*
 * may_toggle — for Disable Rule, worded for what it will do.
 */
static BOOL
may_toggle(id target, id item, SharedCommandState *state)
{
    NSArray<Rule *> *rules = [target targets];
    BOOL enable = rules.firstObject.isDisabled.boolValue;

    shared_command_state_set(state,
                             [NSString stringWithFormat:@"%@ Rule%@", enable ? @"Enable" : @"Disable",
                                                        rules.count > 1 ? @"s" : @""],
                             enable ? @"checkmark.circle" : @"nosign", NO);
    return rules.count > 0;
}

/*
 * sidebar_look — Hide Sidebar, worded for what it will do.
 */
static BOOL
sidebar_look(id target, id item, SharedCommandState *state)
{
    rules_window *window = target;

    shared_command_state_set(state, window->_sidebar_item.collapsed ? @"Show Sidebar" : @"Hide Sidebar", nil, NO);
    return YES;
}

static const shared_command_handler_t handlers[] = {
    { @"edit-rule",       run_edit,           one_rule },
    { @"delete-rule",     run_delete,         some_rules },
    { @"toggle-rule",     run_toggle,         may_toggle },
    { @"program-details", run_details,        one_program },
    { @"show-in-finder",  run_show_in_finder, one_program },
    { @"toggle-sidebar",  run_sidebar,        sidebar_look },
    { @"find",            run_find,           NULL },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_command: — run the command an item stands for.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validateUserInterfaceItem: — whether an item's command can run now.
 *
 * Inputs:
 *   item — the item
 *
 * Output:
 *   YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/* ── The toolbar ───────────────────────────────────────────────────────── */

/*
 * toolbarAllowedItemIdentifiers:, toolbarDefaultItemIdentifiers: — the
 * toolbar is fixed: both are the same list.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents();
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's
 * item, or the search field.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the item's identifier
 *   inserted — whether it is for the toolbar itself
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    NSSearchToolbarItem *item;

    if (![ident isEqualToString:search_ident]) {
        return shared_command_toolbar_item(ident);
    }
    item = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
    item.preferredWidthForSearchField = shared_look_toolbar_search_w;
    _search = item.searchField;
    _search.placeholderString = @"Search";
    _search.focusRingType = NSFocusRingTypeNone;
    _search.delegate = self;
    [_search.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
    return item;
}

@end
