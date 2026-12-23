/*
 * shared_sidebar.m — see shared_sidebar.h.
 */

#import "shared_sidebar.h"

#import "shared_look.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"

static NSString *const star_glyph = @"\u2b51";   /* ⭑ */
static const CGFloat   count_gap  = 4.0;         /* from the text to the count to the star */

/* ── The list ───────────────────────────────────────────────────────────── */

/*
 * sidebar_cell — a cell and its count and star.
 */
@interface sidebar_cell : NSTableCellView
@property (nonatomic, strong) NSTextField *count;
@property (nonatomic, strong) NSTextField *star;
@end

@implementation sidebar_cell
@end

/*
 * label_font — a label's font: the apps' text size, a heading small and bold.
 *
 * Inputs:
 *   header — YES for a heading
 *
 * Output: the font.
 */
static NSFont *
label_font(BOOL header)
{
    return header ? [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize]
                  : [NSFont systemFontOfSize:shared_look_ui_font];
}

/*
 * count_font — the count's font: small, its digits of even width.
 *
 * Output: the font.
 */
static NSFont *
count_font(void)
{
    return [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
}

/*
 * star_font — the star's font.
 *
 * Output: the font.
 */
static NSFont *
star_font(void)
{
    return [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
}

/*
 * cell_label — one of a cell's labels, added to it and centred in its
 * height.
 *
 * Inputs:
 *   cell — the cell
 *   font — the label's font, or nil to set it later
 *
 * Output: the label.
 */
static NSTextField *
cell_label(sidebar_cell *cell, NSFont *font)
{
    NSTextField *label = [NSTextField labelWithString:@""];
    label.accessibilityElement = NO;             /* the cell speaks for all three */
    label.translatesAutoresizingMaskIntoConstraints = NO;
    if (font != nil) {
        label.font      = font;
        label.textColor = NSColor.secondaryLabelColor;
        [label setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    [cell addSubview:label];
    [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor].active = YES;
    return label;
}

/*
 * new_cell — an empty cell.
 *
 * Output: the cell.
 */
static sidebar_cell *
new_cell(void)
{
    sidebar_cell *cell = [[sidebar_cell alloc] initWithFrame:NSZeroRect];
    cell.identifier           = @"sidebar";
    cell.accessibilityElement = YES;
    cell.accessibilityRole    = NSAccessibilityStaticTextRole;

    NSTextField *text  = cell_label(cell, nil);
    text.lineBreakMode = NSLineBreakByTruncatingTail;
    cell.textField     = text;
    cell.count = cell_label(cell, count_font());
    cell.star  = cell_label(cell, star_font());
    cell.count.identifier = @"sidebar.count";
    cell.count.alignment  = NSTextAlignmentRight;
    cell.star.identifier  = @"sidebar.star";
    cell.star.stringValue = star_glyph;
    [NSLayoutConstraint activateConstraints:@[
        [text.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:shared_look_sidebar_text_pad],
        [text.trailingAnchor constraintLessThanOrEqualToAnchor:cell.count.leadingAnchor constant:-count_gap],
        [cell.count.trailingAnchor constraintEqualToAnchor:cell.star.leadingAnchor constant:-count_gap],
        [cell.star.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-shared_look_sidebar_count_pad],
    ]];
    return cell;
}

/* shared_sidebar_cell — documented in shared_sidebar.h.                     */
NSTableCellView *
shared_sidebar_cell(NSTableView *table, NSString *label, BOOL header, NSNumber *count, BOOL favorite)
{
    sidebar_cell *cell = [table makeViewWithIdentifier:@"sidebar" owner:nil] ?: new_cell();
    cell.textField.stringValue = label;
    cell.textField.font        = label_font(header);
    cell.textField.textColor   = header ? NSColor.secondaryLabelColor : NSColor.labelColor;
    cell.count.stringValue     = count != nil ? count.stringValue : @"";
    cell.star.hidden           = !favorite;
    cell.accessibilityValue    = [NSString stringWithFormat:@"%@%@%@", shared_ui_label_name(label),
                                  count != nil ? [@", " stringByAppendingString:count.stringValue] : @"",
                                  favorite ? @", favorite" : @""];
    return cell;
}

/* shared_sidebar_label_width — documented in shared_sidebar.h.              */
CGFloat
shared_sidebar_label_width(NSString *label, BOOL header, NSNumber *count)
{
    CGFloat width = [label sizeWithAttributes:@{ NSFontAttributeName: label_font(header) }].width;
    if (count != nil) {
        width += count_gap + [count.stringValue sizeWithAttributes:@{ NSFontAttributeName: count_font() }].width;
    }
    width += count_gap + [star_glyph sizeWithAttributes:@{ NSFontAttributeName: star_font() }].width;
    return shared_look_sidebar_text_pad + ceil(width) + shared_look_sidebar_count_pad;
}

/* shared_sidebar_host — documented in shared_sidebar.h.                     */
NSView *
shared_sidebar_host(NSTableView *table)
{
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"main"];
    column.resizingMask   = NSTableColumnAutoresizingMask;
    [table addTableColumn:column];
    table.style                   = NSTableViewStyleSourceList;
    table.headerView              = nil;
    table.rowHeight               = shared_look_sidebar_row_h;
    table.allowsMultipleSelection = NO;
    table.allowsEmptySelection    = NO;      /* a ⌘-click cannot deselect: the window always lists something */
    table.focusRingType           = NSFocusRingTypeNone;
    table.backgroundColor         = NSColor.clearColor;

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView        = table;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers  = YES;
    scroll.drawsBackground     = NO;

    /* The material BEHIND the list, a sibling under it: with the material as
     * an ancestor, or the source list's own background (which the clear
     * colour above turns off), the text is drawn vibrant, brighter than the
     * rest of the window's.                                                 */
    NSVisualEffectView *back = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    back.material     = NSVisualEffectMaterialSidebar;
    back.blendingMode = NSVisualEffectBlendingModeBehindWindow;

    NSView *host = [[NSView alloc] initWithFrame:NSZeroRect];
    host.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSView *view in @[back, scroll]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [host addSubview:view];
        shared_ui_pin_edges(view, host);
    }
    return host;
}

/* ── A tag's questions ──────────────────────────────────────────────────── */

/*
 * grid_label — a label in the Edit Tag panel.
 *
 * Inputs:
 *   text — its text
 *   font — its font
 *
 * Output: the label.
 */
static NSTextField *
grid_label(NSString *text, NSFont *font)
{
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = font;
    return label;
}

/* shared_tag_panel_show — documented in shared_sidebar.h.                   */
void
shared_tag_panel_show(NSWindow *window, NSString *name, NSString *emoji, BOOL favorite,
                      NSString *(^save)(NSString *emoji, BOOL favorite))
{
    NSFont      *font = [NSFont systemFontOfSize:shared_look_ui_font];
    NSTextField *slot = shared_ui_emoji_field(emoji);
    slot.identifier   = @"tag-emoji";
    NSButton *box = [NSButton checkboxWithTitle:@"" target:nil action:NULL];
    box.accessibilityLabel = @"Show in the Favorites bar";
    box.identifier         = @"tag-favorite";
    box.state              = favorite ? NSControlStateValueOn : NSControlStateValueOff;
    NSTextField *fixed = grid_label(name, [NSFont boldSystemFontOfSize:shared_look_ui_font]);
    fixed.toolTip      = @"A tag keeps its name: it is the same tag wherever it is used.";

    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[grid_label(@"Tag:", font),      fixed],
        @[grid_label(@"Emoji:", font),    slot],
        @[grid_label(@"Favorite:", font), box],
    ]];
    grid.rowSpacing    = shared_look_tool_btn_gap;
    grid.columnSpacing = shared_look_tool_btn_gap;
    for (NSInteger row = 0; row < grid.numberOfRows; row++) {
        [grid rowAtIndex:row].yPlacement = NSGridCellPlacementCenter;
    }

    SharedToolPanel *panel = [SharedToolPanel
        panel_with_title:@"Edit Tag" headline:@"" subtitle:nil symbol:nil content:grid
                 buttons:@[@"OK", @"Cancel"] destructive:-1
                 handler:^NSString *(NSInteger index) {
        if (index != 0) return nil;                  /* Cancel */
        return save([slot.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet],
                    box.state == NSControlStateValueOn);
    }];
    [panel show_over:window];
    [panel.window makeFirstResponder:slot];
}

/* shared_tag_confirm_clear — documented in shared_sidebar.h.                */
void
shared_tag_confirm_clear(NSWindow *window, NSString *name, NSUInteger count, NSString *ours, NSString *theirs,
                         void (^done)(BOOL confirmed))
{
    NSString *title = [NSString stringWithFormat:@"Are you sure you want to remove the tag %@ from %lu %@%@?",
                       name, (unsigned long)count, ours, count == 1 ? @"" : @"s"];
    NSString *all_ours   = [NSString stringWithFormat:@"All %@s", ours.capitalizedString];
    NSString *all_theirs = [NSString stringWithFormat:@"All %@s", theirs.capitalizedString];
    NSString *note = [NSString stringWithFormat:
        @"Removing from %@ will hide %@ in the sidebar, but it will still be available in the tags list. "
        @"To delete, it must be removed from %@ and %@.", all_ours, name, all_ours, all_theirs];
    shared_ui_confirm(window, title, note, @"Remove", YES, done);
}
