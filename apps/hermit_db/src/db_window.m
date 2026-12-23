/*
 * db_window.m — the window under the menu bar item (see db_window.h).
 *
 * Specification: the Database section of the Notes app's Settings window
 * (settings_window.m at commit 4dd8d29), carried over control for control.
 */

#import "db_window.h"

#import <ServiceManagement/ServiceManagement.h>

#import "shared_look.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"
#include "vault_file.h"

#include <time.h>

/* The health light: a ● tinted green only for a check that ran and
 * passed, red for one that failed, grey otherwise.                         */
static NSString * const health_light = @"●";

/* What differs between the two databases in the words the window uses. */
typedef struct {
    NSString * __unsafe_unretained tab;            /* the switch's segment  */
    NSString * __unsafe_unretained holds;          /* the plate's third label */
    NSString * __unsafe_unretained update_tip;
    NSString * __unsafe_unretained restore_tip;
    NSString * __unsafe_unretained restore_warning; /* asked before one     */
} which_words;

static const which_words words_of[cdb_which_count] = {
    [cdb_shared] = {
        .tab        = @"Shared Data",
        .holds      = @"Data:",
        .update_tip = @"Re-read every line above: run PRAGMA integrity_check and PRAGMA foreign_key_check "
                       "against this database, then re-count its notes, tasks and tags and re-read its "
                       "size and SHA-256.",
        .restore_tip = @"Replace the database with a backup you choose.  The current database is "
                        "backed up first, then moved, untouched, into a pre-restore folder beside it.",
        .restore_warning =
            @"It replaces the database Notes, Tasks and Browser share: anything changed since then "
             "will not be in it.  The current database is backed up first, then moved, untouched, into a "
             "pre-restore folder beside it.\n\nQuit Notes, Tasks and Browser before you go on.",
    },
    [cdb_vault] = {
        .tab        = @"Vault",
        .holds      = @"Format:",
        .update_tip = @"Re-read every line above: check that the KeePass file is complete, from its header "
                       "to its end mark, whether Vault has verified these contents, and re-read its size "
                       "and SHA-256.  No password is needed: Vault verifies the contents when it unlocks "
                       "or saves the file.",
        .restore_tip = @"Replace the Vault database with a backup you choose.  The current file is kept in "
                        "the backup folder first.",
        .restore_warning =
            @"It replaces the Vault database: passwords saved since then will not be in it, and it opens "
             "with the master password it had at the time.  The current file is kept in the backup folder "
             "first.\n\nQuit Vault before you go on.",
    },
};

/* ── Small builders ─────────────────────────────────────────────────────── */

/*
 * plate_type — the plate's text at the status size (shared_look_status_font),
 * applied after the window's shared_ui_use_ui_font; the copy links keep
 * their own attributed titles.
 *
 * Inputs:
 *   root — the plate's grid, or a view inside it
 */
static void
plate_type(NSView *root)
{
    if ([root isKindOfClass:NSTextField.class]) {
        ((NSTextField *)root).font = [NSFont systemFontOfSize:shared_look_status_font];
    }
    for (NSView *v in root.subviews) {
        plate_type(v);
    }
}

/*
 * small_button — a small push button (the buttons sit under the lines
 * they act on, so they are quiet).
 *
 * Inputs:
 *   title  — its title
 *   target — the receiver
 *   action — the selector
 *
 * Output: the button.
 */
static NSButton *
small_button(NSString *title, id target, SEL action)
{
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    return button;
}

/*
 * row — views side by side.
 *
 * Inputs:
 *   views — the views
 *
 * Output: the stack.
 */
static NSStackView *
row(NSArray<NSView *> *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.spacing     = 6;
    return stack;
}

/*
 * trailing_row — views side by side at the row's right end, however wide
 * it is made.
 *
 * Inputs:
 *   views — the views
 *
 * Output: the stack.
 */
static NSStackView *
trailing_row(NSArray<NSView *> *views)
{
    NSStackView *stack = row(@[]);
    for (NSView *v in views) {
        [stack addView:v inGravity:NSStackViewGravityTrailing];
    }
    return stack;
}

/*
 * indented — a view moved right under its heading.
 *
 * Inputs:
 *   view  — the view
 *   inset — how far
 *
 * Output: a stack holding it.
 */
static NSStackView *
indented(NSView *view, CGFloat inset)
{
    NSStackView *stack = [NSStackView stackViewWithViews:@[view]];
    stack.edgeInsets = NSEdgeInsetsMake(0, inset, 0, 0);
    return stack;
}

/*
 * login_enabled — whether the app is registered to start at login
 * (SMAppService; the registration belongs to the bundle that made it).
 *
 * Output: YES when it is.
 */
static BOOL
login_enabled(void)
{
    return SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
}

/* ── The window ─────────────────────────────────────────────────────────── */

@interface cdb_window () <NSWindowDelegate>
@property (nonatomic, assign) cdb_service *service;
@property (nonatomic, assign) cdb_which    which;         /* the database shown    */
@property (nonatomic, strong) NSSegmentedControl *which_switch;
@property (nonatomic, strong) NSTextField *holds_label;   /* Data: or Format:      */
@property (nonatomic, strong) NSButton    *path_copy;
@property (nonatomic, strong) NSButton    *vault_choose;  /* the Vault database only */
@property (nonatomic, strong) NSButton    *vault_forget;
@property (nonatomic, strong) NSStackView *column;        /* everything, for its height */
@property (nonatomic, strong) NSTextField *led;
@property (nonatomic, strong) NSTextField *health;
@property (nonatomic, strong) NSTextField *db_path;
@property (nonatomic, strong) NSTextField *db_data;
@property (nonatomic, strong) NSTextField *db_size;
@property (nonatomic, strong) NSTextField *sha;
@property (nonatomic, strong) NSButton    *sha_copy;      /* copies the whole digest */
@property (nonatomic, copy)   NSString    *sha_full;
@property (nonatomic, strong) NSButton    *update;
@property (nonatomic, strong) NSButton    *backup_on;
@property (nonatomic, strong) NSTextField *interval;
@property (nonatomic, strong) NSStepper   *interval_step;
@property (nonatomic, strong) NSTextField *keep;
@property (nonatomic, strong) NSStepper   *keep_step;
@property (nonatomic, strong) NSTextField *backup_path;
@property (nonatomic, strong) NSButton    *backup_choose;
@property (nonatomic, strong) NSButton    *backup_now;
@property (nonatomic, strong) NSButton    *restore;
@property (nonatomic, strong) NSTextField *peers;         /* who has the file open  */
@property (nonatomic, strong) NSTextField *leftovers;     /* what a crash left      */
@property (nonatomic, strong) NSTimer     *peer_timer;    /* the scan while shown   */
@property (nonatomic, strong) NSButton    *login_box;
@property (nonatomic, strong) NSStackView *plate_box;     /* the plate and Update   */
@property (nonatomic, strong) NSBox       *plate;
@property (nonatomic, strong) NSGridView  *plate_grid;    /* the plate's lines      */
@property (nonatomic, strong) NSStackView *backup_buttons;
@end

@implementation cdb_window

/*
 * init_with_service: — see db_window.h.
 */
- (instancetype)
init_with_service:(cdb_service *)service
{
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered defer:NO];
    win.title              = @CDB_APP_NAME;
    win.releasedWhenClosed = NO;
    if (!(self = [super initWithWindow:win])) {
        return nil;
    }
    _service     = service;
    win.delegate = self;

    NSMutableArray<NSView *> *rows     = [NSMutableArray array];
    self.which_switch = [NSSegmentedControl segmentedControlWithLabels:@[words_of[cdb_shared].tab,
                                                                         words_of[cdb_vault].tab]
                                                          trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                target:self action:@selector(which_switched:)];
    self.which_switch.identifier      = @"which";
    self.which_switch.selectedSegment = self.which;
    [rows addObject:self.which_switch];
    NSMutableArray<NSView *> *headings = [NSMutableArray array];
    NSMutableArray<NSView *> *ends     = [NSMutableArray array];   /* last row of a section */
    [headings addObject:[self add_database:rows]];
    [ends addObject:rows.lastObject];
    [headings addObject:[self add_connections:rows]];
    [ends addObject:rows.lastObject];
    [headings addObject:[self add_launch:rows]];
    [ends addObject:rows.lastObject];

    NSStackView *stack = self.column = [NSStackView stackViewWithViews:rows];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment   = NSLayoutAttributeLeading;
    stack.spacing     = cdb_look_row_gap;
    stack.edgeInsets  = NSEdgeInsetsMake(cdb_look_margin_top, cdb_look_margin, cdb_look_margin, cdb_look_margin);
    [stack setCustomSpacing:cdb_look_switch_gap afterView:self.which_switch];
    [self.which_switch.centerXAnchor constraintEqualToAnchor:stack.centerXAnchor].active = YES;
    for (NSView *v in headings) {
        [stack setCustomSpacing:cdb_look_heading_gap afterView:v];
    }
    for (NSView *v in ends) {
        [stack setCustomSpacing:cdb_look_section_gap afterView:v];
    }
    [stack.widthAnchor constraintEqualToConstant:cdb_look_window_w].active = YES;
    [self.plate.widthAnchor constraintEqualToConstant:cdb_look_text_w].active = YES;
    /* The plate, Update and the backup buttons share the column's right
     * edge.                                                                */
    for (NSView *v in @[self.plate_box, self.backup_buttons]) {
        [v.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor
                                         constant:-stack.edgeInsets.right].active = YES;
    }

    shared_ui_use_ui_font(stack);
    plate_type(self.plate_grid);
    self.sha.font = [NSFont monospacedSystemFontOfSize:shared_look_status_font weight:NSFontWeightRegular];
    /* The digest arrives from a worker after the window is sized: the line
     * is as wide as its head…tail form from the start, so it cannot widen
     * the plate past the window.                                           */
    NSString *digest_form = [NSString stringWithFormat:@"%@…%@",
                             [@"" stringByPaddingToLength:cdb_look_sha_head withString:@"0" startingAtIndex:0],
                             [@"" stringByPaddingToLength:cdb_look_sha_tail withString:@"0" startingAtIndex:0]];
    NSTextField *digest_probe = [NSTextField labelWithString:digest_form];
    digest_probe.font = self.sha.font;
    [self.sha.widthAnchor constraintGreaterThanOrEqualToConstant:ceil(digest_probe.fittingSize.width)].active = YES;

    [self show_which:cdb_shared];    /* the path decides the plate's width  */
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
    [content addSubview:stack];
    shared_ui_pin_edges(stack, content);
    win.contentView = content;
    [self fit];
    [win center];
    return self;
}

/*
 * fit — size the window to its content, its top edge where it was: the
 * two databases' notes take different numbers of lines.
 */
- (void)
fit
{
    NSWindow *win = self.window;
    [self.column layoutSubtreeIfNeeded];
    NSRect frame = [win frameRectForContentRect:(NSRect){ NSZeroPoint, self.column.fittingSize }];
    frame.origin = NSMakePoint(NSMinX(win.frame), NSMaxY(win.frame) - NSHeight(frame));
    if (!NSEqualRects(frame, win.frame)) {
        [win setFrame:frame display:YES];
    }
}

/* ── Sections ─────────────────────────────────────────────────────────── */

/*
 * add_database: — the health plate and its Update button, then the
 * rotating backups.
 *
 * Inputs:
 *   rows — the column to append to
 *
 * Output: the section's heading.
 */
- (NSView *)
add_database:(NSMutableArray<NSView *> *)rows
{
    NSTextField *head = shared_ui_heading(@"Database");
    [rows addObject:head];

    self.led    = [NSTextField labelWithString:health_light];
    self.led.textColor = NSColor.tertiaryLabelColor;
    self.health = [NSTextField labelWithString:@""];
    self.health.identifier = @"health";
    self.db_path = [NSTextField wrappingLabelWithString:@""];
    self.db_path.selectable = YES;
    self.db_path.preferredMaxLayoutWidth = cdb_look_path_w;
    self.db_data = [NSTextField wrappingLabelWithString:@""];
    self.db_data.preferredMaxLayoutWidth = cdb_look_path_w;
    self.db_data.identifier = @"data";
    self.db_size = [NSTextField labelWithString:@""];
    self.sha      = [NSTextField labelWithString:@"—"];
    self.sha_copy = shared_ui_copy_link(self, @selector(copy_sha:));
    self.path_copy   = shared_ui_copy_link(self, @selector(copy_path:));
    self.holds_label = [NSTextField labelWithString:@""];
    self.db_path.identifier = @"path";

    NSArray<NSArray<NSView *> *> *cells = @[
        @[[NSTextField labelWithString:@"Health:"],           row(@[self.led, self.health])],
        @[[NSTextField labelWithString:@"Current database:"],
          row(@[self.db_path, self.path_copy])],
        @[self.holds_label,                                   self.db_data],
        @[[NSTextField labelWithString:@"Size on disk:"],     self.db_size],
        @[[NSTextField labelWithString:@"SHA-256:"],          row(@[self.sha, self.sha_copy])],
    ];
    NSGridView *grid = self.plate_grid = [NSGridView gridViewWithViews:cells];
    grid.rowSpacing    = cdb_look_plate_row_gap;
    grid.columnSpacing = cdb_look_plate_col_gap;
    grid.rowAlignment  = NSGridRowAlignmentFirstBaseline;
    grid.translatesAutoresizingMaskIntoConstraints = NO;

    NSBox *plate = self.plate = [[NSBox alloc] initWithFrame:NSZeroRect];
    plate.boxType            = NSBoxCustom;
    plate.fillColor          = NSColor.controlBackgroundColor;
    plate.borderColor        = NSColor.separatorColor;
    plate.borderWidth        = 1;
    plate.cornerRadius       = cdb_look_plate_radius;
    plate.contentViewMargins = NSMakeSize(cdb_look_plate_pad_h, cdb_look_plate_pad_v);
    plate.titlePosition      = NSNoTitle;
    [plate.contentView addSubview:grid];
    [NSLayoutConstraint activateConstraints:@[
        [grid.topAnchor      constraintEqualToAnchor:plate.contentView.topAnchor],
        [grid.bottomAnchor   constraintEqualToAnchor:plate.contentView.bottomAnchor],
        [grid.leadingAnchor  constraintEqualToAnchor:plate.contentView.leadingAnchor],
        [grid.trailingAnchor constraintLessThanOrEqualToAnchor:plate.contentView.trailingAnchor],
    ]];

    self.update = small_button(@"Update", self, @selector(update_health:));
    self.vault_choose = small_button(@"Choose Database…", self, @selector(choose_vault:));
    self.vault_choose.identifier = @"vault-choose";
    self.vault_choose.toolTip = @"Say which KeePass file is the Vault database.  It is left where it is.";
    self.vault_forget = small_button(@"Stop Managing", self, @selector(forget_vault:));
    self.vault_forget.identifier = @"vault-forget";
    self.vault_forget.toolTip = @"Stop checking and backing this file up.  The file and its backups stay.";
    NSStackView *plate_buttons = trailing_row(@[self.vault_forget, self.vault_choose, self.update]);
    NSStackView *plate_box = self.plate_box = [NSStackView stackViewWithViews:@[plate, plate_buttons]];
    plate_box.orientation = NSUserInterfaceLayoutOrientationVertical;
    plate_box.alignment   = NSLayoutAttributeTrailing;
    plate_box.spacing     = 5;
    plate_box.edgeInsets  = NSEdgeInsetsMake(0, cdb_look_indent, 0, 0);
    [rows addObject:plate_box];

    self.backup_on = [NSButton checkboxWithTitle:@"Back up both databases automatically" target:self
                                          action:@selector(backup_toggled:)];
    self.backup_on.toolTip = @"One schedule and one folder for the shared data and the Vault database, keeping "
                              "the most recent few of each.  Every copy is verified, and an unchanged Vault "
                              "database is not copied again.  Worth pointing at a disk INDEPENDENT of wherever "
                              "the databases live, so one mishap cannot take both.";
    [rows addObject:indented(self.backup_on, cdb_look_indent)];

    self.interval = [self number_field:SHARED_SETTING_BACKUP_INTERVAL_MIN
                                   min:0 max:SHARED_BACKUP_INTERVAL_MIN_MAX
                                  step:SHARED_BACKUP_INTERVAL_MIN_STEP stepper:&_interval_step];
    self.interval.toolTip = @"Minutes between backups.  0 backs up only when you press Back Up Now.";
    self.keep = [self number_field:SHARED_SETTING_BACKUP_KEEP
                               min:SHARED_BACKUP_KEEP_MIN max:SHARED_BACKUP_KEEP_MAX step:1
                           stepper:&_keep_step];
    self.keep.toolTip = @"How many backups of each database to retain.  The oldest are removed once a NEW backup has "
                         "been verified, never before.";
    [rows addObject:indented(row(@[[NSTextField labelWithString:@"Every"], self.interval, self.interval_step,
                                   [NSTextField labelWithString:@"minutes, keeping"], self.keep, self.keep_step,
                                   [NSTextField labelWithString:@"of each"]]), cdb_look_indent)];

    self.backup_path = shared_ui_note(@"", cdb_look_text_w);
    self.backup_path.identifier = @"backup-path";
    [rows addObject:indented(self.backup_path, cdb_look_indent)];
    self.backup_choose = small_button(@"Change Folder…", self, @selector(choose_backup_folder:));
    self.backup_now    = small_button(@"Back Up Now", self, @selector(backup_now:));
    self.restore       = small_button(@"Restore\u2026", self, @selector(restore_from_backup:));
    self.restore.identifier = @"restore";
    self.backup_buttons = trailing_row(@[self.backup_choose, self.restore, self.backup_now]);
    [rows addObject:self.backup_buttons];
    return head;
}

/*
 * number_field:min:max:step:stepper: — a small number field with its
 * stepper, for one integer backup setting; either writes the setting, and
 * refresh_backup shows it.
 *
 * Inputs:
 *   key      — the shared_settings key
 *   min, max — the range (the field clamps to it)
 *   step     — the stepper's increment
 *   stepper  — receives the stepper
 *
 * Output: the field (its identifier is the key).
 */
- (NSTextField *)
number_field:(const char *)key min:(int)min max:(int)max step:(int)step
     stepper:(NSStepper * __strong *)stepper
{
    NSNumberFormatter *fmt = [[NSNumberFormatter alloc] init];
    fmt.minimum      = @(min);
    fmt.maximum      = @(max);
    fmt.allowsFloats = NO;
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.formatter    = fmt;
    field.identifier   = @(key);
    field.alignment    = NSTextAlignmentRight;
    field.target       = self;
    field.action       = @selector(number_changed:);
    [field.widthAnchor constraintEqualToConstant:cdb_look_number_w].active = YES;
    NSStepper *s = [[NSStepper alloc] initWithFrame:NSZeroRect];
    s.minValue     = min;
    s.maxValue     = max;
    s.increment    = step;
    s.identifier   = @(key);
    s.target       = self;
    s.action       = @selector(number_changed:);
    *stepper = s;
    return field;
}

/*
 * add_connections: — who has the database open, and what a crash left.
 * A connection does not outlive its process, so the first line is the
 * whole truth about who is connected; the second names what CAN be left
 * behind — log content, a backup claim, an unfinished backup folder — and
 * is hidden when nothing is.
 *
 * Inputs:
 *   rows — the column to append to
 *
 * Output: the section's heading.
 */
- (NSView *)
add_connections:(NSMutableArray<NSView *> *)rows
{
    NSTextField *head = shared_ui_heading(@"Connections");
    [rows addObject:head];
    self.peers = shared_ui_note(@"", cdb_look_text_w);
    self.peers.identifier = @"peers";
    self.peers.textColor  = NSColor.labelColor;
    self.peers.toolTip = @"Every process of yours that has the database file, or its write-ahead log, "
                          "open right now, found by looking through their open files.  A crashed app "
                          "is never listed: macOS closes its files and releases its locks.";
    self.leftovers = shared_ui_note(@"", cdb_look_text_w);
    self.leftovers.identifier = @"leftovers";
    /* One row, so the gap after the section stays when the second line is hidden. */
    NSStackView *lines = [NSStackView stackViewWithViews:@[self.peers, self.leftovers]];
    lines.orientation = NSUserInterfaceLayoutOrientationVertical;
    lines.alignment   = NSLayoutAttributeLeading;
    lines.spacing     = cdb_look_row_gap;
    [rows addObject:indented(lines, cdb_look_indent)];
    return head;
}

/*
 * add_launch: — whether the app starts at login.  A daemon that makes the
 * backups is no use when it is not running, so the switch sits here, in
 * the window, not only in the menu.
 *
 * Inputs:
 *   rows — the column to append to
 *
 * Output: the section's heading.
 */
- (NSView *)
add_launch:(NSMutableArray<NSView *> *)rows
{
    NSTextField *head = shared_ui_heading(@"Launch");
    [rows addObject:head];
    self.login_box = [NSButton checkboxWithTitle:@"Start " @CDB_APP_NAME @" at login" target:self
                                          action:@selector(login_toggled:)];
    self.login_box.identifier = @"login";
    self.login_box.toolTip = @"Backups and the daily integrity check happen only while " @CDB_APP_NAME
                              @" is running.  This registers it as a login item (System Settings ▸ "
                              @"General ▸ Login Items lists it).";
    [rows addObject:indented(self.login_box, cdb_look_indent)];
    return head;
}

/* ── Refreshing ───────────────────────────────────────────────────────── */

/*
 * refresh — see db_window.h.
 */
- (void)
refresh
{
    self.login_box.state = login_enabled() ? NSControlStateValueOn : NSControlStateValueOff;
    BOOL vault   = self.which == cdb_vault;
    BOOL managed = cdb_service_path(self.service, self.which) != NULL;
    BOOL busy    = [self busy];
    self.vault_choose.hidden  = !vault;
    self.vault_forget.hidden  = !vault || !managed;
    self.vault_choose.enabled = self.vault_forget.enabled = !busy && cdb_service_db(self.service) != NULL;
    self.path_copy.hidden     = !managed;
    if (cdb_service_db(self.service) == NULL || cdb_service_restoring(self.service, self.which)) {
        [self refresh_closed];
    } else if (!managed) {
        [self refresh_unmanaged];
    } else {
        [self refresh_plate];
        [self refresh_backup];
        [self refresh_connections];
    }
    [self fit];
}

/*
 * busy — whether a pass over the database shown is running, so that no
 * restore, and no other file, can take its place now.
 *
 * Output: YES while one is.
 */
- (BOOL)
busy
{
    cdb_service *s = self.service;
    return cdb_service_checking(s, self.which) || cdb_service_probing(s, self.which) ||
           cdb_service_backing_up(s, self.which) || cdb_service_restoring(s, self.which);
}

/*
 * show_which: — see db_window.h.
 */
- (void)
show_which:(cdb_which)which
{
    self.which                        = which;
    self.which_switch.selectedSegment = which;
    self.holds_label.stringValue      = words_of[which].holds;
    self.update.toolTip               = words_of[which].update_tip;
    self.restore.toolTip              = words_of[which].restore_tip;
    [self refresh];
}

/*
 * which_switched: — the switch at the top: the other database, its size,
 * digest and connections read again.
 *
 * Inputs:
 *   sender — the switch
 */
- (void)
which_switched:(NSSegmentedControl *)sender
{
    [self show_which:(cdb_which)sender.selectedSegment];
    cdb_service_probe(self.service, self.which);
    [self scan_peers:nil];
}

/*
 * refresh_blank:path:note: — the window when there is no open database to
 * tell of: the plate's facts are dashes and every control that would read
 * or write it is off.
 *
 * Inputs:
 *   health — the health line
 *   path   — the path line
 *   note   — the line under the backup controls
 */
- (void)
refresh_blank:(NSString *)health path:(NSString *)path note:(NSString *)note
{
    self.led.textColor       = NSColor.tertiaryLabelColor;
    self.health.stringValue  = health;
    self.health.toolTip      = nil;
    self.db_path.stringValue = path;
    self.db_data.stringValue = @"\u2014";
    self.db_size.stringValue = @"\u2014";
    [self show_sha:nil];
    for (NSControl *c in @[self.update, self.backup_on, self.interval, self.interval_step, self.keep,
                           self.keep_step, self.backup_choose, self.backup_now, self.restore]) {
        c.enabled = NO;
    }
    self.backup_path.stringValue = note;
    self.leftovers.stringValue   = @"";
}

/*
 * refresh_closed — the window while a restore of the database shown runs,
 * or while the shared database, which holds the settings of both, is
 * closed (its restore, or it would not open again).
 */
- (void)
refresh_closed
{
    cdb_service *s         = self.service;
    BOOL         restoring = cdb_service_restoring(s, cdb_shared) || cdb_service_restoring(s, self.which);
    const char  *path      = cdb_service_path(s, self.which);
    [self refresh_blank:restoring ? @"Restoring\u2026" : @"Closed"
                   path:path != NULL ? @(path) : @"\u2014"
                   note:restoring ? @"The database is closed until the restore ends."
                                  : @"The database is closed: quit " @CDB_APP_NAME @" and start it again."];
}

/*
 * refresh_unmanaged — the Vault database's side before one is chosen, or
 * while the first is being read.
 */
- (void)
refresh_unmanaged
{
    BOOL reading = cdb_service_checking(self.service, self.which);
    [self refresh_blank:reading ? @"Checking\u2026" : @"Not managed"
                   path:@"None chosen yet"
                   note:@"Choose the KeePass file (.kdbx) Vault opens to have it checked and backed up.  It is "
                         "left where it is, and no password is needed."];
    self.peers.stringValue = @"\u2014";
}

/*
 * refresh_plate — every line of the health plate from the service: the
 * verdict as recorded (never run here), the file, its counts, and the
 * size and digest of the last probe.
 */
- (void)
refresh_plate
{
    cdb_service *s   = self.service;
    cdb_which    which   = self.which;
    char        *summary = NULL;
    char        *detail  = NULL;
    int light = cdb_health_words(cdb_service_health(s, which), cdb_service_checking(s, which),
                                 (int64_t)time(NULL), &summary, &detail);
    self.led.textColor      = light > 0 ? NSColor.systemGreenColor
                            : light < 0 ? NSColor.systemRedColor : NSColor.tertiaryLabelColor;
    self.health.stringValue = summary != NULL ? @(summary) : @"";
    self.health.toolTip     = detail != NULL ? @(detail) : nil;
    free(summary);
    free(detail);
    self.update.enabled      = !cdb_service_checking(s, which);
    self.db_path.stringValue = @(cdb_service_path(s, which));

    if (which == cdb_vault) {
        const char *format = cdb_service_format(s, which);
        self.db_data.stringValue = format != NULL ? @(format) : @"\u2014";
    } else {
        cdb_totals totals;
        cdb_totals_read(cdb_service_db(s), &totals, NULL);
        self.db_data.stringValue = [NSString stringWithFormat:@"%lld note%s, %lld task%s, %lld tag%s",
                                    (long long)totals.notes, totals.notes == 1 ? "" : "s",
                                    (long long)totals.tasks, totals.tasks == 1 ? "" : "s",
                                    (long long)totals.tags,  totals.tags  == 1 ? "" : "s"];
    }

    if (cdb_service_probing(s, which)) {
        self.db_size.stringValue = @"…";
        self.sha.stringValue     = @"…";
        self.sha_copy.enabled    = NO;
        return;
    }
    int64_t size = cdb_service_file_size(s, which);
    self.db_size.stringValue = size >= 0 ? shared_ui_format_bytes(size) : @"unknown";
    const char *sha = cdb_service_sha256(s, which);
    [self show_sha:sha != NULL ? @(sha) : nil];
}

/*
 * show_sha: — the digest line of the plate: its head and tail, the whole
 * of it in the tooltip and on a click.
 *
 * Inputs:
 *   full — the hex digest; nil when the file could not be read
 */
- (void)
show_sha:(NSString *)full
{
    self.sha_full = full;
    if (self.sha_full.length > cdb_look_sha_head + cdb_look_sha_tail) {
        self.sha.stringValue  = [NSString stringWithFormat:@"%@…%@",
                                 [self.sha_full substringToIndex:cdb_look_sha_head],
                                 [self.sha_full substringFromIndex:self.sha_full.length - cdb_look_sha_tail]];
        self.sha.toolTip      = [NSString stringWithFormat:@"%@\n\nThe file as it stands.  A database in use "
                                 "changes with the next edit, so this moves.", self.sha_full];
        self.sha_copy.enabled = YES;
    } else {
        self.sha.stringValue  = @"—";
        self.sha.toolTip      = @"The database file could not be read.";
        self.sha_copy.enabled = NO;
    }
}

/*
 * refresh_backup — the backup controls follow the master switch, and the
 * folder line names where backups land, with a warning when that folder
 * goes with the database's, and what the last pass did
 * (cdb_last_backup_words).
 */
- (void)
refresh_backup
{
    cdb_service *s  = self.service;
    shared_db   *db = cdb_service_db(s);
    BOOL on = cdb_policy_value(db, SHARED_SETTING_BACKUP_ENABLED) != 0;
    self.backup_on.state   = on ? NSControlStateValueOn : NSControlStateValueOff;
    self.backup_on.enabled = YES;
    [self show_number:SHARED_SETTING_BACKUP_INTERVAL_MIN in:self.interval stepper:self.interval_step];
    [self show_number:SHARED_SETTING_BACKUP_KEEP in:self.keep stepper:self.keep_step];
    for (NSControl *c in @[self.interval, self.interval_step, self.keep, self.keep_step, self.backup_choose]) {
        c.enabled = on;
    }
    self.backup_now.enabled = on && !cdb_service_backing_up(s, cdb_shared) && !cdb_service_backing_up(s, cdb_vault);
    self.restore.enabled    = ![self busy];

    char *why = NULL;
    char *dir = shared_db_backup_dir(db, &why);
    if (dir == NULL) {
        self.backup_path.stringValue = [NSString stringWithFormat:@"No backup folder: %@",
                                        why != NULL ? @(why) : @"unknown error"];
        free(why);
        return;
    }
    NSString *db_dir = @(cdb_service_path(s, self.which)).stringByDeletingLastPathComponent;
    NSString *text   = cdb_path_inside(dir, db_dir.fileSystemRepresentation)
        ? [NSString stringWithFormat:@"Backing up to %s\n⚠ alongside the database — change it to "
                                      "survive losing that folder", dir]
        : [NSString stringWithFormat:@"Backing up to %s", dir];
    free(dir);
    char *last = cdb_last_backup_words(db, self.which, (int64_t)time(NULL));
    text = [text stringByAppendingFormat:@"\n%s", last];
    free(last);
    self.backup_path.stringValue = text;
}

/*
 * show_number:in:stepper: — one backup setting, in
 * its field and stepper, unless it is being typed into.
 *
 * Inputs:
 *   key     — the setting
 *   field   — its field
 *   stepper — its stepper
 */
- (void)
show_number:(const char *)key in:(NSTextField *)field stepper:(NSStepper *)stepper
{
    if (field.currentEditor == nil) {
        field.integerValue   = cdb_policy_value(cdb_service_db(self.service), key);
        stepper.integerValue = field.integerValue;
    }
}

/*
 * refresh_connections — who has the database open, from the last scan,
 * and what a crash left behind, read now.
 */
- (void)
refresh_connections
{
    cdb_service     *s     = self.service;
    size_t           count = 0;
    const cdb_peer  *peers = cdb_service_peers(s, self.which, &count);
    if (peers == NULL && cdb_service_scanning(s, self.which)) {
        self.peers.stringValue = @"Looking for apps with the database open\u2026";
    } else {
        char *who = cdb_peers_words(peers, count);
        self.peers.stringValue = @(who);
        free(who);
    }

    cdb_leftovers left;
    int64_t       now = (int64_t)time(NULL);
    cdb_leftovers_read(cdb_service_db(s), self.which, cdb_service_path(s, self.which), now, &left);
    char *text = cdb_leftovers_words(&left, cdb_service_backing_up(s, self.which), now);
    self.leftovers.stringValue = @(text);
    self.leftovers.hidden      = text[0] == '\0';
    free(text);
}

/*
 * show_below: — see db_window.h.
 */
- (void)
show_below:(NSView *)anchor
{
    NSWindow *win = self.window;
    if (anchor != nil && anchor.window != nil) {
        NSRect item    = [anchor.window convertRectToScreen:[anchor convertRect:anchor.bounds toView:nil]];
        NSRect visible = (anchor.window.screen ?: NSScreen.mainScreen).visibleFrame;
        NSSize size    = win.frame.size;
        CGFloat x = MAX(NSMinX(visible), MIN(NSMaxX(item) - size.width, NSMaxX(visible) - size.width));
        CGFloat y = MAX(NSMinY(visible) + size.height, NSMinY(item) - cdb_look_below_item);
        [win setFrameTopLeftPoint:NSMakePoint(x, y)];
    }
    [self refresh];
    cdb_service_probe(self.service, self.which);
    [self scan_peers:nil];
    if (self.peer_timer == nil) {
        self.peer_timer = [NSTimer scheduledTimerWithTimeInterval:cdb_look_peer_scan_s target:self
                                                         selector:@selector(scan_peers:) userInfo:nil
                                                          repeats:YES];
    }
    [NSApp activate];
    [self showWindow:nil];
    [win makeKeyAndOrderFront:nil];
}

/*
 * scan_peers: — the scan for the processes holding the database open,
 * while anything of the window can be seen; the list lands through the
 * service's state_changed.
 *
 * Inputs:
 *   sender — the timer, or nil
 */
- (void)
scan_peers:(id)sender
{
    if (sender == nil || (self.window.occlusionState & NSWindowOcclusionStateVisible)) {
        cdb_service_scan_peers(self.service, self.which);
    }
}

/*
 * windowWillClose: — the window is going: the scan stops with it.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowWillClose:(NSNotification *)note
{
    [self.peer_timer invalidate];
    self.peer_timer = nil;
}

/* ── Actions ──────────────────────────────────────────────────────────── */

/*
 * update_health: — Update: the integrity check on a worker (its verdict
 * lands on the plate, problems in a tool panel) and the probe of the
 * file; the plate shows "Checking…" meanwhile.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
update_health:(id)sender
{
    cdb_service_check_now(self.service, self.which);
}

/*
 * copy_sha: — the full digest onto the clipboard.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
copy_sha:(id)sender
{
    if (self.sha_full == nil) {
        return;
    }
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:self.sha_full forType:NSPasteboardTypeString];
}

/*
 * copy_path: — the plate's "copy" beside the path: the database's path
 * to the clipboard.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
copy_path:(id)sender
{
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:@(cdb_service_path(self.service, self.which)) forType:NSPasteboardTypeString];
}

/*
 * store_policy:value: — write one backup-policy integer to shared_settings;
 * a failure is said in a tool panel.
 *
 * Inputs:
 *   key   — SHARED_SETTING_BACKUP_ENABLED, _INTERVAL_MIN or _KEEP
 *   value — the new value
 */
- (void)
store_policy:(const char *)key value:(int64_t)value
{
    char *why = NULL;                /* the module's message                */
    if (cdb_policy_store(cdb_service_db(self.service), key, value, &why) != 0) {
        shared_ui_notice(self.window, @"The backup setting was not saved",
                         [NSString stringWithFormat:@"Could not store %s: %s", key,
                          why != NULL ? why : "unknown error"], nil);
    }
    free(why);
}

/*
 * backup_toggled: — the backup switch, written to shared_settings (the
 * poll reads it there).
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
backup_toggled:(NSButton *)sender
{
    [self store_policy:SHARED_SETTING_BACKUP_ENABLED value:sender.state == NSControlStateValueOn ? 1 : 0];
    [self refresh];
}

/*
 * number_changed: — the interval or retention field or stepper: the pair
 * agree and the value is written to shared_settings.
 *
 * Inputs:
 *   sender — the field or stepper (identifier = key)
 */
- (void)
number_changed:(NSControl *)sender
{
    BOOL         is_interval = [sender.identifier isEqualToString:@SHARED_SETTING_BACKUP_INTERVAL_MIN];
    NSTextField *field       = is_interval ? self.interval : self.keep;
    NSStepper   *stepper     = is_interval ? self.interval_step : self.keep_step;
    NSInteger    value       = MAX((NSInteger)stepper.minValue,
                                   MIN((NSInteger)stepper.maxValue, sender.integerValue));
    field.integerValue   = value;
    stepper.integerValue = value;
    [self store_policy:sender.identifier.UTF8String value:value];
}

/*
 * choose_backup_folder: — pick where backups go, starting where they go
 * now, and store it (a refused folder is reported in a tool panel).
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
choose_backup_folder:(id)sender
{
    char     *dir_c = shared_db_backup_dir(cdb_service_db(self.service), NULL);
    NSString *dir   = dir_c != NULL ? @(dir_c) : nil;
    free(dir_c);
    __weak cdb_window *ws = self;
    shared_ui_pick_path(SharedPickFolder, @"Choose Backup Folder", @"Select", nil, dir, nil, ^(NSString *path) {
        cdb_window *s = ws;
        if (path == nil || s == nil) {
            return;
        }
        char *why = NULL;            /* the module's reason for refusing it */
        if (shared_db_set_backup_dir(cdb_service_db(s.service), path.fileSystemRepresentation, &why) != 0) {
            shared_ui_notice(s.window, @"That folder cannot be used", why != NULL ? @(why) : @"Unknown error.", nil);
            free(why);
        }
        [s refresh];
    });
}

/*
 * backup_now: — a backup pass of each database; the backup line shows it when it lands,
 * a failure also comes up in a tool panel.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
backup_now:(id)sender
{
    cdb_service_backup_now(self.service);
    [self refresh];
}

/*
 * choose_vault: — Choose Database…: pick the KeePass file, starting in the
 * folder of the one Vault opened last, and have the service take it on.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
choose_vault:(id)sender
{
    const char *now  = cdb_service_path(self.service, cdb_vault);
    NSString   *file = now != NULL ? @(now) : nil;
    if (file == nil) {
        NSString *last = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("LastDatabasePath"),
                                                                     CFSTR(CDB_VAULT_BUNDLE_ID)));
        file = [last isKindOfClass:NSString.class] ? [NSURL URLWithString:last].path : nil;
    }
    __weak cdb_window *ws = self;
    shared_ui_pick_path(SharedPickOpenFile, @"Choose the KeePass file (.kdbx) Vault opens", @"Choose", nil,
                        file.stringByDeletingLastPathComponent, nil, ^(NSString *path) {
        cdb_window *s = ws;
        if (path != nil && s != nil) {
            cdb_service_set_vault(s.service, path.fileSystemRepresentation);
        }
    });
}

/*
 * forget_vault: — Stop Managing, after asking.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
forget_vault:(id)sender
{
    __weak cdb_window *ws = self;
    shared_ui_confirm(self.window, @"Stop managing the Vault database?",
                      @"It is no longer checked or backed up.  The file and the backups made so far stay "
                       "where they are.", @"Stop Managing", NO, ^(BOOL confirmed) {
        cdb_window *s = ws;
        if (confirmed && s != nil) {
            cdb_service_set_vault(s.service, NULL);
        }
    });
}

/*
 * restore_from_backup: — see db_window.h.
 */
- (void)
restore_from_backup:(id)sender
{
    char     *dir_c = shared_db_backup_dir(cdb_service_db(self.service), NULL);
    NSString *dir   = dir_c != NULL ? @(dir_c) : nil;
    free(dir_c);
    __weak cdb_window *ws = self;
    shared_ui_pick_path(SharedPickOpenFile, @"Choose the backup to restore: the shared data, the Vault "
                                             "database or the apps\u2019 files", @"Choose", nil, dir,
                        nil, ^(NSString *path) {
        cdb_window *s = ws;
        if (path != nil && s != nil) {
            [s inspect_backup:path];
        }
    });
}

/*
 * inspect_backup: — read, on a worker, what a chosen file is a backup of
 * and, for a Vault one, what is known of its contents; then ask, on the
 * side it belongs to.
 *
 * Inputs:
 *   path — the chosen file
 */
- (void)
inspect_backup:(NSString *)path
{
    __weak cdb_window *ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        cdb_backup_kind kind  = cdb_kind_of_backup(path.fileSystemRepresentation);
        char           *words = kind == cdb_kind_vault
            ? vault_backup_words(path.fileSystemRepresentation, (int64_t)time(NULL)) : NULL;
        NSString *about = words != NULL ? [@(words) stringByAppendingString:@"  "] : @"";
        free(words);
        dispatch_async(dispatch_get_main_queue(), ^{
            cdb_window *s = ws;
            if (s == nil) {
                return;
            }
            if (kind == cdb_kind_files) {
                [s confirm_restore_files:path];
            } else if (kind == cdb_kind_none || (kind == cdb_kind_vault && cdb_service_path(s.service, cdb_vault) == NULL)) {
                shared_ui_notice(s.window, @"This file cannot be restored", kind == cdb_kind_vault
                    ? @"It is a KeePass database, but none is managed here yet: choose yours on the Vault side first."
                    : @"It is not a backup of the shared data, the Vault database or the apps\u2019 files.", nil);
            } else {
                cdb_which which = kind == cdb_kind_vault ? cdb_vault : cdb_shared;
                [s show_which:which];
                [s confirm_restore:path of:which about:about];
            }
        });
    });
}

/*
 * confirm_restore_files: — ask before putting the apps' files back.
 *
 * Inputs:
 *   path — the chosen archive
 */
- (void)
confirm_restore_files:(NSString *)path
{
    __weak cdb_window *ws = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Restore %@?", path.lastPathComponent],
                      @"It puts back the settings of Notes and Tasks and Browser\u2019s open tabs, downloads list and "
                       "plugins.  The ones there now are moved into a pre-restore folder beside the database."
                       "\n\nQuit Notes, Tasks and Browser before you go on.", @"Restore", YES, ^(BOOL confirmed) {
        cdb_window *s = ws;
        if (confirmed && s != nil) {
            cdb_service_restore_files(s.service, path.fileSystemRepresentation);
        }
    });
}

/*
 * confirm_restore:of:about: — ask before replacing a database with `path`,
 * saying when the copy was made, what is lost, what is kept and which
 * apps must be quit; on Restore, start it (the plate shows Restoring…
 * and then the check of what is there; a failure comes up in a tool
 * panel).
 *
 * Inputs:
 *   path  — the chosen file
 *   which — the database to replace
 *   about — what is known of the copy's contents, or empty
 */
- (void)
confirm_restore:(NSString *)path of:(cdb_which)which about:(NSString *)about
{
    NSDate   *made = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate;
    NSString *when = made != nil
        ? [NSString stringWithFormat:@"This copy was made %@.  ",
           shared_ui_format_date((int64_t)made.timeIntervalSince1970, @"MMM d, y 'at' HH:mm")]
        : @"";
    NSString *message = [NSString stringWithFormat:@"%@%@%@", when, about, words_of[which].restore_warning];
    __weak cdb_window *ws = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Restore %@?", path.lastPathComponent],
                      message, @"Restore", YES, ^(BOOL confirmed) {
        cdb_window *s = ws;
        if (confirmed && s != nil) {
            cdb_service_restore(s.service, which, path.fileSystemRepresentation);
            [s refresh];
        }
    });
}

/*
 * login_toggled: — register or unregister the app as a login item.  A
 * refusal (macOS asks the user to allow it under System Settings the
 * first time, or the bundle moved) is shown and the box put back.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
login_toggled:(NSButton *)sender
{
    NSError *error = nil;
    BOOL     on    = sender.state == NSControlStateValueOn;
    BOOL     ok    = on ? [SMAppService.mainAppService registerAndReturnError:&error]
                        : [SMAppService.mainAppService unregisterAndReturnError:&error];
    if (!ok) {
        shared_ui_notice(self.window, on ? @"Could not add the login item" : @"Could not remove the login item",
                         error.localizedDescription, nil);
    }
    sender.state = login_enabled() ? NSControlStateValueOn : NSControlStateValueOff;
}

@end
