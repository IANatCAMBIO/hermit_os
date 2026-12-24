/*
 * shared_ui_test.m — the helpers that need no window: colours, glyphs,
 * image views, tag labels, formatting, the picker kinds, the table's
 * activation rule, the split controller's width report, the command
 * table (items, dispatch, validation) and the Settings window's sections
 * (built off screen).  The apps' own UI probes exercise
 * the panels and tables on screen.
 */

#import "shared_commands.h"
#import "shared_day_planner.h"
#import "shared_settings.h"
#import "shared_sidebar.h"
#import "shared_ui.h"
#import "shared_tool_panel.h"

#include "test_check.h"
#import "shared_favorites.h"
#import "shared_menus.h"
#include "shared_order.h"

#include <stdlib.h>
#include <string.h>

/*
 * TestClicks — a button target that counts the clicks it receives.
 */
@interface TestClicks : NSObject
@property (nonatomic, assign) int count;
@end

@implementation TestClicks

/*
 * clicked: — one more.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
clicked:(id)sender
{
    self.count++;
}

@end

/*
 * mouse — a left-button event over a point of a window, queued for the
 * window's tracking loop (shared_favorite_button reads its drags and the
 * release from the queue).
 *
 * Inputs:
 *   type   — down, dragged or up
 *   window — the window
 *   at     — the point, in the window's coordinates
 *
 * Output: the event, also posted.
 */
static NSEvent *
mouse(NSEventType type, NSWindow *window, NSPoint at)
{
    NSEvent *event = [NSEvent mouseEventWithType:type location:at modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:window.windowNumber context:nil
                                     eventNumber:0 clickCount:1 pressure:1.0];
    [NSApp postEvent:event atStart:NO];
    return event;
}

/* A two-command table, one of each scope, and a module handling it. */
static const shared_command_t test_commands[] = {
    { @"test-new",    @"New Thing",  @"n", NSEventModifierFlagCommand, SharedCommandScopeApp,
      @"plus", @"Make a thing" },
    { @"test-toggle", @"Hide Panel", @"",  0,                          SharedCommandScopeWindow,
      @"eye.slash", nil },
};

static int  runs;           /* how many times a handler ran               */
static id   run_param;      /* the parameter the last run carried         */
static BOOL panel_hidden;   /* the toggle's state                         */

/*
 * run_new — the test's "new" handler: counts, keeps the parameter.
 *
 * Inputs:
 *   target — unused
 *   sender — the item
 */
static void
run_new(id target, id sender)
{
    runs++;
    run_param = shared_command_param(sender);
}

/*
 * run_toggle — the test's toggle handler.
 *
 * Inputs:
 *   target — unused
 *   sender — the item (unused)
 */
static void
run_toggle(id target, id sender)
{
    panel_hidden = !panel_hidden;
}

/*
 * validate_toggle — the toggle's other face while the panel is hidden;
 * disabled when the target says so.
 *
 * Inputs:
 *   target — an NSNumber: NO disables the command
 *   item   — the item (unused)
 *   state  — adjusted
 *
 * Output: whether the command may run.
 */
static BOOL
validate_toggle(id target, id item, SharedCommandState *state)
{
    shared_command_state_set(state, panel_hidden ? @"Show Panel" : nil,
                             panel_hidden ? @"eye" : nil, panel_hidden);
    return [target boolValue];
}

static const shared_command_handler_t test_handlers[] = {
    { @"test-new",    run_new,    NULL            },
    { @"test-toggle", run_toggle, validate_toggle },
};
#define TEST_HANDLER_COUNT (sizeof test_handlers / sizeof test_handlers[0])

/* A one-column table's rows, for the reload checks. */
@interface name_list : NSObject <NSTableViewDataSource>
@property (nonatomic, copy) NSArray<NSString *> *names;
@end

@implementation name_list
/*
 * numberOfRowsInTableView: — one row per name.
 *
 * Inputs:
 *   table — the table (unused)
 *
 * Output: the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)self.names.count;
}
@end

/*
 * main — run the checks.
 *
 * Output: 0 when every check passed.
 */
/*
 * check_planner_day — the day planner when midnight passes: on today it
 * moves to the new today, on another day it stays on that date.
 */
static void
check_planner_day(void)
{
    SharedDayPlanner *planner   = [[SharedDayPlanner alloc] init_with_delegate:nil];
    NSCalendar       *cal       = NSCalendar.currentCalendar;
    NSDate           *today     = [cal startOfDayForDate:NSDate.date];
    NSDate           *yesterday = [cal dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:today options:0];

    int before[] = { 0, 1, 3 }, after[] = { 0, 0, 2 };
    for (int i = 0; i < 3; i++) {
        [planner setValue:@(before[i]) forKey:@"days_offset"];
        [planner setValue:yesterday forKey:@"today"];
        [NSNotificationCenter.defaultCenter postNotificationName:NSCalendarDayChangedNotification object:nil];
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        check([[planner valueForKey:@"days_offset"] intValue] == after[i],
              "planner: midnight passes on today, on tomorrow and on a later day");
    }
    [planner shut_down];
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];

        /* The Settings window: a row of tabs over the shown section's
         * pane; choosing a section swaps the pane and the title, and only
         * a section with a table lets the window grow taller. */
        @autoreleasepool {
            NSScrollView *table = [[NSScrollView alloc] initWithFrame:NSZeroRect];
            table.translatesAutoresizingMaskIntoConstraints = NO;
            [table.heightAnchor constraintGreaterThanOrEqualToConstant:shared_look_settings_table_h].active = YES;
            NSButton *box = [NSButton checkboxWithTitle:@"A setting" target:nil action:NULL];
            shared_settings_section *plain = [[shared_settings_section alloc]
                init_with_ident:@"plain" label:@"Plain" symbol:@"gearshape" colour:NSColor.systemBlueColor rows:@[box]];
            shared_settings_section *tables = [[shared_settings_section alloc]
                init_with_ident:@"tables" label:@"Two Words" symbol:@"globe" colour:NSColor.systemRedColor rows:@[table]];
            check(!plain.stretches && tables.stretches && plain.tile.size.width == shared_look_settings_icon,
                  "settings: a section with a table stretches, one without does not; tiles are the look's size");
            shared_settings_window *settings = [[shared_settings_window alloc] init];
            [settings install_sections:@[plain, tables]];
            NSWindow *window = settings.window;
            check([settings.shown_section isEqualToString:@"plain"] && [window.title isEqualToString:@"Plain"] &&
                  box.window == window && table.window == nil,
                  "settings: the first section is shown and named in the title");
            check(window.contentMinSize.width >= shared_look_settings_w &&
                  window.contentMaxSize.height == window.contentMinSize.height,
                  "settings: at least the settings width; a plain section fixes the height");
            [settings show_section:@"tables"];
            check([window.title isEqualToString:@"Two Words"] && table.window == window && box.window == nil &&
                  window.contentMaxSize.height > window.contentMinSize.height,
                  "settings: choosing a section swaps the pane; a table lets the window grow");
            [settings show_section:@"no such section"];
            check([settings.shown_section isEqualToString:@"tables"], "settings: an unknown section is ignored");
            [window close];
        }

        /* Colours: one object per value, resolving per appearance. */
        NSColor *hero = shared_ui_color(shared_look_hero);
        check(hero != nil && shared_ui_color(shared_look_hero) == hero,
              "shared_ui_color keeps one colour per value");
        check(shared_ui_color(shared_look_due_today) != hero, "and another value is another colour");
        check(shared_look_pick(shared_look_due_today, true).r == shared_look_due_today.dark.r &&
              shared_look_pick(shared_look_due_today, false).r == shared_look_due_today.light.r,
              "shared_look_pick takes the dark or the light value");

        /* Glyphs: template images, cached per name and size. */
        NSImage *plus = shared_ui_symbol(@"plus", 0.0);
        check(plus != nil && plus.template && shared_ui_symbol(@"plus", 0.0) == plus,
              "shared_ui_symbol makes a template glyph, once per name and size");
        check(shared_ui_symbol(@"plus", 16.0) != plus, "a sized glyph is another image");
        check(shared_ui_symbol(@"no.such.symbol.shared", 0.0) == nil, "and nil for an unknown name");

        /* An image view is framed before it gets its image. */
        NSImageView *view = shared_ui_image_view(plus, 24, 16);
        check(NSEqualSizes(view.frame.size, NSMakeSize(24, 16)) && view.image == plus,
              "shared_ui_image_view makes its view at the final size");

        /* Tag labels. */
        check([shared_ui_tag_label(@"🛒", @"Errands") isEqualToString:@"🛒  Errands"],
              "tag label: emoji, two spaces, name");
        check([shared_ui_tag_label(@"", @"Someday") isEqualToString:@"Someday"] &&
              [shared_ui_tag_label(nil, @"Someday") isEqualToString:@"Someday"],
              "tag label: the name alone without an emoji");
        check([shared_ui_label_name(@"🛒  Errands") isEqualToString:@"Errands"] &&
              [shared_ui_label_name(@"Someday") isEqualToString:@"Someday"],
              "label name: the name after the emoji, or the whole label");

        /* Formatting. */
        check([shared_ui_format_bytes(0) length] > 0 &&
              [shared_ui_format_bytes(12300000) containsString:@"MB"],
              "format bytes: Finder's style");
        check([shared_ui_format_date(0, shared_ui_date_iso) length] == 10,
              "format date: the ISO pattern is ten characters");

        /* The emoji slot keeps one character and is the shared width. */
        NSTextField *emoji = shared_ui_emoji_field(@"🧪");
        check([emoji.stringValue isEqualToString:@"🧪"] && emoji.editable,
              "the emoji slot starts with the tag's emoji, editable");
        NSWindow *slot_window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 60)
                                                            styleMask:NSWindowStyleMaskBorderless
                                                              backing:NSBackingStoreBuffered defer:NO];
        [slot_window.contentView addSubview:emoji];
        [slot_window makeFirstResponder:emoji];
        check_spin(0.1);
        check([emoji.currentEditor.className isEqualToString:@"SharedEmojiEditor"],
              "it edits in its own field editor, the one that opens the picker on a click, and keeps it");

        /* Saved orders: the saved ids first, the rest in their order. */
        int64_t ids[] = { 10, 20, 30, 40 };
        int *order = shared_order_permutation(ids, 4, "30,junk,99,10");
        check(order != NULL && order[0] == 2 && order[1] == 0 && order[2] == 1 && order[3] == 3,
              "order: the saved ids first in their sequence, unknown tokens skipped, the rest after");
        free(order);
        check(shared_order_permutation(ids, 4, NULL) == NULL && shared_order_permutation(ids, 4, "") == NULL &&
              shared_order_permutation(ids, 1, "10") == NULL,
              "order: nothing to do without a saved order or a second id");
        char *text = shared_order_text((int64_t[]){ 30, 0, 10 }, 3);
        check(text != NULL && strcmp(text, "30,10") == 0, "order text: comma separated, zero ids skipped");
        free(text);
        check(shared_order_text((int64_t[]){ 0 }, 1) == NULL && shared_order_text(NULL, 0) == NULL,
              "order text: NULL with nothing to store");

        /* Favorite buttons: placed in a row, dragged into another order,
         * clicked when not dragged. */
        NSWindow *bar_window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, shared_look_favorites_bar_h)
                                                           styleMask:NSWindowStyleMaskBorderless
                                                             backing:NSBackingStoreBuffered defer:NO];
        NSView *strip = bar_window.contentView;
        shared_favorite_button *alpha = [[shared_favorite_button alloc] init_with_title:@"Alpha" tag_id:1];
        shared_favorite_button *beta  = [[shared_favorite_button alloc] init_with_title:@"Beta" tag_id:2];
        shared_favorite_button *gamma = [[shared_favorite_button alloc] init_with_title:@"A rather long tag name"
                                                                             tag_id:3];
        for (NSView *v in @[alpha, beta, gamma]) [strip addSubview:v];
        CGFloat row_w = shared_place_favorites(@[alpha, beta, gamma], NO);
        check(alpha.tag_id == 1 && NSWidth(alpha.frame) == shared_look_favorite_btn_min_w &&
              NSWidth(gamma.frame) > shared_look_favorite_btn_min_w,
              "a favorite button is at least the least width, wider for a long title");
        check(NSMinX(alpha.frame) == shared_look_favorites_pad &&
              NSMinX(beta.frame) == NSMaxX(alpha.frame) + shared_look_favorite_gap &&
              NSMinX(gamma.frame) == NSMaxX(beta.frame) + shared_look_favorite_gap &&
              row_w == NSMaxX(gamma.frame) + shared_look_favorites_pad &&
              NSMidY(alpha.frame) == shared_look_favorites_bar_h / 2.0,
              "placed in a row from the left, a gap apart, centred");
        __block NSArray<shared_favorite_button *> *got = nil;
        TestClicks *clicks = [[TestClicks alloc] init];
        alpha.reordered = ^(NSArray<shared_favorite_button *> *row) { got = row; };
        alpha.target    = clicks;
        alpha.action    = @selector(clicked:);
        NSPoint from = NSMakePoint(NSMidX(alpha.frame), NSMidY(alpha.frame));
        NSPoint past = NSMakePoint(NSMaxX(gamma.frame) - 10.0, from.y);
        mouse(NSEventTypeLeftMouseDragged, bar_window, NSMakePoint(from.x + 20.0, from.y));
        mouse(NSEventTypeLeftMouseDragged, bar_window, past);
        mouse(NSEventTypeLeftMouseUp, bar_window, past);
        [alpha mouseDown:mouse(NSEventTypeLeftMouseDown, bar_window, from)];
        check([got isEqualToArray:@[beta, gamma, alpha]] && clicks.count == 0,
              "dragging the first button past the others reports it last, and is no click");
        check_spin(shared_look_favorite_slide_s * 2);
        check(NSMinX(beta.frame) == shared_look_favorites_pad && NSMinX(alpha.frame) > NSMinX(gamma.frame),
              "and the row slides into the new order");
        got = nil;
        from = NSMakePoint(NSMidX(alpha.frame), NSMidY(alpha.frame));
        mouse(NSEventTypeLeftMouseDragged, bar_window, NSMakePoint(from.x + 1.0, from.y));
        mouse(NSEventTypeLeftMouseUp, bar_window, NSMakePoint(from.x + 1.0, from.y));
        [alpha mouseDown:mouse(NSEventTypeLeftMouseDown, bar_window, from)];
        check(got == nil && clicks.count == 1 && alpha.state == NSControlStateValueOn,
              "a press that hardly moves is a click: the action, the button lit");
        dispatch_async(dispatch_get_main_queue(), ^{            /* runs inside the tracking loop */
            [alpha removeFromSuperview];
            mouse(NSEventTypeLeftMouseDragged, bar_window, past);
        });
        [alpha mouseDown:mouse(NSEventTypeLeftMouseDown, bar_window, from)];
        check(got == nil && clicks.count == 1, "a reload of the strip during a press ends it");

        /* The bar: the saved order, the lit button, what a click and a drag
         * tell the app, and its hint. */
        shared_favorites_bar *bar = [[shared_favorites_bar alloc] initWithFrame:NSMakeRect(0, 0, 400, shared_look_favorites_bar_h + 1)];
        NSView *bar_strip = ((NSScrollView *)bar.subviews[0]).documentView;
        __block int64_t   chosen = 0;
        __block NSString *saved  = nil;
        bar.chosen    = ^(int64_t ident) { chosen = ident; };
        bar.reordered = ^(const char *order) { saved = @(order); };
        bar_window.contentView = bar;
        [bar layoutSubtreeIfNeeded];
        check(!bar.subviews[1].hidden, "favorites bar: with none, it says how to make one");
        [bar show_titles:@[@"One", @"Two", @"All"] idents:@[@1, @2, @-1] order:"-1,2"];
        bar.selected = 2;
        [bar layoutSubtreeIfNeeded];
        NSArray<shared_favorite_button *> *row = (NSArray<shared_favorite_button *> *)bar_strip.subviews.copy;
        check(bar.subviews[1].hidden && row.count == 3 && row[0].tag_id == -1 && row[1].tag_id == 2 && row[2].tag_id == 1 &&
              NSWidth(bar_strip.frame) == 400, "favorites bar: the saved order, one it does not name last");
        check(row[1].state == NSControlStateValueOn && row[0].state == NSControlStateValueOff, "favorites bar: the selected row's button is lit");
        [row[0] performClick:nil];
        check(chosen == -1 && row[0].state == NSControlStateValueOff && row[1].state == NSControlStateValueOn,
              "favorites bar: a click tells the app; the light stays with the selection");
        from = [bar_strip convertPoint:NSMakePoint(NSMidX(row[0].frame), NSMidY(row[0].frame)) toView:nil];
        past = [bar_strip convertPoint:NSMakePoint(NSMaxX(row[2].frame), NSMidY(row[0].frame)) toView:nil];
        mouse(NSEventTypeLeftMouseDragged, bar_window, past);
        mouse(NSEventTypeLeftMouseUp, bar_window, past);
        [row[0] mouseDown:mouse(NSEventTypeLeftMouseDown, bar_window, from)];
        check([saved isEqualToString:@"2,1,-1"], "favorites bar: a drag gives the new order to save");

        /* The menu bar's standard parts. */
        NSMenu *menu_bar = [[NSMenu alloc] init];
        shared_menu_add_app_items(shared_menu_add(menu_bar, @"App"), @"App");
        shared_menu_add_edit_items(shared_menu_add(menu_bar, @"Edit"));
        shared_menu_add_window_menu(menu_bar, @[shared_menu_item(@"Own", @selector(own:), @"", 0)]);
        NSMutableArray<NSString *> *said = [NSMutableArray array];
        for (NSMenuItem *menu in menu_bar.itemArray) {
            for (NSMenuItem *item in menu.submenu.itemArray) [said addObject:item.separatorItem ? @"-" : item.title];
        }
        check([[said componentsJoinedByString:@"|"] isEqualToString:
                  @"Services|-|Hide App|Hide Others|Show All|-|Quit App|"
                  @"Undo|Redo|-|Cut|Copy|Paste|Delete|Select All|"
                  @"Minimize|Zoom|-|Own|-|Bring All to Front"] &&
              NSApp.windowsMenu == menu_bar.itemArray[2].submenu && NSApp.servicesMenu != nil,
              "menus: the app menu's end, the Edit items and the Window menu, the app's items inside");

        /* The table: Return with a selection sends the double action. */
        SharedTable *table = [[SharedTable alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        check(!table.by_key && shared_ui_activated_rows(table).count == 0,
              "activated rows: none for a double-click on no row");

        /* A reload keeps the selection on the same items, not row numbers. */
        name_list *names = [[name_list alloc] init];
        names.names      = @[@"b", @"c"];
        [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"name"]];
        table.dataSource = names;
        [table reloadData];
        [table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];
        names.names = @[@"a", @"b", @"c"];
        shared_ui_reload_keeping_selection(table, @[@"b", @"c"], names.names);
        check([table.selectedRowIndexes isEqualToIndexSet:[NSIndexSet indexSetWithIndex:2]],
              "reload: the selected item stays selected when a row comes in above it");
        names.names = @[@"a", @"b", @"d"];
        shared_ui_reload_keeping_selection(table, @[@"a", @"b", @"c"], names.names);
        check(table.selectedRowIndexes.count == 0, "reload: an item that is gone selects nothing in its place");
        table.dataSource = nil;

        /* A sidebar's one column follows its pane. */
        SharedTable *list = [[SharedTable alloc] initWithFrame:NSZeroRect];
        NSView *list_host = shared_sidebar_host(list);
        list_host.translatesAutoresizingMaskIntoConstraints = YES;
        list_host.frame = NSMakeRect(0, 0, 180, 100);
        [list_host layoutSubtreeIfNeeded];
        CGFloat list_width = list.tableColumns.firstObject.width;
        list_host.frame = NSMakeRect(0, 0, 350, 100);
        [list_host layoutSubtreeIfNeeded];
        check(fabs(list.tableColumns.firstObject.width - list_width - 170.0) < 0.5,
              "sidebar: the column widens with the pane");

        /* The split controller reports its sidebar's width once shown. */
        SharedSplitController *split = [[SharedSplitController alloc] init];
        __block NSInteger reported = -1, reported_index = -1;
        split.width_changed = ^(NSInteger index, NSInteger width) {
            reported_index = index;
            reported       = width;
        };
        NSView *side = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        NSView *rest = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
        NSSplitViewItem *side_item = shared_ui_pane_item(side, 160);
        side_item.holdingPriority = NSLayoutPriorityDefaultLow + 1;   /* the rest absorbs resizes */
        [split addSplitViewItem:side_item];
        [split addSplitViewItem:shared_ui_pane_item(rest, 100)];
        split.view.frame = NSMakeRect(0, 0, 600, 100);
        [split.view layoutSubtreeIfNeeded];
        [split.splitView setPosition:233 ofDividerAtIndex:0];
        [split.view layoutSubtreeIfNeeded];
        check_wait(^bool { return reported == 233; }, 2.0);
        check(reported == 233 && reported_index == 0, "the split controller reports the sidebar's width");
        split.splitViewItems.firstObject.collapsed = YES;
        reported = -1;
        [split.splitView setPosition:0 ofDividerAtIndex:0];
        check_spin(0.2);
        check(reported == -1, "and nothing while the sidebar is collapsed");
        NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
        NSSplitViewItem *panel_item = shared_ui_pane_item(panel, 100);
        panel_item.holdingPriority = NSLayoutPriorityDefaultLow + 1;
        [split addSplitViewItem:panel_item];
        [split.view layoutSubtreeIfNeeded];
        [split.splitView setPosition:420 ofDividerAtIndex:1];
        [split.view layoutSubtreeIfNeeded];
        check_wait(^bool { return reported_index == 2; }, 2.0);
        check(reported_index == 2 && reported == 600 - 420 - split.splitView.dividerThickness,
              "a panel at the right reports its width under its index");

        /* The command table: items made from it, dispatch and validation
         * through a handler table. */
        shared_commands_install(test_commands, sizeof test_commands / sizeof test_commands[0]);
        size_t n = 0;
        check(shared_commands_table(&n) == test_commands && n == 2,
              "shared_commands_table is the installed table");
        check(shared_command_find(@"test-new") == &test_commands[0] &&
              shared_command_find(@"nope") == NULL,
              "shared_command_find: a row by identifier, NULL for an unknown one");
        NSMenuItem *new_item = shared_command_menu_item(@"test-new", @42);
        check([new_item.title isEqualToString:@"New Thing"] &&
              [new_item.keyEquivalent isEqualToString:@"n"] &&
              new_item.keyEquivalentModifierMask == NSEventModifierFlagCommand &&
              new_item.action == @selector(run_app_command:) &&
              [shared_command_ident(new_item) isEqualToString:@"test-new"] &&
              [shared_command_param(new_item) isEqual:@42],
              "a menu item: title, shortcut, the app action, its identifier and parameter");
        NSMenuItem *toggle_item = shared_command_menu_item(@"test-toggle", nil);
        check(toggle_item.target == nil && toggle_item.action == @selector(run_command:),
              "a window-scope item goes up the responder chain");
        NSToolbarItem *bar_item = shared_command_toolbar_item(@"test-new");
        check([bar_item.itemIdentifier isEqualToString:@"test-new"] &&
              [bar_item.toolTip isEqualToString:@"Make a thing"] &&
              bar_item.image == shared_ui_symbol(@"plus", 0.0),
              "a toolbar item: the identifier, the tooltip, the glyph");
        NSMenu *hold_menu = [[NSMenu alloc] init];
        NSToolbarItem *menu_bar_item = shared_command_menu_toolbar_item(@"test-toggle", hold_menu);
        check([menu_bar_item isKindOfClass:NSMenuToolbarItem.class] &&
              ((NSMenuToolbarItem *)menu_bar_item).menu == hold_menu &&
              !((NSMenuToolbarItem *)menu_bar_item).showsIndicator &&
              menu_bar_item.action == @selector(run_command:) &&
              [menu_bar_item.itemIdentifier isEqualToString:@"test-toggle"],
              "a menu toolbar item: the command's action on a click, the menu on a hold, no indicator");
        NSButton *button = shared_command_button(@"test-toggle");
        check([shared_command_ident(button) isEqualToString:@"test-toggle"] &&
              [button.toolTip isEqualToString:@"Hide Panel"] && !button.bordered,
              "a button: the identifier, the title as tooltip when there is none");
        check([shared_command_tooltip(@"test-toggle") isEqualToString:@"Hide Panel"],
              "shared_command_tooltip falls back to the title");

        check(shared_command_run(test_handlers, TEST_HANDLER_COUNT, nil, new_item) &&
              runs == 1 && [run_param isEqual:@42],
              "shared_command_run finds the handler and passes the sender");
        check(!shared_command_run(test_handlers, TEST_HANDLER_COUNT, nil, @"not an item") &&
              runs == 1, "and does nothing for anything else");

        BOOL handled = NO;
        check(shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @YES, toggle_item, &handled) &&
              handled && toggle_item.enabled && [toggle_item.title isEqualToString:@"Hide Panel"] &&
              toggle_item.state == NSControlStateValueOff,
              "validate: the table's face while the handler leaves the state alone");
        shared_command_run(test_handlers, TEST_HANDLER_COUNT, nil, toggle_item);
        shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @YES, toggle_item, NULL);
        shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @YES, button, NULL);
        check([toggle_item.title isEqualToString:@"Show Panel"] &&
              toggle_item.state == NSControlStateValueOn &&
              [button.toolTip isEqualToString:@"Show Panel"] &&
              button.image == shared_ui_symbol(@"eye", shared_look_cmd_btn_icon),
              "after a run, the other face on the menu item and the button alike");
        check(!shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @NO, toggle_item, &handled) &&
              handled && !toggle_item.enabled,
              "a handler's NO disables the item");
        SharedCommandState *state = shared_command_state(test_handlers, TEST_HANDLER_COUNT, @YES,
                                                         @"test-toggle");
        check(state.enabled && state.checked && [state.icon isEqualToString:@"eye"],
              "shared_command_state answers without an item");
        check(shared_command_state(test_handlers, TEST_HANDLER_COUNT, @YES, @"nope") == nil,
              "and nil for a command the table lacks");
        NSMenuItem *titled = shared_command_menu_item(@"test-toggle", @1);
        titled.title = @"A Tag";
        shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @YES, titled, NULL);
        check([titled.title isEqualToString:@"A Tag"], "an item with a parameter keeps its title");
        check(shared_command_validate(test_handlers, TEST_HANDLER_COUNT, @YES,
                                      shared_command_menu_item(@"test-new", nil), &handled) &&
              handled, "a command without validate is enabled");

        check_planner_day();

        __block int quits = 0;
        shared_ui_quit_on_signals(^{ quits++; });
        kill(getpid(), SIGTERM);
        kill(getpid(), SIGINT);
        check(check_wait(^bool { return quits == 2; }, 2), "signals ask to quit, and kill nothing");
    }
    return check_result();
}
