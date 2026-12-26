/*
 * test_ui.h — what the interface tests share: finding a control in a window,
 * choosing a command, reading a list's cell, and light and dark snapshots.
 * For a program linked with the app's own objects; needs no Screen Recording
 * or Accessibility permission.
 */
#ifndef TEST_UI_H
#define TEST_UI_H

#import <Cocoa/Cocoa.h>

#import "shared_commands.h"

#include "test_check.h"

/*
 * find — the first view of a class under another, with a given title if it is
 * a button.
 *
 * Inputs:
 *   root  — where to look
 *   class — the class
 *   title — the button's title; nil for any
 *
 * Output: the view, or nil.
 */
static inline id
find(NSView *root, Class class, NSString *title)
{
    if ([root isKindOfClass:class] && (title == nil || [((NSButton *)root).title isEqualToString:title])) {
        return root;
    }
    for (NSView *view in root.subviews) {
        id found = view.hidden ? nil : find(view, class, title);

        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * window_with — a visible window that has a button of some title.
 *
 * Inputs:
 *   title — the button's title
 *
 * Output: the window, or nil.
 */
static inline NSWindow *
window_with(NSString *title)
{
    for (NSWindow *window in NSApp.windows) {
        if (window.visible && find(window.contentView, NSButton.class, title) != nil) {
            return window;
        }
    }
    return nil;
}

/*
 * snapshot — render a window, title bar included, to two PNGs, light and dark.
 *
 * Inputs:
 *   window — the window
 *   dir    — the folder
 *   name   — the files' name, without -light or -dark
 */
static inline void
snapshot(NSWindow *window, NSString *dir, NSString *name)
{
    static NSString *const looks[] = { @"light", @"dark" };

    for (int i = 0; i < 2; i++) {
        NSView *frame = window.contentView.superview;
        NSString *file = [NSString stringWithFormat:@"%@/%@-%@.png", dir, name, looks[i]];
        NSBitmapImageRep *rep;

        window.appearance = [NSAppearance appearanceNamed:i == 0 ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
        [frame layoutSubtreeIfNeeded];
        check_spin(0.2);
        [window displayIfNeeded];
        rep = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];
        [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:rep];
        check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:file atomically:YES],
              [@"snapshot: " stringByAppendingString:file.lastPathComponent]);
    }
    window.appearance = nil;
}

/*
 * menu_item — a command's menu item, brought up to date.
 *
 * Inputs:
 *   ident — the command
 *
 * Output: the item, or nil.
 */
static inline NSMenuItem *
menu_item(NSString *ident)
{
    for (NSMenuItem *menu in NSApp.mainMenu.itemArray) {
        for (NSMenuItem *item in menu.submenu.itemArray) {
            if ([shared_command_ident(item) isEqualToString:ident]) {
                [menu.submenu update];
                return item;
            }
        }
    }
    return nil;
}

/*
 * choose — choose a command from the menu bar.
 *
 * Inputs:
 *   ident — the command
 */
static inline void
choose(NSString *ident)
{
    NSMenuItem *item = menu_item(ident);

    [NSApp sendAction:item.action to:item.target from:item];
}

/*
 * cell_text — what a list shows in a cell.
 *
 * Inputs:
 *   table — the list
 *   row   — the row
 *   ident — the column
 *
 * Output: the text.
 */
static inline NSString *
cell_text(NSTableView *table, NSInteger row, NSString *ident)
{
    NSTableCellView *cell = [table viewAtColumn:[table columnWithIdentifier:ident] row:row makeIfNecessary:YES];

    return cell.textField.stringValue;
}

#endif /* TEST_UI_H */
