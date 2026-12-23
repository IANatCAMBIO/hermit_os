/*
 * db_window.m — the window under the menu bar item (see db_window.h).
 *
 * Specification: the Database section of the Notes app's Settings window
 * (settings_window.m at commit 4dd8d29), carried over control for control.
 */

#import "db_window.h"

#import "shared_commands.h"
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
    NSString * __unsafe_unretained restore_warning; /* asked before one     */
} which_words;

static const which_words words_of[cdb_which_count] = {
    [cdb_shared] = {
        .tab        = @"Shared Data",
        .holds      = @"Data:",
        .restore_warning =
            @"It replaces the database Notes, Tasks and Browser share: anything changed since then "
             "will not be in it.  The current database is backed up first, then moved, untouched, into a "
             "pre-restore folder beside it.\n\nQuit Notes, Tasks and Browser before you go on.",
    },
    [cdb_vault] = {
        .tab        = @"Vault",
        .holds      = @"Format:",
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
 * small_button — a small push button (Vault's sit under the lines they act
 * on, so they are quiet).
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

/* ── The window ─────────────────────────────────────────────────────────── */

@interface cdb_window () <NSWindowDelegate, NSToolbarDelegate>
@property (nonatomic, assign) cdb_service *service;
@property (nonatomic, assign) cdb_which    which;         /* the database shown    */
@property (nonatomic, strong) NSSegmentedControl *which_switch;
@property (nonatomic, strong) NSTextField *holds_label;   /* Data: or Format:      */
@property (nonatomic, strong) NSButton    *path_copy;
@property (nonatomic, strong) NSButton    *vault_choose;  /* the Vault database only */
@property (nonatomic, strong) NSButton    *vault_forget;
@property (nonatomic, strong) NSStackView *column;        /* everything, for its height */
@property (nonatomic, assign) CGFloat      fitted_w;      /* the window's, when last fitted */
@property (nonatomic, strong) NSTextField *led;
@property (nonatomic, strong) NSTextField *health;
@property (nonatomic, strong) NSTextField *db_path;
@property (nonatomic, strong) NSTextField *db_data;
@property (nonatomic, strong) NSTextField *db_size;
@property (nonatomic, strong) NSTextField *sha;
@property (nonatomic, strong) NSButton    *sha_copy;      /* copies the whole digest */
@property (nonatomic, copy)   NSString    *sha_full;
@property (nonatomic, strong) NSTextField *backup_path;
@property (nonatomic, strong) NSTextField *peers;         /* who has the file open  */
@property (nonatomic, strong) NSTextField *leftovers;     /* what a crash left      */
@property (nonatomic, strong) NSTimer     *peer_timer;    /* the scan while shown   */
@property (nonatomic, strong) NSStackView *plate_box;     /* the plate and Vault's buttons */
@property (nonatomic, strong) NSGridView  *plate_grid;    /* the plate's lines      */
@end

@implementation cdb_window

/*
 * init_with_service: — see db_window.h.
 */
- (instancetype)
init_with_service:(cdb_service *)service
{
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered defer:NO];
    win.title              = @CDB_APP_NAME;
    win.releasedWhenClosed = NO;
    if (!(self = [super initWithWindow:win])) {
        return nil;
    }
    _service     = service;

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"database"];
    toolbar.delegate                = self;
    toolbar.displayMode             = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    win.toolbarStyle = NSWindowToolbarStyleExpanded;
    win.toolbar      = toolbar;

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
    [headings addObject:[self add_backups:rows]];
    [ends addObject:rows.lastObject];
    [headings addObject:[self add_connections:rows]];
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
    [stack.widthAnchor constraintGreaterThanOrEqualToConstant:cdb_look_window_w].active = YES;
    [self.plate_box.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor
                                                  constant:-stack.edgeInsets.right].active = YES;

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
    win.delegate    = self;          /* from now on a resize wraps the text  */
    [self fit];
    [win center];
    return self;
}

/*
 * fit — wrap the text at the window's width and give the window the height
 * that takes, its top edge where it was.  Only the width is the user's: a
 * long path fits on one line in a wider window.
 */
- (void)
fit
{
    NSWindow *win   = self.window;
    CGFloat   width = MAX(NSWidth(win.contentLayoutRect), cdb_look_window_w);
    CGFloat   extra = width - cdb_look_window_w;
    for (NSTextField *field in @[self.db_path, self.db_data]) {
        field.preferredMaxLayoutWidth = cdb_look_path_w + extra;
    }
    for (NSTextField *field in @[self.backup_path, self.peers, self.leftovers]) {
        field.preferredMaxLayoutWidth = cdb_look_text_w + extra;
    }
    [self.column layoutSubtreeIfNeeded];
    CGFloat height = self.column.fittingSize.height;
    win.contentMinSize = NSMakeSize(cdb_look_window_w, height);
    win.contentMaxSize = NSMakeSize(CGFLOAT_MAX, height);
    NSRect frame = [win frameRectForContentRect:NSMakeRect(0, 0, width, height)];
    frame.origin = NSMakePoint(NSMinX(win.frame), NSMaxY(win.frame) - NSHeight(frame));
    if (!NSEqualRects(frame, win.frame)) {
        [win setFrame:frame display:YES];
    }
}

/*
 * windowDidResize: — the text wraps again at a new width.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowDidResize:(NSNotification *)note
{
    if (self.fitted_w != NSWidth(self.window.frame)) {
        self.fitted_w = NSWidth(self.window.frame);
        [self fit];
    }
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * toolbarDefaultItemIdentifiers: — the buttons, by their commands; Settings
 * at the right.
 *
 * Inputs:
 *   toolbar — the toolbar (unused)
 *
 * Output: the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[@"check", @"backup", @"restore", NSToolbarFlexibleSpaceItemIdentifier, @"settings"];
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
 * button.
 *
 * Inputs:
 *   toolbar  — the toolbar (unused)
 *   ident    — the command
 *   inserted — whether it goes in the toolbar (unused)
 *
 * Output: the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    return shared_command_toolbar_item(ident);
}

/* ── Sections ─────────────────────────────────────────────────────────── */

/*
 * add_database: — the health plate and, for the Vault database, the buttons
 * that say which file it is.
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

    NSBox *plate = [[NSBox alloc] initWithFrame:NSZeroRect];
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

    self.vault_choose = small_button(@"Choose Database…", self, @selector(choose_vault:));
    self.vault_choose.identifier = @"vault-choose";
    self.vault_choose.toolTip = @"Say which KeePass file is the Vault database.  It is left where it is.";
    self.vault_forget = small_button(@"Stop Managing", self, @selector(forget_vault:));
    self.vault_forget.identifier = @"vault-forget";
    self.vault_forget.toolTip = @"Stop checking and backing this file up.  The file and its backups stay.";
    NSStackView *plate_buttons = trailing_row(@[self.vault_forget, self.vault_choose]);
    NSStackView *plate_box = self.plate_box = [NSStackView stackViewWithViews:@[plate, plate_buttons]];
    plate_box.orientation = NSUserInterfaceLayoutOrientationVertical;
    plate_box.alignment   = NSLayoutAttributeTrailing;
    plate_box.spacing     = 5;
    plate_box.edgeInsets  = NSEdgeInsetsMake(0, cdb_look_indent, 0, 0);
    [plate.leadingAnchor constraintEqualToAnchor:plate_box.leadingAnchor constant:cdb_look_indent].active = YES;
    [rows addObject:plate_box];

    return head;
}

/*
 * add_backups: — where backups go and when the last was made.  The schedule
 * is in Settings.
 *
 * Inputs:
 *   rows — the column to append to
 *
 * Output: the section's heading.
 */
- (NSView *)
add_backups:(NSMutableArray<NSView *> *)rows
{
    NSTextField *head = shared_ui_heading(@"Backups");
    [rows addObject:head];
    self.backup_path = shared_ui_note(@"", cdb_look_text_w);
    self.backup_path.identifier = @"backup-path";
    [rows addObject:indented(self.backup_path, cdb_look_indent)];
    return head;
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

/* ── Refreshing ───────────────────────────────────────────────────────── */

/*
 * refresh — see db_window.h.
 */
- (void)
refresh
{
    BOOL vault   = self.which == cdb_vault;
    BOOL managed = cdb_service_path(self.service, self.which) != NULL;
    self.vault_choose.hidden  = !vault;
    self.vault_forget.hidden  = !vault || !managed;
    self.vault_choose.superview.hidden = !vault;
    self.vault_choose.enabled = self.vault_forget.enabled = !cdb_service_busy(self.service, cdb_vault) &&
                                                            cdb_service_db(self.service) != NULL;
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
    [self.window.toolbar validateVisibleItems];
    [self fit];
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
 * tell of: the plate's facts are dashes.
 *
 * Inputs:
 *   health — the health line
 *   path   — the path line
 *   note   — the line under Backups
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
    self.backup_path.stringValue = note;
    self.leftovers.stringValue   = @"";
    self.leftovers.hidden        = YES;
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
 * refresh_backup — where backups land, with a warning when that folder goes
 * with the database's, and what the last pass did (cdb_last_backup_words).
 */
- (void)
refresh_backup
{
    cdb_service *s  = self.service;
    shared_db   *db = cdb_service_db(s);
    BOOL         on = cdb_policy_value(db, SHARED_SETTING_BACKUP_ENABLED) != 0;

    char *why = NULL;
    char *dir = shared_db_backup_dir(db, &why);
    if (dir == NULL) {
        self.backup_path.stringValue = [NSString stringWithFormat:@"No backup folder: %@",
                                        why != NULL ? @(why) : @"unknown error"];
        free(why);
        return;
    }
    NSString *db_dir = @(cdb_service_path(s, self.which)).stringByDeletingLastPathComponent;
    NSString *text   = [NSString stringWithFormat:on ? @"Backing up to %s"
                                                     : @"Automatic backups are off.  Back Up Now copies to %s", dir];
    if (cdb_path_inside(dir, db_dir.fileSystemRepresentation)) {
        text = [text stringByAppendingString:@"\n⚠ alongside the database — change it in Settings to survive losing "
                                              "that folder"];
    }
    free(dir);
    char *last = cdb_last_backup_words(db, self.which, (int64_t)time(NULL));
    text = [text stringByAppendingFormat:@"\n%s", last];
    free(last);
    self.backup_path.stringValue = text;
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

@end
