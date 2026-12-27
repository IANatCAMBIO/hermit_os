/*
 * window_parts.m — see window_parts.h.
 */
#import "window_parts.h"

#import "shared_ui.h"

#include "identity.h"
#include "look.h"

/*
 * list_window_set_up — see window_parts.h.
 */
void
list_window_set_up(NSWindow *window, NSString *title, NSString *ident,
                   id<NSWindowDelegate, NSToolbarDelegate> delegate)
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:[@"sparrow." stringByAppendingString:ident]];

    window.title = [@SPARROW_APP_NAME " - " stringByAppendingString:title];
    window.releasedWhenClosed = NO;
    window.delegate = delegate;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    toolbar.delegate = delegate;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbar = toolbar;
    if (![window setFrameUsingName:ident]) {
        [window center];
    }
    window.frameAutosaveName = ident;
}

/*
 * list_window_fill — see window_parts.h.
 */
void
list_window_fill(NSWindow *window, NSView *panes, NSTextField *__strong *status, NSTextField *__strong *message)
{
    NSView *content = window.contentView;
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    NSLayoutGuide *bar = [[NSLayoutGuide alloc] init];

    panes.translatesAutoresizingMaskIntoConstraints = NO;
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:panes];
    [content addSubview:line];
    [content addLayoutGuide:bar];
    *status = shared_ui_status_label(content, bar.centerYAnchor, NSTextAlignmentLeft);
    *message = shared_ui_status_label(content, bar.centerYAnchor, NSTextAlignmentRight);
    [NSLayoutConstraint activateConstraints:@[
        [panes.topAnchor constraintEqualToAnchor:content.topAnchor],
        [panes.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [panes.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [panes.bottomAnchor constraintEqualToAnchor:line.topAnchor],
        [line.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [line.heightAnchor constraintEqualToConstant:1],
        [line.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [bar.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [bar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [(*status).leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:shared_look_status_inset],
        [(*message).trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-shared_look_status_inset],
        [(*message).leadingAnchor constraintGreaterThanOrEqualToAnchor:(*status).trailingAnchor
                                                              constant:shared_look_status_inset],
    ]];
    [content layoutSubtreeIfNeeded];
}

/*
 * list_window_search_item — see window_parts.h.
 */
NSSearchToolbarItem *
list_window_search_item(NSToolbarItemIdentifier ident, id<NSSearchFieldDelegate> delegate)
{
    NSSearchToolbarItem *item = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
    NSSearchField *field = item.searchField;

    item.preferredWidthForSearchField = shared_look_toolbar_search_w;
    field.placeholderString = @"Search";
    field.focusRingType = NSFocusRingTypeNone;
    field.delegate = delegate;
    [field.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
    return item;
}

/*
 * list_cell — see window_parts.h.
 */
NSTableCellView *
list_cell(NSTableView *table, NSString *ident, BOOL has_icon)
{
    NSTableCellView *cell = [table makeViewWithIdentifier:ident owner:nil];
    NSTextField *text;

    if (cell != nil) {
        return cell;
    }
    text = [NSTextField labelWithString:@""];
    cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    cell.identifier = ident;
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
    return cell;
}
