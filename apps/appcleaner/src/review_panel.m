/*
 * review_panel.m — the review panel, its rows and what ticking them does.
 */
#import "review_panel.h"

#import "shared_ui.h"

#include "look.h"

/* The panels on screen, which nothing else holds. */
static NSMutableSet<review_panel *> *live_panels;

@interface review_entry_cell : NSTableCellView
@property (strong, readonly) NSButton *check;
@property (strong, readonly) NSTextField *size_field;
@end

@implementation review_entry_cell

/*
 * init — build one file row: a checkbox, the size (right-aligned), and the
 * full path, shortened in the middle when it does not fit.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    _check = [NSButton checkboxWithTitle:@"" target:nil action:nil];
    _size_field = [NSTextField labelWithString:@""];
    _size_field.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _size_field.alignment = NSTextAlignmentRight;
    NSTextField *path = [NSTextField labelWithString:@""];
    path.font = [NSFont systemFontOfSize:11];
    path.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [path setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];

    for (NSView *view in @[ _check, _size_field, path ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.textField = path;
    [NSLayoutConstraint activateConstraints:@[
        [_check.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_check.widthAnchor constraintEqualToConstant:18],
        [_check.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_size_field.leadingAnchor constraintEqualToAnchor:_check.trailingAnchor constant:4],
        [_size_field.widthAnchor constraintEqualToConstant:64],
        [_size_field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [path.leadingAnchor constraintEqualToAnchor:_size_field.trailingAnchor constant:10],
        [path.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [path.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

@end

/*
 * review_note — a row holding what Claude made of the group above it.  A class of
 * its own rather than a bare string, so the table can tell a note row from the
 * plans and entries that share the array.
 */
@interface review_note : NSObject
@property (copy) NSString *text;
@end

@implementation review_note
@end

/*
 * note_font — the font notes are set in, small and the same everywhere so
 * that measuring a note and drawing it cannot disagree.
 *
 * Output:
 *   the shared font.
 */
static NSFont *
note_font(void)
{
    return [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
}

/*
 * review_note_cell — a note row: Claude's reading of the group, set small and
 * indented to start under the file paths above it.
 */
@interface review_note_cell : NSTableCellView
@end

@implementation review_note_cell

/*
 * init — build the wrapping note label.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    NSTextField *note = [NSTextField wrappingLabelWithString:@""];

    note.font = note_font();
    note.textColor = NSColor.secondaryLabelColor;
    note.translatesAutoresizingMaskIntoConstraints = NO;
    [note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:note];
    self.textField = note;
    [NSLayoutConstraint activateConstraints:@[
        [note.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:look_note_inset],
        [note.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [note.topAnchor constraintEqualToAnchor:self.topAnchor constant:2],
        [note.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-2],
    ]];
    return self;
}

@end

/*
 * review_group_cell — an app's heading row in the review panel: a checkbox
 * covering the whole group, the app's name, and what the group amounts to.
 * The checkbox lines up with the file rows' own, so a column of them reads as
 * one list.
 */
@interface review_group_cell : NSTableCellView
@property (strong, readonly) NSButton *check;
@property (strong, readonly) NSTextField *detail_field;
@end

@implementation review_group_cell

/*
 * init — build the heading row.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    _check = [NSButton checkboxWithTitle:@"" target:nil action:nil];
    /* Part-ticked groups need a third state to show, but not to be clicked
     * into: group_toggled: always moves to all or nothing. */
    _check.allowsMixedState = YES;
    _check.toolTip = @"Tick or clear every file in this group";
    NSTextField *heading = [NSTextField labelWithString:@""];
    heading.font = [NSFont boldSystemFontOfSize:12];
    heading.lineBreakMode = NSLineBreakByTruncatingTail;
    _detail_field = [NSTextField labelWithString:@""];
    _detail_field.font = [NSFont systemFontOfSize:11];
    _detail_field.textColor = NSColor.secondaryLabelColor;
    _detail_field.alignment = NSTextAlignmentRight;

    for (NSView *view in @[ _check, heading, _detail_field ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.textField = heading;
    [heading setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [_check.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_check.widthAnchor constraintEqualToConstant:18],
        [_check.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:_check.trailingAnchor constant:4],
        [heading.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_detail_field.leadingAnchor constraintGreaterThanOrEqualToAnchor:heading.trailingAnchor constant:8],
        [_detail_field.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [_detail_field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

@end

/*
 * review_banner — a rounded, yellow-tinted warning strip. Its height comes
 * from the views placed inside it with Auto Layout.
 */
@interface review_banner : NSView
@end

@implementation review_banner

/*
 * drawRect: — fill and outline the rounded rectangle in the system yellow
 * (drawn here so the colors follow light/dark appearance).
 *
 * Inputs:
 *   dirty — region needing redraw (unused)
 */
- (void)
drawRect:(NSRect)dirty
{
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                          xRadius:6
                                                          yRadius:6];

    [[NSColor.systemYellowColor colorWithAlphaComponent:0.25] setFill];
    [shape fill];
    [NSColor.systemYellowColor setStroke];
    [shape stroke];
}

@end

@interface review_panel () <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation review_panel {
    NSArray<delete_plan *> *_plans;
    NSMutableArray *_rows;  /* per app: its delete_plan (a heading), its plan_entry rows, then a review_note if it has one */
    NSTextField *_info;
    NSButton *_trash_button;
    NSButton *_stub_check;
    SharedTable *_table;
    void (^_done)(BOOL confirmed);
}

/*
 * init_with_plans: — see review_panel.h.
 */
- (instancetype)
init_with_plans:(NSArray<delete_plan *> *)plans
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _plans = [plans copy];
    _rows = [NSMutableArray array];
    [self rebuild_rows];
    return self;
}

/*
 * rebuild_rows — flatten the plans into table rows: each app's heading, then
 * its files, then the note Claude left about it once there is one.
 */
- (void)
rebuild_rows
{
    [_rows removeAllObjects];
    for (delete_plan *plan in _plans) {
        [_rows addObject:plan];
        [_rows addObjectsFromArray:plan.entries];
        if (plan.note.length > 0) {
            review_note *note = [[review_note alloc] init];

            note.text = plan.note;
            [_rows addObject:note];
        }
    }
}

/*
 * refresh — show how many items and bytes are ticked, and allow Move to Trash
 * only while something is.  "Leave a stub .app" is offered only while some
 * app's bundle is ticked: a stub takes the place of a bundle, nothing else.
 */
- (void)
refresh
{
    int64_t total = 0;
    NSUInteger count = 0;
    BOOL bundle_ticked = NO;

    for (delete_plan *plan in _plans) {
        if (plan.bundle_path != nil && plan.entries.firstObject.selected) {
            bundle_ticked = YES;
        }
        for (plan_entry *entry in plan.entries) {
            if (entry.selected) {
                total += entry.size;
                count++;
            }
        }
    }
    _info.stringValue = [NSString stringWithFormat:@"%lu item%s (%@) will be moved to the Trash", (unsigned long)count,
                                                   count == 1 ? "" : "s", shared_ui_format_bytes(total)];
    _trash_button.enabled = count > 0;
    _stub_check.enabled = bundle_ticked;
}

/*
 * plan_state: — the three-way state of a group's heading checkbox.
 *
 * Inputs:
 *   plan — the group
 * Output:
 *   on when every file is ticked, off when none is, mixed in between.
 */
- (NSControlStateValue)
plan_state:(delete_plan *)plan
{
    NSUInteger ticked = 0;

    for (plan_entry *entry in plan.entries) {
        if (entry.selected) {
            ticked++;
        }
    }
    if (ticked == 0) {
        return NSControlStateValueOff;
    }
    return ticked == plan.entries.count ? NSControlStateValueOn : NSControlStateValueMixed;
}

/*
 * reload_rows:count: — redraw a run of rows after their checkboxes changed.
 *
 * Inputs:
 *   first — index of the first row
 *   count — how many rows
 */
- (void)
reload_rows:(NSInteger)first count:(NSUInteger)count
{
    [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)first, count)]
                     columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

/*
 * toggled: — a file row's checkbox action.  The group's heading checkbox is
 * redrawn too, since ticking the last file of a group fills it in.
 *
 * Inputs:
 *   sender — the checkbox; its row's plan_entry is updated
 */
- (void)
toggled:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];

    if (row < 0 || ![_rows[(NSUInteger)row] isKindOfClass:plan_entry.class]) {
        return;
    }
    ((plan_entry *)_rows[(NSUInteger)row]).selected = sender.state == NSControlStateValueOn;
    for (NSInteger heading = row - 1; heading >= 0; heading--) {
        if ([_rows[(NSUInteger)heading] isKindOfClass:delete_plan.class]) {
            [self reload_rows:heading count:1];
            break;
        }
    }
    [self refresh];
}

/*
 * group_toggled: — a heading checkbox's action: tick the group's files, or
 * clear them when they are all already ticked.  A part-ticked group fills
 * rather than clears, so one click never throws away a selection the user
 * built up file by file.
 *
 * Inputs:
 *   sender — the heading checkbox
 */
- (void)
group_toggled:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];
    delete_plan *plan;
    BOOL select;

    if (row < 0 || ![_rows[(NSUInteger)row] isKindOfClass:delete_plan.class]) {
        return;
    }
    plan = _rows[(NSUInteger)row];
    select = [self plan_state:plan] != NSControlStateValueOn;
    for (plan_entry *entry in plan.entries) {
        entry.selected = select;
    }
    [self reload_rows:row count:plan.entries.count + 1];
    [self refresh];
}

/*
 * numberOfRowsInTableView: — one row per heading and per file.
 *
 * Inputs:
 *   table — the file list (unused)
 * Output:
 *   the row count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)_rows.count;
}

/*
 * tableView:isGroupRow: — an app's heading row.
 *
 * Inputs:
 *   table — the file list (unused)
 *   row   — row index
 * Output:
 *   YES for a heading.
 */
- (BOOL)
tableView:(NSTableView *)table
isGroupRow:(NSInteger)row
{
    return [_rows[(NSUInteger)row] isKindOfClass:delete_plan.class];
}

/*
 * tableView:viewForTableColumn:row: — a heading (app name and its item count)
 * or a file row (checkbox, size, path).
 *
 * Inputs:
 *   table  — the file list
 *   column — nil for heading rows (unused)
 *   row    — row index
 * Output:
 *   the row's view.
 */
- (NSView *)
tableView:(NSTableView *)table
viewForTableColumn:(NSTableColumn *)column
              row:(NSInteger)row
{
    id item = _rows[(NSUInteger)row];

    if ([item isKindOfClass:delete_plan.class]) {
        delete_plan *plan = item;
        review_group_cell *heading = [table makeViewWithIdentifier:@"group" owner:self];

        if (heading == nil) {
            heading = [[review_group_cell alloc] init];
            heading.identifier = @"group";
            heading.check.target = self;
            heading.check.action = @selector(group_toggled:);
        }
        heading.check.state = [self plan_state:plan];
        heading.textField.stringValue = [NSString stringWithFormat:@"%@  (%lu item%s)", plan.name,
                                                                   (unsigned long)plan.entries.count,
                                                                   plan.entries.count == 1 ? "" : "s"];
        heading.detail_field.stringValue = plan.detail ?: @"";
        return heading;
    }

    if ([item isKindOfClass:review_note.class]) {
        review_note_cell *note = [table makeViewWithIdentifier:@"note" owner:self];

        if (note == nil) {
            note = [[review_note_cell alloc] init];
            note.identifier = @"note";
        }
        note.textField.stringValue = ((review_note *)item).text;
        return note;
    }

    plan_entry *entry = item;
    review_entry_cell *cell = [table makeViewWithIdentifier:@"entry" owner:self];

    if (cell == nil) {
        cell = [[review_entry_cell alloc] init];
        cell.identifier = @"entry";
        cell.check.target = self;
        cell.check.action = @selector(toggled:);
    }
    cell.check.state = entry.selected ? NSControlStateValueOn : NSControlStateValueOff;
    cell.size_field.stringValue = shared_ui_format_bytes(entry.size);
    cell.textField.stringValue = entry.path;
    cell.toolTip = entry.path;
    return cell;
}

/*
 * tableView:heightOfRow: — headings are a little taller than file rows.
 *
 * Inputs:
 *   table — the file list (unused)
 *   row   — row index
 * Output:
 *   the height in points.
 */
- (CGFloat)
tableView:(NSTableView *)table
heightOfRow:(NSInteger)row
{
    id item = _rows[(NSUInteger)row];

    if ([item isKindOfClass:delete_plan.class]) {
        return 26;
    }
    if ([item isKindOfClass:review_note.class]) {
        CGFloat width = table.bounds.size.width - look_note_inset - 6;
        NSRect wrapped;

        /* Before the first layout the table has no width to wrap against;
         * the panel's own width is the better guess until it does. */
        if (width < 100) {
            width = look_orphan_w - 40 - look_note_inset - 6;
        }
        wrapped = [((review_note *)item).text boundingRectWithSize:NSMakeSize(width, CGFLOAT_MAX)
                                                       options:NSStringDrawingUsesLineFragmentOrigin |
                                                            NSStringDrawingUsesFontLeading
                                                    attributes:@{ NSFontAttributeName : note_font() }];
        return ceil(wrapped.size.height) + 6;
    }
    return 22;
}

/*
 * windowDidResize: — notes wrap, so a wider or narrower panel changes how
 * tall they are; ask the table to measure them again.
 *
 * Inputs:
 *   note — the resize notification (unused)
 */
- (void)
windowDidResize:(NSNotification *)note
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];

    for (NSUInteger i = 0; i < _rows.count; i++) {
        if ([_rows[i] isKindOfClass:review_note.class]) {
            [rows addIndex:i];
        }
    }
    if (rows.count > 0) {
        [_table noteHeightOfRowsWithIndexesChanged:rows];
    }
}

/*
 * centred — a view centred across a row as wide as the panel.
 *
 * Inputs:
 *   view — the view
 * Output:
 *   the row.
 */
static NSView *
centred(NSView *view)
{
    NSView *row = [[NSView alloc] init];

    view.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:view];
    [NSLayoutConstraint activateConstraints:@[
        [view.centerXAnchor constraintEqualToAnchor:row.centerXAnchor],
        [view.leadingAnchor constraintGreaterThanOrEqualToAnchor:row.leadingAnchor],
        [view.topAnchor constraintEqualToAnchor:row.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
    ]];
    return row;
}

/*
 * icon_row — the apps' icons side by side, small enough for all to fit.
 *
 * Output:
 *   the row.
 */
- (NSView *)
icon_row
{
    const CGFloat gap = 8, count = (CGFloat)_icons.count;
    CGFloat side = MIN(look_review_icon_side,
                       floor((look_review_w - 2 * look_review_margin - gap * (count - 1)) / count));
    NSMutableArray<NSView *> *views = [NSMutableArray array];

    for (NSImage *image in _icons) {
        NSImageView *view = shared_ui_image_view(image, side, side);

        view.contentTintColor = NSColor.secondaryLabelColor;   /* a symbol's; an app's icon has its own colours */
        view.imageScaling = NSImageScaleProportionallyUpOrDown;
        [views addObject:view];
    }

    NSStackView *stack = [NSStackView stackViewWithViews:views];

    stack.spacing = gap;
    return centred(stack);
}

/*
 * banner — the caution strip.
 *
 * Inputs:
 *   width — the width its text wraps at
 * Output:
 *   the strip.
 */
- (NSView *)
banner:(CGFloat)width
{
    const CGFloat pad_x = 10, pad_y = 8;
    NSTextField *caution = shared_ui_note(_warning, width - 2 * pad_x);
    review_banner *banner = [[review_banner alloc] init];

    caution.textColor = NSColor.labelColor;
    caution.alignment = NSTextAlignmentCenter;
    [caution setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    caution.translatesAutoresizingMaskIntoConstraints = NO;
    [banner addSubview:caution];
    [NSLayoutConstraint activateConstraints:@[
        [caution.centerXAnchor constraintEqualToAnchor:banner.centerXAnchor],
        [caution.leadingAnchor constraintGreaterThanOrEqualToAnchor:banner.leadingAnchor constant:pad_x],
        [caution.topAnchor constraintEqualToAnchor:banner.topAnchor constant:pad_y],
        [caution.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-pad_y],
    ]];
    return banner;
}

/*
 * list: — the table of headings and files.
 *
 * Inputs:
 *   width — its first width
 * Output:
 *   the scroll view holding it, which takes any extra height.
 */
- (NSScrollView *)
list:(CGFloat)width
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"entry"];
    NSScrollView *scroll;
    CGFloat rows_h = 0;

    _table = [[SharedTable alloc] initWithFrame:NSMakeRect(0, 0, width, 100)];
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.width = width;
    [_table addTableColumn:column];
    _table.headerView = nil;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _table.floatsGroupRows = NO;
    _table.dataSource = self;
    _table.delegate = self;
    for (NSUInteger i = 0; i < _rows.count && rows_h < _list_h; i++) {
        rows_h += [self tableView:_table heightOfRow:(NSInteger)i];
    }
    scroll = [[NSScrollView alloc] initWithFrame:_table.frame];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:MIN(_list_h, rows_h + 8)].active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    return scroll;
}

/*
 * button_row — "Leave a stub .app" at the left, the buttons at the right:
 * Cancel the default, as in every question of the apps.
 *
 * Output:
 *   the row.
 */
- (NSView *)
button_row
{
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancel:)];
    NSStackView *row = [[NSStackView alloc] init];

    _trash_button = [NSButton buttonWithTitle:@"Move to Trash" target:self action:@selector(confirm:)];
    _trash_button.hasDestructiveAction = YES;
    cancel.keyEquivalent = @"\r";
    if (_offers_stub) {
        _stub_check = [NSButton checkboxWithTitle:@"Leave a stub .app" target:nil action:nil];
        _stub_check.state = _leaves_stub ? NSControlStateValueOn : NSControlStateValueOff;
        _stub_check.toolTip = @"Put an empty placeholder app where each deleted app was, so management software "
                               "that reinstalls missing apps finds it still there. The stub does nothing when opened.";
        [row addView:_stub_check inGravity:NSStackViewGravityLeading];
    }
    [row addView:_trash_button inGravity:NSStackViewGravityTrailing];
    [row addView:cancel inGravity:NSStackViewGravityTrailing];
    row.spacing = shared_look_tool_btn_gap;
    for (NSButton *button in @[ _trash_button, cancel ]) {
        [button.widthAnchor constraintGreaterThanOrEqualToConstant:shared_look_tool_btn_w].active = YES;
    }
    return row;
}

/*
 * show_over:done: — see review_panel.h.
 */
- (void)
show_over:(NSWindow *)parent done:(void (^)(BOOL confirmed))done
{
    CGFloat width = MAX([NSUserDefaults.standardUserDefaults doubleForKey:_width_key], look_review_min_w);
    const CGFloat inner = width - 2 * look_review_margin;
    NSTextField *question = [NSTextField wrappingLabelWithString:_question];
    NSMutableArray<NSView *> *sections = [NSMutableArray array];

    _done = done;
    _info = shared_ui_note(@"", inner);
    question.preferredMaxLayoutWidth = inner;
    for (NSTextField *label in @[ question, _info ]) {
        label.alignment = NSTextAlignmentCenter;
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    if (_icons.count > 0) {
        [sections addObject:[self icon_row]];
    }
    [sections addObjectsFromArray:@[ question, _info ]];
    if (_warning != nil) {
        [sections addObject:[self banner:inner]];
    }
    [sections addObjectsFromArray:@[ [self list:inner], [self button_row] ]];

    NSStackView *stack = [NSStackView stackViewWithViews:sections];
    NSView *root = [[NSView alloc] init];

    for (NSView *section in sections) {
        [section.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:look_review_margin],
        [stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-look_review_margin],
        [stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:look_review_margin],
        [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-look_review_margin],
    ]];
    shared_ui_use_ui_font(root);
    question.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    [self refresh];

    _window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, 100)
                                         styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                   NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                           backing:NSBackingStoreBuffered
                                             defer:NO];
    _window.title = _title;
    _window.releasedWhenClosed = NO;
    _window.hidesOnDeactivate = NO;
    _window.contentView = root;

    /* The remembered width, and the height that width needs. A wrapping label
     * gives the height of one line until it has its real width, hence the
     * second look. */
    NSLayoutConstraint *fixed_w = [root.widthAnchor constraintEqualToConstant:width];
    NSSize fitted;

    fixed_w.active = YES;
    [root layoutSubtreeIfNeeded];
    (void)root.fittingSize;
    [root layoutSubtreeIfNeeded];
    fitted = NSMakeSize(width, root.fittingSize.height);
    fixed_w.active = NO;
    [_window setContentSize:fitted];
    _window.contentMinSize = NSMakeSize(look_review_min_w, fitted.height);
    [_table sizeLastColumnToFit];
    _window.delegate = self;

    if (live_panels == nil) {
        live_panels = [NSMutableSet set];
    }
    [live_panels addObject:self];
    if (parent != nil) {
        [_window setFrameOrigin:NSMakePoint(NSMidX(parent.frame) - NSWidth(_window.frame) / 2,
                                            NSMidY(parent.frame) - NSHeight(_window.frame) / 2)];
        [_window setFrame:[_window constrainFrameRect:_window.frame toScreen:parent.screen] display:NO];
    } else {
        [_window center];
    }
    [NSApp activate];
    [_window makeKeyAndOrderFront:nil];
}

/*
 * answer: — hand the answer over and take the panel down.
 *
 * Inputs:
 *   confirmed — whether the ticked files are to go
 */
- (void)
answer:(BOOL)confirmed
{
    void (^done)(BOOL) = _done;

    if (done == nil) {
        return;
    }
    _done = nil;
    [NSUserDefaults.standardUserDefaults setDouble:NSWidth(_window.contentView.frame) forKey:_width_key];
    _leaves_stub = _stub_check.state == NSControlStateValueOn;
    if (confirmed) {
        for (delete_plan *plan in _plans) {
            [plan.entries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(plan_entry *entry,
                                                                                     NSDictionary *bindings) {
                return entry.selected;
            }]];
        }
    }
    [_window close];
    done(confirmed);
    [live_panels removeObject:self];   /* last: it may be all that keeps this panel */
}

/*
 * confirm: — Move to Trash.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
confirm:(id)sender
{
    [self answer:YES];
}

/*
 * cancel: — Cancel, and what an NSPanel sends for Escape.
 *
 * Inputs:
 *   sender — the button, or the panel
 */
- (void)
cancel:(id)sender
{
    [self answer:NO];
}

/*
 * windowWillClose: — the close box, or Escape, which closes a panel: Cancel.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
windowWillClose:(NSNotification *)note
{
    [self answer:NO];
}

@end
