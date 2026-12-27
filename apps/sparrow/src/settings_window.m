/*
 * settings_window.m — see settings_window.h.
 */
#import "settings_window.h"

#import "consts.h"
#import "shared_login_item.h"
#import "shared_ui.h"

#include "look.h"

static NSString *const default_profile = @"Default";

/*
 * row — views side by side on one line of text.
 *
 * Inputs:
 *   views — the views
 *
 * Output:
 *   the stack.
 */
static NSStackView *
row(NSArray<NSView *> *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];

    stack.alignment = NSLayoutAttributeFirstBaseline;
    stack.spacing = shared_look_settings_row_gap;
    return stack;
}

/*
 * note — a setting's explanation, under it.
 *
 * Inputs:
 *   text — the explanation
 *
 * Output:
 *   the view.
 */
static NSView *
note(NSString *text)
{
    return shared_ui_indented(shared_ui_note(text, shared_settings_text_w() - shared_look_settings_indent),
                              shared_look_settings_indent);
}

@interface settings_window () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation settings_window {
    firewall *_firewall;
    threat_list *_threats;
    dispatch_block_t _uninstall;
    NSMutableArray<NSButton *> *_switches;   /* a check box per yes-or-no setting, its key the identifier */
    NSButton *_passive_allow;
    NSButton *_passive_block;
    NSTextField *_allow_list;                /* its file or address; the key is the identifier */
    NSTextField *_block_list;
    NSArray<NSButton *> *_list_buttons;
    SharedTable *_profiles;
    NSTextField *_new_profile;
    NSButton *_add_profile;
    NSButton *_use_profile;
    NSButton *_delete_profile;
    NSButton *_login;
    NSButton *_warn;                         /* about known threats */
    NSTextField *_threat_status;
}

/*
 * init_with_firewall:threats:uninstall: — see settings_window.h.
 */
- (instancetype)
init_with_firewall:(firewall *)firewall threats:(threat_list *)threats uninstall:(dispatch_block_t)uninstall
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _firewall = firewall;
    _threats = threats;
    _uninstall = [uninstall copy];
    _switches = [NSMutableArray array];
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"allowed" label:@"Allowed" symbol:@"checkmark.shield"
                                                  colour:NSColor.systemGreenColor rows:[self allowed_rows]],
        [[shared_settings_section alloc] init_with_ident:@"modes" label:@"Modes" symbol:@"switch.2"
                                                  colour:NSColor.systemOrangeColor rows:[self mode_rows]],
        [[shared_settings_section alloc] init_with_ident:@"lists" label:@"Lists" symbol:@"list.bullet"
                                                  colour:NSColor.systemPurpleColor rows:[self list_rows]],
        [[shared_settings_section alloc] init_with_ident:@"profiles" label:@"Profiles" symbol:@"person.2"
                                                  colour:NSColor.systemTealColor rows:[self profile_rows]],
        [[shared_settings_section alloc] init_with_ident:@"general" label:@"General" symbol:@"gearshape"
                                                  colour:NSColor.systemBlueColor rows:[self general_rows]],
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(firewall_changed:)
                                               name:firewall_changed object:firewall];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(threats_changed:)
                                               name:threat_list_changed object:threats];
    [self refresh];
    return self;
}

/*
 * switch_for:title: — a check box for a yes-or-no setting.
 *
 * Inputs:
 *   key   — the setting's PREF_ key
 *   title — its words
 *
 * Output:
 *   the box.
 */
- (NSButton *)
switch_for:(NSString *)key title:(NSString *)title
{
    NSButton *box = [NSButton checkboxWithTitle:title target:self action:@selector(switch_clicked:)];

    box.identifier = key;
    [_switches addObject:box];
    return box;
}

/*
 * allowed_rows — what connects without a question.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
allowed_rows
{
    return @[
        shared_ui_note(@"These connect without a question.",
                       shared_settings_text_w()),
        [self switch_for:PREF_ALLOW_APPLE title:@"Apple’s programs"],
        note(@"Each gets a rule the first time it connects. Tools that can run or fetch anything, such as curl, "
              "still bring a question."),
        [self switch_for:PREF_ALLOW_INSTALLED title:@"Programs already installed"],
        note(@"Those that were on this Mac before " @SPARROW_APP_NAME "."),
        [self switch_for:PREF_ALLOW_DNS title:@"DNS look-ups"],
        note(@"Turning a name into an address. Those of macOS itself get through even if a rule blocks them."),
        [self switch_for:PREF_ALLOW_LOCALHOST title:@"Connections to this Mac itself"],
        note(@"Whatever the rules say."),
        [self switch_for:PREF_ALLOW_SIMULATOR title:@"Apps in the iOS Simulator"],
    ];
}

/*
 * mode_rows — answering without asking.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
mode_rows
{
    _passive_allow = [NSButton radioButtonWithTitle:@"Allow" target:self action:@selector(passive_action_chosen:)];
    _passive_block = [NSButton radioButtonWithTitle:@"Block" target:self action:@selector(passive_action_chosen:)];
    return @[
        [self switch_for:PREF_PASSIVE_MODE title:@"Passive mode"],
        note(@"Never asks. Rules still apply; every other connection gets this answer:"),
        shared_ui_indented(row(@[ _passive_allow, _passive_block ]), shared_look_settings_indent),
        shared_ui_indented([self switch_for:PREF_PASSIVE_MODE_RULES title:@"Make a rule of each answer"],
                           shared_look_settings_indent),
        [self switch_for:PREF_BLOCK_MODE title:@"Block mode"],
        note(@"Blocks everything, whatever the rules say, but for what the allow list allows."),
    ];
}

/*
 * list_rows_for:path:title:text: — one list: its switch, and its file.
 *
 * Inputs:
 *   key     — the switch's PREF_ key
 *   path    — the field
 *   title   — the switch's words
 *   text    — what the list does
 *   buttons — receives the button that chooses a file
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
list_rows_for:(NSString *)key path:(NSTextField *)path title:(NSString *)title text:(NSString *)text
buttons:(NSMutableArray<NSButton *> *)buttons
{
    NSButton *choose = [NSButton buttonWithTitle:@"Choose…" target:self action:@selector(choose_list:)];

    choose.identifier = path.identifier;
    [buttons addObject:choose];
    path.placeholderString = @"A file, or an https:// address";
    path.lineBreakMode = NSLineBreakByTruncatingMiddle;
    path.target = self;
    path.action = @selector(list_changed:);
    path.cell.sendsActionOnEndEditing = YES;
    [path.widthAnchor constraintEqualToConstant:look_list_field_w].active = YES;
    return @[ [self switch_for:key title:title], note(text),
              shared_ui_indented(row(@[ path, choose ]), shared_look_settings_indent) ];
}

/*
 * list_rows — the block list, the allow list and the known threats.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
list_rows
{
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    NSArray<NSView *> *rows;

    _block_list = [NSTextField textFieldWithString:@""];
    _block_list.identifier = PREF_BLOCK_LIST;
    _allow_list = [NSTextField textFieldWithString:@""];
    _allow_list.identifier = PREF_ALLOW_LIST;
    rows = [[self list_rows_for:PREF_USE_BLOCK_LIST path:_block_list title:@"Block list"
                           text:@"No program connects to an address in it." buttons:buttons]
        arrayByAddingObjectsFromArray:[self list_rows_for:PREF_USE_ALLOW_LIST path:_allow_list title:@"Allow list"
                                                     text:@"Every program may connect to an address in it."
                                                  buttons:buttons]];
    _list_buttons = buttons;
    _warn = [NSButton checkboxWithTitle:@"Warn about known malicious addresses" target:self
                                 action:@selector(warn_clicked:)];
    _threat_status = shared_ui_note(@"", shared_settings_text_w() - shared_look_settings_indent);
    return [rows arrayByAddingObjectsFromArray:@[
        shared_ui_note(@"A list is a text file with a host name or an address on each line; lines that start with # "
                        "are skipped. One at an https:// address is read again every day.",
                       shared_settings_text_w()),
        _warn,
        note(@"A question about an address on a public list of them says so. The list is downloaded from AlienVault "
              "once a day and searched on this Mac: nothing about your connections is sent."),
        shared_ui_indented(_threat_status, shared_look_settings_indent),
        shared_ui_indented([NSButton buttonWithTitle:@"Update Now" target:self action:@selector(update_threats:)],
                           shared_look_settings_indent),
    ]];
}

/*
 * profile_rows — the profiles and what can be done with them.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
profile_rows
{
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];

    _profiles = [[SharedTable alloc] initWithFrame:NSZeroRect];
    _profiles.headerView = nil;
    _profiles.rowHeight = look_row_h;
    _profiles.style = NSTableViewStyleFullWidth;
    _profiles.dataSource = self;
    _profiles.delegate = self;
    _profiles.target = self;
    _profiles.doubleAction = @selector(use_profile:);
    [_profiles addTableColumn:column];
    scroll.documentView = _profiles;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSBezelBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:shared_look_settings_table_h].active = YES;
    _use_profile = [NSButton buttonWithTitle:@"Use" target:self action:@selector(use_profile:)];
    _delete_profile = [NSButton buttonWithTitle:@"Delete…" target:self action:@selector(delete_profile:)];
    _new_profile = [NSTextField textFieldWithString:@""];
    _new_profile.placeholderString = @"New profile";
    _new_profile.target = self;
    _new_profile.action = @selector(add_profile:);
    [_new_profile.widthAnchor constraintEqualToConstant:look_list_field_w / 2].active = YES;
    _add_profile = [NSButton buttonWithTitle:@"Add" target:self action:@selector(add_profile:)];
    return @[
        shared_ui_note(@"A profile has rules and settings of its own, for home or for a café. A new one starts with "
                        "the settings in use and only the rules macOS needs.", shared_settings_text_w()),
        scroll,
        row(@[ _use_profile, _delete_profile, shared_ui_spacer(), _new_profile, _add_profile ]),
    ];
}

/*
 * general_rows — the app itself.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
general_rows
{
    NSButton *uninstall = [NSButton buttonWithTitle:@"Uninstall…" target:self action:@selector(uninstall:)];

    _login = [NSButton checkboxWithTitle:@"Start " @SPARROW_APP_NAME " at login" target:self
                                  action:@selector(login_clicked:)];
    return @[
        _login,
        note(@"While it is not running nobody can be asked: a new connection is allowed, and gets a rule to look "
              "over later."),
        [self switch_for:PREF_NO_ICON_MODE title:@"Hide the menu bar icon"],
        note(@"Open " @SPARROW_APP_NAME " again to see its window."),
        [self switch_for:PREF_NO_VT_MODE title:@"No VirusTotal link in questions"],
        uninstall,
        note(@"Deletes the rules and settings and removes the network extension from macOS."),
    ];
}

/* ── What it shows ─────────────────────────────────────────────────────── */

/*
 * refresh — bring every control to what holds.
 */
- (void)
refresh
{
    BOOL on = _firewall.state == firewall_on;
    BOOL passive = [_firewall flag:PREF_PASSIVE_MODE];
    BOOL passive_blocks = [_firewall.preferences[PREF_PASSIVE_MODE_ACTION] integerValue] == PREF_PASSIVE_MODE_BLOCK;

    for (NSButton *box in _switches) {
        box.state = [_firewall flag:box.identifier] ? NSControlStateValueOn : NSControlStateValueOff;
        box.enabled = on && (passive || ![box.identifier isEqualToString:PREF_PASSIVE_MODE_RULES]);
    }
    shared_ui_select_radio(@[ _passive_allow, _passive_block ], passive_blocks ? _passive_block : _passive_allow);
    _passive_allow.enabled = _passive_block.enabled = on && passive;
    for (NSTextField *field in @[ _block_list, _allow_list ]) {
        if (field.currentEditor == nil) {   /* one that is typed in is left alone */
            field.stringValue = _firewall.preferences[field.identifier] ?: @"";
        }
        field.enabled = on;
    }
    for (NSButton *button in _list_buttons) {
        button.enabled = on;
    }
    [_profiles reloadData];
    _new_profile.enabled = _add_profile.enabled = on;
    [self refresh_profile_buttons];
    _login.state = shared_login_item_state();
    [self show_threats];
}

/*
 * show_threats — the list of known threats as it is.
 */
- (void)
show_threats
{
    _warn.state = _threats.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    _threat_status.stringValue = _threats.enabled ? [_threats status_text] : @"Not used.";
    [self fit];
}

/*
 * threats_changed: — a list was downloaded, or not.
 *
 * Inputs:
 *   notification — the list's
 */
- (void)
threats_changed:(NSNotification *)notification
{
    [self show_threats];
}

/*
 * refresh_profile_buttons — Use needs a profile not in use, Delete one that
 * is not the default.
 */
- (void)
refresh_profile_buttons
{
    BOOL on = _firewall.state == firewall_on;
    NSInteger row = _profiles.selectedRow;

    _use_profile.enabled = on && row >= 0 && ![self is_in_use:row];
    _delete_profile.enabled = on && row > 0;
}

/*
 * firewall_changed: — a setting may have changed.
 *
 * Inputs:
 *   notification — the firewall's
 */
- (void)
firewall_changed:(NSNotification *)notification
{
    [self refresh];
}

/*
 * section_shown: — see shared_settings.h.  The login item can be changed in
 * System Settings too.
 *
 * Inputs:
 *   ident — the section
 */
- (void)
section_shown:(NSString *)ident
{
    [self refresh];
}

/*
 * profile_at: — a row's profile.
 *
 * Inputs:
 *   row — the row
 *
 * Output:
 *   its name; nil for the first, the default one.
 */
- (NSString *)
profile_at:(NSInteger)row
{
    return row == 0 ? nil : _firewall.profiles[(NSUInteger)row - 1];
}

/*
 * is_in_use: — whether a row's profile is the one in use.
 *
 * Inputs:
 *   row — the row
 *
 * Output:
 *   YES if so.
 */
- (BOOL)
is_in_use:(NSInteger)row
{
    NSString *name = [self profile_at:row];

    return name == nil ? _firewall.profile == nil : [name isEqualToString:_firewall.profile];
}

/*
 * numberOfRowsInTableView: — the default profile and the others.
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
    return (NSInteger)_firewall.profiles.count + 1;
}

/*
 * tableView:viewForTableColumn:row: — a profile's name; the one in use says
 * so.
 *
 * Inputs:
 *   table  — the table
 *   column — its one column
 *   row    — the row
 *
 * Output:
 *   the cell.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    NSString *name = [self profile_at:row] ?: default_profile;
    NSTextField *label = [NSTextField labelWithString:[self is_in_use:row]
                                                          ? [name stringByAppendingString:@" (in use)"] : name];

    label.font = [NSFont systemFontOfSize:shared_look_ui_font];
    return label;
}

/*
 * tableViewSelectionDidChange: — another profile is selected.
 *
 * Inputs:
 *   notification — the table's
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)notification
{
    [self refresh_profile_buttons];
}

/* ── Its controls ──────────────────────────────────────────────────────── */

/*
 * switch_clicked: — a yes-or-no setting.  Passive and block mode exclude
 * each other.
 *
 * Inputs:
 *   sender — the box; its identifier is the setting's key
 */
- (void)
switch_clicked:(NSButton *)sender
{
    BOOL on = sender.state == NSControlStateValueOn;
    NSMutableDictionary *changes = [NSMutableDictionary dictionaryWithObject:@(on) forKey:sender.identifier];

    if (on && [sender.identifier isEqualToString:PREF_PASSIVE_MODE]) {
        changes[PREF_BLOCK_MODE] = @NO;
    } else if (on && [sender.identifier isEqualToString:PREF_BLOCK_MODE]) {
        changes[PREF_PASSIVE_MODE] = @NO;
    }
    [_firewall change:changes];
}

/*
 * passive_action_chosen: — what passive mode does with a connection.
 *
 * Inputs:
 *   sender — Allow or Block
 */
- (void)
passive_action_chosen:(NSButton *)sender
{
    shared_ui_select_radio(@[ _passive_allow, _passive_block ], sender);
    [_firewall change:@{
        PREF_PASSIVE_MODE_ACTION : @(sender == _passive_block ? PREF_PASSIVE_MODE_BLOCK : PREF_PASSIVE_MODE_ALLOW)
    }];
}

/*
 * list_changed: — a list's file or address was typed.
 *
 * Inputs:
 *   sender — the field; its identifier is the setting's key
 */
- (void)
list_changed:(NSTextField *)sender
{
    NSString *path = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];

    if (![path isEqualToString:_firewall.preferences[sender.identifier] ?: @""]) {
        [_firewall change:@{ sender.identifier : path }];
    }
}

/*
 * choose_list: — Choose…: pick a list's file.
 *
 * Inputs:
 *   sender — the button; its identifier is the setting's key
 */
- (void)
choose_list:(NSButton *)sender
{
    firewall *firewall = _firewall;
    NSString *key = sender.identifier;

    shared_ui_pick_path(SharedPickOpenFile, @"Choose the list", @"Choose", @[ UTTypeText ], nil, nil,
                        ^(NSString *path) {
        if (path != nil) {
            [firewall change:@{ key : path }];
        }
    });
}

/*
 * warn_clicked: — use the list of known threats, or not.
 *
 * Inputs:
 *   sender — the box
 */
- (void)
warn_clicked:(NSButton *)sender
{
    _threats.enabled = sender.state == NSControlStateValueOn;
}

/*
 * update_threats: — Update Now.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
update_threats:(id)sender
{
    if (_threats.enabled) {
        [_threats download];
    }
}

/*
 * finished: — what follows a change of profiles: a notice if it failed.
 *
 * Inputs:
 *   what — the notice's headline
 *
 * Output:
 *   a block for the firewall's answer.
 */
- (void (^)(BOOL))
finished:(NSString *)what
{
    return ^(BOOL ok) {
        if (!ok) {
            shared_ui_notice(self.window, what, @"The network extension could not do it.", nil);
        }
    };
}

/*
 * add_profile: — Add: a profile of the name typed, which is then in use.
 *
 * Inputs:
 *   sender — the button or the field
 */
- (void)
add_profile:(id)sender
{
    NSString *name = [_new_profile.stringValue stringByTrimmingCharactersInSet:
                                                   NSCharacterSet.whitespaceCharacterSet];
    NSString *problem = firewall_profile_problem(name, _firewall.profiles);

    if (problem != nil) {
        shared_ui_notice(self.window, @"The profile was not added", problem, nil);
        return;
    }
    _new_profile.stringValue = @"";
    [_firewall add_profile:name done:[self finished:@"The profile was not added"]];
}

/*
 * use_profile: — Use, or a double-click: switch to the selected profile.
 *
 * Inputs:
 *   sender — the button or the table
 */
- (void)
use_profile:(id)sender
{
    NSInteger row = _profiles.selectedRow;

    if (row >= 0 && _use_profile.enabled) {
        [_firewall use_profile:[self profile_at:row] done:[self finished:@"The profile is not in use"]];
    }
}

/*
 * delete_profile: — Delete…, after asking.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
delete_profile:(id)sender
{
    NSString *name = [self profile_at:_profiles.selectedRow];

    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Delete the profile “%@”?", name],
                      @"Its rules and settings are deleted.", @"Delete", YES, ^(BOOL confirmed) {
        if (confirmed) {
            [self->_firewall delete_profile:name done:[self finished:@"The profile was not deleted"]];
        }
    });
}

/*
 * login_clicked: — start at login, or not.
 *
 * Inputs:
 *   sender — the box
 */
- (void)
login_clicked:(NSButton *)sender
{
    shared_login_item_toggled(sender);
}

/*
 * uninstall: — Uninstall….
 *
 * Inputs:
 *   sender — the button
 */
- (void)
uninstall:(id)sender
{
    _uninstall();
}

@end
