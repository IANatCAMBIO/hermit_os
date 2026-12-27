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

#include "app_settings.h"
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
    NSString * __unsafe_unretained peers_tip;      /* its connections' tooltip */
    NSString * __unsafe_unretained restore_warning; /* asked before one     */
} which_words;

static const which_words words_of[cdb_which_count] = {
    [cdb_shared] = {
        .tab        = @"Shared Data",
        .holds      = @"Data:",
        .peers_tip  = @"Every process of yours that has the database file, or its write-ahead log, open right "
                       "now, found by looking through their open files.  A crashed app is never listed: macOS "
                       "closes its files and releases its locks.",
        .restore_warning =
            @"It replaces the database Notes, Tasks and Browser share: anything changed since then "
             "will not be in it.  The current database is backed up first, then moved, untouched, into a "
             "pre-restore folder beside it.\n\nQuit Notes, Tasks and Browser before you go on.",
    },
    [cdb_vault] = {
        .tab        = @"Vault",
        .holds      = @"Format:",
        .peers_tip  = @"Every process of yours that has the file open, and the KeePass apps that are running: "
                       "one reads the file, closes it and keeps the unlocked copy in memory, so it may have it "
                       "unlocked.",
        .restore_warning =
            @"It replaces the Vault database: passwords saved since then will not be in it, and it opens "
             "with the master password it had at the time.  The current file is kept in the backup folder "
             "first.\n\nQuit Vault before you go on.",
    },
};

/* ── Small builders ─────────────────────────────────────────────────────── */

/*
 * plate_type — a grid's text at the status size (shared_look_status_font),
 * applied after the window's shared_ui_use_ui_font; the copy links keep
 * their own attributed titles.
 *
 * Inputs:
 *   root — the plate's or the backups' grid, or a view inside it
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
 * wrapped_value — an empty value beside a label in a grid, wrapped.
 *
 * Inputs:
 *   ident — its identifier
 *   width — where it wraps, until the window is fitted
 *
 * Output: the label.
 */
static NSTextField *
wrapped_value(NSString *ident, CGFloat width)
{
    NSTextField *field = [NSTextField wrappingLabelWithString:@""];
    field.identifier              = ident;
    field.selectable              = YES;
    field.preferredMaxLayoutWidth = width;
    return field;
}

/*
 * fact_grid — labels and their values, a line each.
 *
 * Inputs:
 *   cells — the lines: a label and a value each
 *
 * Output: the grid.
 */
static NSGridView *
fact_grid(NSArray<NSArray<NSView *> *> *cells)
{
    NSGridView *grid = [NSGridView gridViewWithViews:cells];
    grid.rowSpacing    = cdb_look_plate_row_gap;
    grid.columnSpacing = cdb_look_plate_col_gap;
    grid.rowAlignment  = NSGridRowAlignmentFirstBaseline;
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    return grid;
}

/* ── The window ─────────────────────────────────────────────────────────── */

@interface cdb_window () <NSWindowDelegate, NSToolbarDelegate>
@property (nonatomic, assign) cdb_service *service;
@property (nonatomic, assign) cdb_which    which;         /* the database shown    */
@property (nonatomic, strong) NSSegmentedControl *which_switch;
@property (nonatomic, strong) NSTextField *holds_label;   /* Data: or Format:      */
@property (nonatomic, strong) NSButton    *path_copy;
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
@property (nonatomic, strong) NSGridView  *backup_grid;   /* the lines under Backups */
@property (nonatomic, strong) NSTextField *backup_when;
@property (nonatomic, strong) NSTextField *backup_where;
@property (nonatomic, strong) NSTextField *backup_last;   /* the recovery point    */
@property (nonatomic, strong) NSTextField *backup_note;   /* in the grid's place while there is no open database */
@property (nonatomic, strong) NSStackView *connections;   /* both databases', under Connections */
@property (nonatomic, copy)   NSArray<NSTextField *> *peers;      /* by cdb_which: who has the file open */
@property (nonatomic, copy)   NSArray<NSTextField *> *leftovers;  /* by cdb_which: what a crash left */
@property (nonatomic, strong) NSTimer     *peer_timer;    /* the scan while shown   */
@property (nonatomic, strong) NSStackView *plate_box;     /* the plate and the switch */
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
    plate_type(self.backup_grid);
    plate_type(self.connections);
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
    for (NSTextField *field in @[self.backup_when, self.backup_where, self.backup_last]) {
        field.preferredMaxLayoutWidth = cdb_look_backup_w + extra;
    }
    self.backup_note.preferredMaxLayoutWidth = cdb_look_text_w + extra;
    for (NSTextField *field in [self.peers arrayByAddingObjectsFromArray:self.leftovers]) {
        field.preferredMaxLayoutWidth = cdb_look_text_w - cdb_look_indent + extra;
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
 * add_database: — the health plate, and the switch under it that turns it
 * between the databases.
 *
 * Inputs:
 *   rows — the column to append to
 *
 * Output: the section's heading.
 */
- (NSView *)
add_database:(NSMutableArray<NSView *> *)rows
{
    NSTextField *head = shared_ui_heading(@"Databases");
    [rows addObject:head];

    self.led    = [NSTextField labelWithString:health_light];
    self.led.textColor = NSColor.tertiaryLabelColor;
    self.health = [NSTextField labelWithString:@""];
    self.health.identifier = @"health";
    self.db_path = wrapped_value(@"path", cdb_look_path_w);
    self.db_data = wrapped_value(@"data", cdb_look_path_w);
    self.db_size = [NSTextField labelWithString:@""];
    self.sha      = [NSTextField labelWithString:@"—"];
    self.sha_copy = shared_ui_copy_link(self, @selector(copy_sha:));
    self.path_copy   = shared_ui_copy_link(self, @selector(copy_path:));
    self.holds_label = [NSTextField labelWithString:@""];

    NSArray<NSArray<NSView *> *> *cells = @[
        @[[NSTextField labelWithString:@"Health:"],           row(@[self.led, self.health])],
        @[[NSTextField labelWithString:@"Current database:"],
          row(@[self.db_path, self.path_copy])],
        @[self.holds_label,                                   self.db_data],
        @[[NSTextField labelWithString:@"Size on disk:"],     self.db_size],
        @[[NSTextField labelWithString:@"SHA-256:"],          row(@[self.sha, self.sha_copy])],
    ];
    NSGridView *grid = self.plate_grid = fact_grid(cells);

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

    NSStackView *plate_box = self.plate_box = [NSStackView stackViewWithViews:@[plate, self.which_switch]];
    plate_box.orientation = NSUserInterfaceLayoutOrientationVertical;
    plate_box.alignment   = NSLayoutAttributeTrailing;
    plate_box.spacing     = cdb_look_switch_gap;
    plate_box.edgeInsets  = NSEdgeInsetsMake(0, cdb_look_indent, 0, 0);
    [plate.leadingAnchor constraintEqualToAnchor:plate_box.leadingAnchor constant:cdb_look_indent].active = YES;
    [self.which_switch.leadingAnchor constraintEqualToAnchor:plate.leadingAnchor].active = YES;
    [rows addObject:plate_box];

    return head;
}

/*
 * add_backups: — how often backups are made, where they go and the newest
 * one of each database, a labelled line each; or, with no open database to
 * tell of, a note in their place.  The schedule is set in Settings.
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
    self.backup_when  = wrapped_value(@"backup-when", cdb_look_backup_w);
    self.backup_where = wrapped_value(@"backup-where", cdb_look_backup_w);
    self.backup_last  = wrapped_value(@"backup-last", cdb_look_backup_w);
    self.backup_grid  = fact_grid(@[
        @[[NSTextField labelWithString:@"When:"],           self.backup_when],
        @[[NSTextField labelWithString:@"Where:"],          self.backup_where],
        @[[NSTextField labelWithString:@"Recovery Point:"], self.backup_last],
    ]);
    self.backup_note = shared_ui_note(@"", cdb_look_text_w);
    self.backup_note.identifier = @"backup-note";
    [rows addObject:indented([NSStackView stackViewWithViews:@[self.backup_grid, self.backup_note]], cdb_look_indent)];
    return head;
}

/*
 * add_connections: — under each database's name, who has it open and what
 * a crash left.  A connection does not outlive its process, so the list is
 * the whole truth about who is connected; the line after it names what CAN
 * be left behind — log content, a backup claim, an unfinished backup folder
 * — and is hidden when nothing is.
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
    NSStackView *lines = self.connections = [NSStackView stackViewWithViews:@[]];
    lines.orientation = NSUserInterfaceLayoutOrientationVertical;
    lines.alignment   = NSLayoutAttributeLeading;
    lines.spacing     = cdb_look_plate_row_gap;
    NSMutableArray<NSTextField *> *peers     = [NSMutableArray array];
    NSMutableArray<NSTextField *> *leftovers = [NSMutableArray array];
    for (cdb_which which = 0; which < cdb_which_count; which++) {
        NSString    *tab  = words_of[which].tab;
        NSTextField *who  = shared_ui_note(@"", cdb_look_text_w - cdb_look_indent);
        NSTextField *left = shared_ui_note(@"", cdb_look_text_w - cdb_look_indent);
        who.textColor   = NSColor.labelColor;
        who.toolTip     = words_of[which].peers_tip;
        who.identifier  = [@"peers-" stringByAppendingString:tab];
        left.identifier = [@"leftovers-" stringByAppendingString:tab];
        [peers addObject:who];
        [leftovers addObject:left];
        /* One view, so the gap after it stays when the leftovers are hidden. */
        NSStackView *facts = [NSStackView stackViewWithViews:@[who, left]];
        facts.orientation = NSUserInterfaceLayoutOrientationVertical;
        facts.alignment   = NSLayoutAttributeLeading;
        facts.spacing     = cdb_look_plate_row_gap;
        NSStackView *block = indented(facts, cdb_look_indent);
        [lines addArrangedSubview:[NSTextField labelWithString:[tab stringByAppendingString:@":"]]];
        [lines addArrangedSubview:block];
        [lines setCustomSpacing:cdb_look_heading_gap afterView:block];
    }
    self.peers     = peers;
    self.leftovers = leftovers;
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
    BOOL managed = cdb_service_path(self.service, self.which) != NULL;
    self.path_copy.hidden = !managed;
    if (cdb_service_db(self.service) == NULL || cdb_service_restoring(self.service, self.which)) {
        [self refresh_closed];
    } else if (!managed) {
        [self refresh_unmanaged];
    } else {
        [self refresh_plate];
    }
    [self refresh_backup];
    for (cdb_which which = 0; which < cdb_which_count; which++) {
        [self refresh_connections:which];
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
 * which_switched: — the switch under the plate: the other database, its size
 * and digest read again.
 *
 * Inputs:
 *   sender — the switch
 */
- (void)
which_switched:(NSSegmentedControl *)sender
{
    [self show_which:(cdb_which)sender.selectedSegment];
    cdb_service_probe(self.service, self.which);
}

/*
 * refresh_blank:path: — the plate when there is no open database to tell
 * of: its facts are dashes.
 *
 * Inputs:
 *   health — the health line
 *   path   — the path line
 */
- (void)
refresh_blank:(NSString *)health path:(NSString *)path
{
    self.led.textColor       = NSColor.tertiaryLabelColor;
    self.health.stringValue  = health;
    self.health.toolTip      = nil;
    self.db_path.stringValue = path;
    self.db_data.stringValue = @"\u2014";
    self.db_size.stringValue = @"\u2014";
    [self show_sha:nil];
}

/*
 * refresh_closed — the plate while a restore of the database shown runs,
 * or while the shared database, which holds the settings of both, is
 * closed (its restore, or it would not open again).
 */
- (void)
refresh_closed
{
    cdb_service *s         = self.service;
    BOOL         restoring = cdb_service_restoring(s, cdb_shared) || cdb_service_restoring(s, self.which);
    const char  *path      = cdb_service_path(s, self.which);
    [self refresh_blank:restoring ? @"Restoring\u2026" : @"Closed" path:path != NULL ? @(path) : @"\u2014"];
}

/*
 * refresh_unmanaged — the Vault database's plate before one is chosen, or
 * while the first is being read.
 */
- (void)
refresh_unmanaged
{
    BOOL reading = cdb_service_checking(self.service, self.which);
    [self refresh_blank:reading ? @"Checking\u2026" : @"Not managed"
                   path:@"None chosen yet.  Choose the KeePass file Vault opens in Settings ▸ Vault to have it checked "
                         "and backed up."];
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
 * refresh_backup — for both databases: how often backups are made
 * (cdb_cadence_words; Vault's are made when the shared database's are),
 * where they land, with a warning when that folder goes with a database's,
 * and what each one's last pass did (cdb_last_backup_words).  A note stands
 * in their place while the shared database, which holds all of it, is closed.
 */
- (void)
refresh_backup
{
    cdb_service *s  = self.service;
    shared_db   *db = cdb_service_db(s);
    self.backup_grid.hidden = db == NULL;
    self.backup_note.hidden = db != NULL;
    if (db == NULL) {
        self.backup_note.stringValue = cdb_service_restoring(s, cdb_shared)
            ? @"The shared database is closed until the restore ends."
            : @"The shared database is closed: quit " @CDB_APP_NAME @" and start it again.";
        return;
    }

    if (cdb_policy_value(db, SHARED_SETTING_BACKUP_ENABLED) != 0) {
        int64_t made = cdb_backup_time(db, cdb_shared, SHARED_SETTING_BACKUP_LAST_AT);
        int64_t same = cdb_backup_time(db, cdb_shared, SHARED_SETTING_BACKUP_SAME_AT);
        char *cadence = cdb_cadence_words(cdb_policy_value(db, SHARED_SETTING_BACKUP_INTERVAL_MIN),
                                          MAX(made, same));
        self.backup_when.stringValue = @(cadence);
        free(cadence);
    } else {
        self.backup_when.stringValue = @"Automatic backups are off";
    }

    char *why = NULL;
    char *dir = shared_db_backup_dir(db, &why);
    NSMutableArray<NSString *> *beside = [NSMutableArray array];   /* databases lost with the folder */
    NSMutableArray<NSString *> *last   = [NSMutableArray array];   /* each one's last backup         */
    for (cdb_which which = 0; which < cdb_which_count; which++) {
        const char *path = cdb_service_path(s, which);
        if (path == NULL) {
            continue;
        }
        NSString *db_dir = @(path).stringByDeletingLastPathComponent;
        if (dir != NULL && cdb_path_inside(dir, db_dir.fileSystemRepresentation)) {
            [beside addObject:words_of[which].tab];
        }
        char *words = cdb_last_backup_words(db, which, (int64_t)time(NULL));
        [last addObject:[NSString stringWithFormat:@"%@: %s", words_of[which].tab, words]];
        free(words);
    }
    self.backup_last.stringValue = [last componentsJoinedByString:@"\n"];
    if (dir == NULL) {
        self.backup_where.stringValue = [NSString stringWithFormat:@"No backup folder: %@",
                                         why != NULL ? @(why) : @"unknown error"];
    } else if (beside.count > 0) {
        self.backup_where.stringValue = [NSString stringWithFormat:@"%s\n⚠ alongside the %@ database%s — change it "
                                         "in Settings to survive losing that folder", dir,
                                         [beside componentsJoinedByString:@" and "], beside.count == 1 ? "" : "s"];
    } else {
        self.backup_where.stringValue = @(dir);
    }
    free(dir);
    free(why);
}

/*
 * refresh_connections: — who has a database open, from the last scan, and
 * what a crash left behind, read now.
 *
 * Inputs:
 *   which — the database
 */
- (void)
refresh_connections:(cdb_which)which
{
    cdb_service *s    = self.service;
    shared_db   *db   = cdb_service_db(s);
    const char  *path = cdb_service_path(s, which);
    NSTextField *who  = self.peers[which];
    NSTextField *left = self.leftovers[which];
    if (path == NULL) {
        who.stringValue = @"None chosen yet";
    } else if (!cdb_service_scanned(s, which)) {
        who.stringValue = @"Looking for apps with the database open\u2026";
    } else {
        size_t          count = 0;
        const cdb_peer *peers = cdb_service_peers(s, which, &count);
        char           *list  = cdb_peers_list(peers, count);
        who.stringValue = @(list);
        free(list);
    }

    left.stringValue = @"";
    if (path != NULL && db != NULL) {
        cdb_leftovers found;
        int64_t       now = (int64_t)time(NULL);
        cdb_leftovers_read(db, which, path, now, &found);
        if (which != cdb_shared) {
            found.unfinished_backups = 0;    /* one folder for both: said once */
        }
        char *text = cdb_leftovers_words(&found, cdb_service_backing_up(s, which), now);
        left.stringValue = @(text);
        free(text);
    }
    left.hidden = left.stringValue.length == 0;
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
    /* macOS may turn the activation down, which would leave the window
     * behind another app's: raise it regardless.                         */
    [win orderFrontRegardless];
}

/*
 * scan_peers: — the scan for the processes holding either database open,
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
        for (cdb_which which = 0; which < cdb_which_count; which++) {
            cdb_service_scan_peers(self.service, which);
        }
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
 * running_apps — the apps whose settings a restore replaces and that are
 * running: each would write its own back.
 *
 * Output: their names, sorted; empty when none is.
 */
static NSArray<NSString *> *
running_apps(void)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];

    for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
        if (app.bundleIdentifier != nil && app_settings_is_app(app.bundleIdentifier.UTF8String)) {
            [names addObject:app.localizedName ?: app.bundleIdentifier];
        }
    }
    return [names sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

/*
 * confirm_restore_files: — ask before putting the apps' files and settings
 * back; refused while any of the apps is running.
 *
 * Inputs:
 *   path — the chosen archive
 */
- (void)
confirm_restore_files:(NSString *)path
{
    __weak cdb_window *ws = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Restore %@?", path.lastPathComponent],
                      @"It puts back every app\u2019s settings, and Browser\u2019s open tabs, downloads list and "
                       "plugins.  The ones there now are kept in a pre-restore folder beside the database."
                       "\n\nQuit all the Hermit OS apps but this one before you go on.", @"Restore", YES,
                      ^(BOOL confirmed) {
        cdb_window *s = ws;
        NSArray<NSString *> *running = confirmed ? running_apps() : @[];
        if (running.count > 0 && s != nil) {
            shared_ui_notice(s.window, @"The apps\u2019 files were not restored",
                             [NSString stringWithFormat:@"Nothing was changed.  Quit these and restore again: %@.",
                                                        [running componentsJoinedByString:@", "]], nil);
        } else if (confirmed && s != nil) {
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
