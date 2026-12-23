/*
 * ui_check — an in-process exercise of the AppKit layer: it builds the real
 * windows against a scratch database, checks their chrome, renders them to
 * PNG files (light and dark), checks the menu bar reaches every command
 * with no shortcut used twice, and checks that closed windows are
 * released.  It needs no Screen Recording, Accessibility or Developer
 * Tools permission.
 *
 * Run through `make test-ui`, which points BROWSER_DATA_DIR and
 * HERMIT_SHARED_DB into the sandbox.  It links every app object except
 * main.o.
 *
 *   ui_check <snapshot dir>
 *
 * Output: exit status 0 when every check passed, 1 otherwise, 2 when it
 * could not run (no sandbox).
 */

#import <Cocoa/Cocoa.h>

#import "app_delegate.h"
#import "blocker_popover.h"
#import "bookmarks_bar.h"
#import "browser_window.h"
#import "commands.h"
#import "downloads_popover.h"
#import "library_window.h"
#import "look.h"
#import "reader_mode.h"
#import "settings_window.h"

#include "check.h"
#include "downloads.h"

/*
 * snapshot — render a window, title bar and toolbar included, to a PNG.
 *
 * Inputs:
 *   window — the window (it need not be on screen)
 *   dir    — the folder to write into
 *   name   — the file's base name
 *
 * Output:
 *   YES when the file was written.
 */
static BOOL
snapshot(NSWindow *window, NSString *dir, NSString *name)
{
    NSView *frame_view = window.contentView.superview;
    [window layoutIfNeeded];
    [window display];
    check_spin(0.3);
    NSBitmapImageRep *rep = [frame_view bitmapImageRepForCachingDisplayInRect:frame_view.bounds];
    [frame_view cacheDisplayInRect:frame_view.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES];
}

/*
 * check_chrome — the window has a real title bar and an expanded,
 * icon-only, fixed toolbar: no header bar.
 *
 * Inputs:
 *   window — the window
 *   what   — its name in the report
 */
static void
check_chrome(NSWindow *window, const char *what)
{
    char line[200];
    snprintf(line, sizeof line, "%s: titled window", what);
    check((window.styleMask & NSWindowStyleMaskTitled) != 0 && !window.titlebarAppearsTransparent
          && !(window.styleMask & NSWindowStyleMaskFullSizeContentView), line);
    snprintf(line, sizeof line, "%s: expanded, icon-only, fixed toolbar", what);
    check(window.toolbar != nil && window.toolbarStyle == NSWindowToolbarStyleExpanded
          && window.toolbar.displayMode == NSToolbarDisplayModeIconOnly && !window.toolbar.allowsUserCustomization, line);
}

/*
 * menu_reaches — does the menu bar hold an item for a command?  Menus that
 * fill themselves when opened (History, Bookmarks) are filled first, as
 * opening them would.
 *
 * Inputs:
 *   menu  — a menu to search, submenus included
 *   ident — the command
 *
 * Output:
 *   YES when found.
 */
static BOOL
menu_reaches(NSMenu *menu, NSString *ident)
{
    if ([menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) {
        [menu.delegate menuNeedsUpdate:menu];
    }
    for (NSMenuItem *item in menu.itemArray) {
        if ([shared_command_ident(item) isEqualToString:ident]) {
            return YES;
        }
        if (item.submenu != nil && menu_reaches(item.submenu, ident)) {
            return YES;
        }
    }
    return NO;
}

/*
 * labels_and_links — walk a view: how many link buttons it holds, and the
 * label showing a text, if any.
 *
 * Inputs:
 *   root  — the view
 *   text  — a label's exact text to find, or nil
 *   links — receives the count of borderless buttons with a title or a
 *           glyph
 *
 * Output:
 *   the label, or nil.
 */
static NSTextField *
labels_and_links(NSView *root, NSString *text, NSUInteger *links)
{
    NSTextField *found = nil;
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        NSView *v = stack.lastObject;
        [stack removeLastObject];
        if ([v isKindOfClass:NSButton.class] && !((NSButton *)v).bordered
            && (((NSButton *)v).title.length > 0 || ((NSButton *)v).image != nil)) {
            (*links)++;
        }
        if (found == nil && [v isKindOfClass:NSTextField.class] && [((NSTextField *)v).stringValue isEqualToString:text]) {
            found = (NSTextField *)v;
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return found;
}

/*
 * view_of_class — the first view of a class under a root, depth first.
 *
 * Inputs:
 *   root — where to look
 *   cls  — the class
 *
 * Output:
 *   the view, or nil.
 */
static NSView *
view_of_class(NSView *root, Class cls)
{
    for (NSView *view in root.subviews) {
        if ([view isKindOfClass:cls]) {
            return view;
        }
        NSView *found = view_of_class(view, cls);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * tab_bar_titles — the tab titles as the window-tabbing bar on screen
 * shows them, left to right.  The bar is AppKit's own (private views, read
 * by class name and title key), hosted in one of the group's windows; a
 * reorder that only changes tabGroup.windows leaves it as it was, which is
 * why the bar itself is read.
 *
 * Inputs:
 *   window — a window of the group
 *
 * Output:
 *   the titles, e.g. @"[A][B]"; @"" when no bar is found.
 */
static NSString *
tab_bar_titles(NSWindow *window)
{
    NSMutableArray<NSView *> *stack = [NSMutableArray array];
    for (NSWindow *tab in window.tabGroup.windows) {
        [stack addObject:tab.contentView.superview];
    }
    NSMutableArray<NSView *> *buttons = [NSMutableArray array];
    while (stack.count > 0) {
        NSView *v = stack.lastObject;
        [stack removeLastObject];
        if ([NSStringFromClass(v.class) isEqualToString:@"NSTabButton"]) {
            [buttons addObject:v];
        }
        [stack addObjectsFromArray:v.subviews];
    }
    [buttons sortUsingComparator:^NSComparisonResult(NSView *x, NSView *y) {
        return [@(NSMinX([x convertRect:x.bounds toView:nil])) compare:@(NSMinX([y convertRect:y.bounds toView:nil]))];
    }];
    NSMutableString *titles = [NSMutableString string];
    for (NSView *b in buttons) {
        [titles appendFormat:@"[%@]", [b valueForKey:@"title"]];
    }
    return titles;
}

/*
 * collect_shortcuts — every key equivalent in the menu bar, with its
 * modifiers, as "mods+key" strings.
 *
 * Inputs:
 *   menu — a menu, submenus included
 *   into — the list
 */
static void
collect_shortcuts(NSMenu *menu, NSMutableArray<NSString *> *into)
{
    for (NSMenuItem *item in menu.itemArray) {
        if (item.keyEquivalent.length > 0) {
            [into addObject:[NSString stringWithFormat:@"%lu+%@", (unsigned long)item.keyEquivalentModifierMask, item.keyEquivalent]];
        }
        if (item.submenu != nil) {
            collect_shortcuts(item.submenu, into);
        }
    }
}

/*
 * panel_control — the first control of a class in a view tree that has a
 * placeholder or a title, as a test finds a tool panel's field or button.
 *
 * Inputs:
 *   view  — the root of the tree
 *   cls   — the control's class (NSTextField, NSButton…)
 *   label — the field's placeholder or the button's title
 *
 * Output:
 *   the control, or nil.
 */
static id
panel_control(NSView *view, Class cls, NSString *label)
{
    if ([view isMemberOfClass:cls]
        && ([view isKindOfClass:NSButton.class] ? [((NSButton *)view).title isEqualToString:label]
                                                : [((NSTextField *)view).placeholderString isEqualToString:label])) {
        return view;
    }
    for (NSView *sub in view.subviews) {
        id found = panel_control(sub, cls, label);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * visible_panel — the tool panel on screen, if any.
 *
 * Output:
 *   the panel, or nil.
 */
static NSPanel *
visible_panel(void)
{
    for (NSWindow *w in NSApp.windows) {
        if ([w isKindOfClass:NSPanel.class] && w.isVisible) {
            return (NSPanel *)w;
        }
    }
    return nil;
}

/*
 * webkit_menu_stand_in — stands in for the target WebKit gives its own
 * context-menu items, to see that Browser's link items replay WebKit's
 * action from WebKit's item.
 */
@interface webkit_menu_stand_in : NSObject
@property (nonatomic, strong) id sender;   /* the item the last action came from */
@end

@implementation webkit_menu_stand_in

/*
 * forward_action: — WebKit's action, recorded.
 *
 * Inputs:
 *   sender — the item it came from
 */
- (void)
forward_action:(id)sender
{
    self.sender = sender;
}

@end

int
main(int argc, const char *argv[])
{
    if (argc != 2) {
        fprintf(stderr, "usage: ui_check <snapshot dir>\n");
        return 2;
    }
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSString *dir = @(argv[1]);
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "ui_check: cannot open the store: %s\n", err);
            return 2;
        }
        /* One on the bar, one in a folder on the bar, one for the menu only. */
        int64_t toolbar_id = 0;
        browser_store_folder_find(store, BROWSER_BOOKMARKS_TOOLBAR, 0, &toolbar_id, NULL);   /* opening made it */
        int64_t web_id     = browser_store_folder_add(store, "Web", toolbar_id, 1700000000, NULL);
        browser_store_bookmark_add(store, "Acid3", "http://acid3.acidtests.org/", toolbar_id, 1700000000, NULL);
        browser_store_bookmark_add(store, "WebKit", "https://webkit.org/", web_id, 1700000000, NULL);
        browser_store_bookmark_add(store, "Example", "https://example.com/", 0, 1700000000, NULL);
        browser_store_history_record(store, "https://webkit.org/", "WebKit", 1700000000, NULL);
        browser_context *context = [[browser_context alloc] init_with_store:store];
        browser_commands_install();

        /* A local page to show. */
        NSString *page = [NSString stringWithFormat:@"%s/page.html", scratch];
        [@"<!DOCTYPE html><html><head><title>A test page</title></head><body style=\"font-family:-apple-system;padding:2em\">"
         @"<h1>Browser</h1><p>A local page for the UI check. <a href=\"https://webkit.org/\">A link</a>.</p></body></html>"
            writeToFile:page atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        /* ── The browser window ── */
        __weak browser_window *weak_tab = nil;
        __weak NSWindow *weak_window = nil;
        @autoreleasepool {
            browser_window *tab = [[browser_window alloc] init_with_context:context private:NO data_store:nil configuration:nil];
            weak_tab = tab;
            weak_window = tab.window;
            [tab showWindow:nil];
            check_chrome(tab.window, "browser window");
            check(tab.window.tabbingMode == NSWindowTabbingModePreferred, "browser window: native tabs");
            browser_window *second = [browser_window open_window_with_context:context private:NO];
            check(second.window.tabGroup != tab.window.tabGroup && second.window.tabGroup.windows.count <= 1
                  && second.window.tabbingMode == NSWindowTabbingModePreferred,
                  "browser window: New Window opens a window of its own, not a tab, and still takes tabs");
            /* A new window shows the bundled start page, not the home page,
             * with the keyboard in the empty address field. */
            [second show_start_page];
            check(check_wait(^bool { return !second.web_view.loading && [second.web_view.title isEqualToString:@"New Tab"]; }, 10)
                  && second.current_url.length == 0,
                  "browser window: a new window shows the start page, its address empty (about:blank)");
            NSTextField *new_address = [second valueForKey:@"address"];
            NSText *new_editor = new_address.currentEditor;
            check(new_editor != nil && second.window.firstResponder == new_editor
                  && new_editor.selectedRange.location == 0 && new_editor.selectedRange.length == new_editor.string.length,
                  "browser window: the start page leaves the keyboard in the address field, its text selected");
            [second.window close];
            check(check_wait(^bool { return [browser_window all_windows].count == 1; }, 2), "browser window: the closed second window leaves the list");
            check(tab.window.minSize.width >= 400, "browser window: a minimum size");
            check(tab.web_view != nil && tab.web_view.superview != nil, "browser window: the web view is in it");
            [tab load_url:[NSURL fileURLWithPath:page]];
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
            while ((tab.web_view.loading || tab.web_view.title.length == 0) && [deadline timeIntervalSinceNow] > 0) {
                check_spin(0.1);
            }
            check([tab.web_view.title isEqualToString:@"A test page"], "browser window: the page loaded");
            check_spin(0.3);
            check([tab.window.title isEqualToString:@"A test page"], "browser window: the title follows the page");
            check([tab.current_url hasPrefix:@"file://"], "browser window: current_url is the page");
            NSToolbar *toolbar = tab.window.toolbar;
            check(toolbar.visibleItems.count == toolbar.items.count, "browser window: every toolbar item fits (none in the overflow menu)");
            /* Back and Forward: a click runs the command, a press and hold
             * lists the tab's pages that way, and choosing one goes there. */
            NSMenuToolbarItem *back_item = nil, *forward_item = nil;
            for (NSToolbarItem *item in toolbar.items) {
                if ([item.itemIdentifier isEqualToString:@"back"])    back_item    = (NSMenuToolbarItem *)item;
                if ([item.itemIdentifier isEqualToString:@"forward"]) forward_item = (NSMenuToolbarItem *)item;
            }
            check([back_item isKindOfClass:NSMenuToolbarItem.class] && [forward_item isKindOfClass:NSMenuToolbarItem.class]
                  && back_item.action == @selector(run_command:) && !back_item.showsIndicator,
                  "browser window: Back and Forward run their commands and hold a menu");
            [tab load_url:[NSURL URLWithString:[[NSURL fileURLWithPath:page].absoluteString stringByAppendingString:@"?second"]]];
            check(check_wait(^bool { return !tab.web_view.loading && tab.web_view.canGoBack; }, 10), "browser window: a second page loaded");
            [back_item.menu.delegate menuNeedsUpdate:back_item.menu];
            [forward_item.menu.delegate menuNeedsUpdate:forward_item.menu];
            NSMenuItem *earlier = back_item.menu.numberOfItems == 1 ? back_item.menu.itemArray[0] : nil;
            check(earlier != nil && [earlier.title isEqualToString:@"A test page"] && [earlier.toolTip hasPrefix:@"file://"]
                  && ![earlier.toolTip hasSuffix:@"?second"] && forward_item.menu.numberOfItems == 0,
                  "browser window: Back's menu lists the earlier page by title, Forward's is empty");
            [NSApp sendAction:earlier.action to:earlier.target from:earlier];
            check(check_wait(^bool { return !tab.web_view.loading && tab.web_view.canGoForward; }, 10)
                  && ![tab.current_url hasSuffix:@"?second"], "browser window: choosing a page from Back's menu goes there");
            [forward_item.menu.delegate menuNeedsUpdate:forward_item.menu];
            check(forward_item.menu.numberOfItems == 1 && [forward_item.menu.itemArray[0].toolTip hasSuffix:@"?second"],
                  "browser window: Forward's menu then lists the later page");
            /* A link's context menu: Open Link in New Tab before WebKit's
             * Open Link in New Window, both replaying WebKit's action from
             * WebKit's item and noting where the page goes. */
            NSEvent *right_click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(10, 10) modifierFlags:0
                                                     timestamp:0 windowNumber:tab.window.windowNumber context:nil
                                                   eventNumber:0 clickCount:1 pressure:1];
            webkit_menu_stand_in *webkit = [[webkit_menu_stand_in alloc] init];
            NSMenu *link_menu = [[NSMenu alloc] init];
            NSMenuItem *webkit_item = [[NSMenuItem alloc] initWithTitle:@"Open Link in New Window"
                                                                 action:@selector(forward_action:) keyEquivalent:@""];
            webkit_item.identifier = @"WKMenuItemIdentifierOpenLinkInNewWindow";
            webkit_item.target     = webkit;
            [link_menu addItem:[[NSMenuItem alloc] initWithTitle:@"Open Link" action:NULL keyEquivalent:@""]];
            [link_menu addItem:webkit_item];
            [tab.web_view willOpenMenu:link_menu withEvent:right_click];
            NSMenuItem *tab_link_item = link_menu.numberOfItems == 3 ? link_menu.itemArray[1] : nil;
            check([tab_link_item.title isEqualToString:@"Open Link in New Tab"] && link_menu.itemArray[2] == webkit_item,
                  "link menu: Open Link in New Tab, just before Open Link in New Window");
            [NSApp sendAction:tab_link_item.action to:tab_link_item.target from:tab_link_item];
            check(webkit.sender == webkit_item && webkit_item.target == webkit && webkit_item.action == @selector(forward_action:)
                  && [[tab.web_view valueForKey:@"link_open"] intValue] == 1,
                  "link menu: Open Link in New Tab runs WebKit's action from WebKit's item, for a tab behind");
            webkit.sender = nil;
            [tab.web_view willOpenMenu:link_menu withEvent:right_click];
            [NSApp sendAction:webkit_item.action to:webkit_item.target from:webkit_item];
            check(webkit.sender == webkit_item && [[tab.web_view valueForKey:@"link_open"] intValue] == 2,
                  "link menu: Open Link in New Window still runs WebKit's action, for a window of its own");
            NSMenu *page_menu = [[NSMenu alloc] init];
            [page_menu addItem:[[NSMenuItem alloc] initWithTitle:@"Reload" action:NULL keyEquivalent:@""]];
            [tab.web_view willOpenMenu:page_menu withEvent:right_click];
            check(page_menu.numberOfItems == 1 && [[tab.web_view valueForKey:@"link_open"] intValue] == 0,
                  "link menu: a menu with no link gets no new item");
            /* The bookmarks bar: a title-bar accessory under the toolbar, a
             * recessed button per top-level bookmark and per folder, which
             * View ▸ Hide Bookmarks Bar hides in every window. */
            NSView *bar = nil;
            NSTitlebarAccessoryViewController *bar_acc = nil;
            for (NSTitlebarAccessoryViewController *acc in tab.window.titlebarAccessoryViewControllers) {
                if ([acc.view respondsToSelector:@selector(buttons)]) {
                    bar     = acc.view;
                    bar_acc = acc;
                }
            }
            NSArray<NSButton *> *bar_buttons = [bar performSelector:@selector(buttons)];
            check(bar != nil && !bar_acc.hidden && bar_acc.layoutAttribute == NSLayoutAttributeBottom
                  && NSMinY([bar convertRect:bar.bounds toView:nil]) >= NSMaxY(tab.window.contentView.frame),
                  "bookmarks bar: shown under the toolbar, above the content");
            check(bar_buttons.count == 2 && [bar_buttons[0].title isEqualToString:@"Web"] && bar_buttons[0].bezelStyle == NSBezelStyleRecessed
                  && [bar_buttons[1].title isEqualToString:@"Acid3"] && bar_buttons[1].image != nil,
                  "bookmarks bar: the Bookmarks Toolbar folder only, in its order: the Web folder, then Acid3 with an icon (the top-level Example is menu-only)");
            NSMenu *web_menu = [[NSMenu alloc] initWithTitle:@""];
            browser_bookmark_list all = { 0 };
            browser_store_bookmarks(store, NULL, &all, NULL);
            browser_bookmark_menu_fill(web_menu, &all, 0, context.favicons);
            NSMenuItem *toolbar_item = [web_menu itemWithTitle:@BROWSER_BOOKMARKS_TOOLBAR];
            NSMenuItem *web_item     = [toolbar_item.submenu itemWithTitle:@"Web"];
            check(web_menu.numberOfItems == 2 && [web_menu.itemArray[1].title isEqualToString:@"Example"] && web_menu.itemArray[1].image != nil
                  && toolbar_item.submenu.numberOfItems == 2 && [toolbar_item.submenu.itemArray[1].title isEqualToString:@"Acid3"]
                  && web_item.submenu.numberOfItems == 1 && [web_item.submenu.itemArray[0].title isEqualToString:@"WebKit"],
                  "bookmark menus: the top level in order, folders as submenus, nested");
            browser_bookmark_list_free(&all);
            /* A folder's menu hangs from the button's lower-left corner: the
             * menu window's top edge at the button's bottom, left edges
             * level.  Read from the window list while the menu tracks, then
             * the menu is cancelled from a timer in the tracking mode. */
            NSButton *web_button = bar_buttons[0];
            NSMenu *web_bar_menu = [bar valueForKey:@"menus"][0];
            __block NSRect menu_rect = NSZeroRect;
            NSTimer *menu_timer = [NSTimer timerWithTimeInterval:0.4 repeats:NO block:^(NSTimer *timer) {
                NSArray *list = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
                for (NSDictionary *info in list) {
                    if ([info[(id)kCGWindowOwnerPID] intValue] != getpid() || [info[(id)kCGWindowLayer] integerValue] <= 0) {
                        continue;
                    }
                    NSWindow *menu_window = [NSApp windowWithWindowNumber:[info[(id)kCGWindowNumber] integerValue]];
                    if ([menu_window.className containsString:@"Menu"]) {
                        menu_rect = menu_window.frame;
                    }
                }
                [web_bar_menu cancelTracking];
            }];
            [NSRunLoop.mainRunLoop addTimer:menu_timer forMode:NSEventTrackingRunLoopMode];
            [web_button performClick:nil];
            NSRect web_rect = [tab.window convertRectToScreen:[web_button convertRect:web_button.bounds toView:nil]];
            check(!NSIsEmptyRect(menu_rect) && fabs(NSMaxY(menu_rect) - NSMinY(web_rect)) <= 0.5 && fabs(NSMinX(menu_rect) - NSMinX(web_rect)) <= 0.5,
                  "bookmarks bar: a folder's menu drops from the button's lower-left corner");
            if (!NSIsEmptyRect(menu_rect)) {
                printf("     menu top %.1f left %.1f; button bottom %.1f left %.1f\n", NSMaxY(menu_rect), NSMinX(menu_rect), NSMinY(web_rect), NSMinX(web_rect));
            }

            /* Overflow: no scroll bar ever; when the buttons run past the
             * edge an arrow appears at the right and the wheel scrolls. */
            NSScrollView *bar_scroll = [bar valueForKey:@"scroll"];
            NSButton *bar_arrow = [bar valueForKey:@"arrow"];
            check(!bar_scroll.hasHorizontalScroller && !bar_scroll.hasVerticalScroller && bar_arrow.hidden,
                  "bookmarks bar: no scroll bar, and no arrow while everything fits");
            NSRect bar_frame = bar.frame;
            NSView *bar_container = bar_scroll.documentView;
            bar.frame = NSMakeRect(bar_frame.origin.x, bar_frame.origin.y, NSWidth(bar_container.frame) - 10, NSHeight(bar_frame));
            [bar layoutSubtreeIfNeeded];
            check(!bar_arrow.hidden && NSMaxX(bar_arrow.frame) == NSWidth(bar.frame)
                  && NSWidth(bar_scroll.frame) == NSWidth(bar.frame) - browser_look_bookmarks_bar_arrow_w,
                  "bookmarks bar: too narrow for its buttons, the arrow shows at the right edge and the buttons stop short of it");
            CGEventRef wheel = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, -1);
            [bar_scroll scrollWheel:[NSEvent eventWithCGEvent:wheel]];
            CFRelease(wheel);
            check(NSMinX(bar_scroll.contentView.bounds) > 0, "bookmarks bar: a mouse wheel notch scrolls it sideways");
            [bar_arrow performClick:nil];
            [bar layoutSubtreeIfNeeded];
            check(bar_arrow.hidden && NSWidth(bar_scroll.frame) == NSWidth(bar.frame)
                  && NSMinX(bar_scroll.contentView.bounds) == NSWidth(bar_container.frame) - NSWidth(bar_scroll.frame),
                  "bookmarks bar: a click on the arrow scrolls to the end, where the arrow goes away");
            bar.frame = bar_frame;
            [bar layoutSubtreeIfNeeded];
            check(bar_arrow.hidden && NSMinX(bar_scroll.contentView.bounds) == 0, "bookmarks bar: wide again, scrolled back and no arrow");
            context.bookmarks_bar_shown = NO;
            check_spin(0.2);
            check(bar_acc.hidden, "bookmarks bar: the setting hides it");
            context.bookmarks_bar_shown = YES;
            check_spin(0.2);
            check(!bar_acc.hidden, "bookmarks bar: and shows it again");
            if (toolbar.visibleItems.count != toolbar.items.count) {
                printf("     %lu of %lu visible\n", (unsigned long)toolbar.visibleItems.count, (unsigned long)toolbar.items.count);
            }
            NSView *address = nil;
            NSUInteger address_index = NSNotFound;
            for (NSToolbarItem *item in toolbar.items) {
                if ([item.itemIdentifier isEqualToString:@"browser.address"]) {
                    address = item.view;
                    address_index = [toolbar.items indexOfObject:item];
                }
            }
            /* The address item holds the certificate button, a bare glyph
             * inside the field at its left end (the open lock on a page
             * without a certificate) with the text kept clear of it; then a
             * space, the content blocker's shield, the Downloads and Library
             * buttons, and the ⋯ menu, last, holding reader, downloads, the
             * Library and Sort Tabs (disabled with one tab). */
            NSMenuToolbarItem *more = (NSMenuToolbarItem *)toolbar.items.lastObject;
            NSToolbarItem *shield_item = toolbar.items[address_index + 2];
            NSButton *certificate = [tab valueForKey:@"certificate_button"];
            NSTextField *address_field = [tab valueForKey:@"address"];
            /* Measured from the field's layout edges, as laid out: its frame
             * reaches a point past them under macOS 15 drawing. */
            NSRect field_box     = [address_field alignmentRectForFrame:address_field.frame];   /* in the address item */
            NSRect box_in_field  = [address_field convertRect:field_box fromView:address];
            NSRect lock_in_field = [address_field convertRect:[certificate alignmentRectForFrame:certificate.bounds] fromView:certificate];
            NSRect text_rect     = [address_field.cell drawingRectForBounds:address_field.bounds];
            check([certificate isKindOfClass:shared_link_button.class] && certificate.superview == address && !certificate.bordered && NSMinX(field_box) == 0
                  && NSMinX(lock_in_field) == NSMinX(box_in_field) + browser_look_field_pad && lock_in_field.size.width == browser_look_lock_w
                  && NSMinX(text_rect) >= NSMaxX(lock_in_field) + browser_look_field_gap
                  && certificate.image == shared_ui_symbol(@"lock.open.fill", browser_look_glyph_font)
                  && [toolbar.items[address_index - 1].itemIdentifier isEqualToString:NSToolbarSpaceItemIdentifier]
                  && [toolbar.items[address_index + 1].itemIdentifier isEqualToString:NSToolbarSpaceItemIdentifier]
                  && toolbar.items.count == address_index + 7 && [more isKindOfClass:NSMenuToolbarItem.class]
                  && [toolbar.items[address_index + 3].itemIdentifier isEqualToString:@"show-downloads"]
                  && [toolbar.items[address_index + 4].itemIdentifier isEqualToString:@"show-library"]
                  && [toolbar.items[address_index + 5].itemIdentifier isEqualToString:@"show-automation"]
                  && [more.itemIdentifier isEqualToString:@"browser.overflow"] && more.bordered && !more.showsIndicator
                  && more.image == shared_ui_symbol(@"ellipsis", 0.0),
                  "browser window: a space, the address item with the lock inside its field's left end, a space, the shield, Downloads, Library, Automation, the ⋯ menu");
            check([shield_item.itemIdentifier isEqualToString:@"content-blocker"] && shield_item.image == shared_ui_symbol(@"shield.lefthalf.filled", 0.0)
                  && [tab validateUserInterfaceItem:shield_item] && [shield_item.toolTip isEqualToString:@"0 items blocked on this page"],
                  "browser window: the shield is the content-blocker command, whole while blocking, its tooltip the page's count");
            NSArray<NSString *> *more_idents = @[@"reader-mode", @"", @"show-downloads", @"show-library", @"", @"sort-tabs"];
            BOOL more_ok = more.menu.itemArray.count == more_idents.count;
            for (NSUInteger i = 0; more_ok && i < more_idents.count; i++) {
                NSMenuItem *mi = more.menu.itemArray[i];
                more_ok = more_idents[i].length == 0 ? mi.isSeparatorItem : [shared_command_ident(mi) isEqualToString:more_idents[i]];
            }
            check(more_ok, "browser window: the ⋯ menu holds reader, downloads, Library, Sort Tabs in that order");
            check(![tab validateUserInterfaceItem:more.menu.itemArray.lastObject], "browser window: Sort Tabs in the ⋯ menu disabled with one tab");
            /* Settings ▸ Toolbar: the buttons chosen replace the defaults in
             * every toolbar, in the table's order, the address field (the
             * same one) and the ⋯ menu kept; Show Downloads still opens
             * with its own button there; nil brings the defaults back. */
            NSArray<NSString *> *default_idents = [toolbar.items valueForKey:@"itemIdentifier"];
            context.toolbar_buttons = @[@"show-downloads", @"back"];
            check_spin(0.2);
            NSArray<NSString *> *chosen_idents = [toolbar.items valueForKey:@"itemIdentifier"];
            check([chosen_idents isEqualToArray:@[@"back", NSToolbarSpaceItemIdentifier, @"browser.address", NSToolbarSpaceItemIdentifier,
                                                  @"show-downloads", @"browser.overflow"]]
                  && [tab valueForKey:@"address"] == address_field && address_field.window == tab.window,
                  "toolbar: the chosen buttons in their order, the same address field, the ⋯ menu last");
            [tab run_command:shared_command_menu_item(@"show-downloads", nil)];
            NSPopover *downloads = [tab valueForKey:@"downloads_popover"];
            check(downloads.shown, "toolbar: Show Downloads opens with its own button in the toolbar");
            [downloads close];
            context.toolbar_buttons = nil;
            check_spin(0.2);
            check([[toolbar.items valueForKey:@"itemIdentifier"] isEqualToArray:default_idents]
                  && [tab valueForKey:@"address"] == address_field,
                  "toolbar: Restore Default brings back the toolbar's own buttons");
            /* Reader mode: the command lays the page's text over it, in a
             * shadow root with the heading and the paragraph (the link as
             * text), and takes it away again. */
            NSMenuItem *reader = shared_command_menu_item(@"reader-mode", nil);
            check([tab validateUserInterfaceItem:reader] && [reader.title isEqualToString:@"Show Reader"], "reader: offered for a page");
            [tab run_command:reader];
            deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (!tab.reader_on && [deadline timeIntervalSinceNow] > 0) {
                check_spin(0.05);
            }
            check(tab.reader_on, "reader: on after the command");
            [tab validateUserInterfaceItem:reader];
            check([reader.title isEqualToString:@"Hide Reader"], "reader: the other face while on");
            __block NSString *reader_text = nil;
            [tab.web_view evaluateJavaScript:browser_reader_text_js completionHandler:^(id result, NSError *error) {
                reader_text = [result isKindOfClass:NSString.class] ? result : @"";
            }];
            deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (reader_text == nil && [deadline timeIntervalSinceNow] > 0) {
                check_spin(0.05);
            }
            check([reader_text containsString:@"A local page for the UI check. A link."] && [reader_text hasPrefix:@"Browser"],
                  "reader: the heading and the paragraph, the link as text");
            __block NSNumber *reader_leftovers = nil;
            [tab.web_view evaluateJavaScript:@"document.getElementById('__browser_reader').shadowRoot"
                                             @".querySelectorAll('a, [href], [class], [style], img, nav').length"
                           completionHandler:^(id result, NSError *error) {
                reader_leftovers = [result isKindOfClass:NSNumber.class] ? result : @(-1);
            }];
            deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (reader_leftovers == nil && [deadline timeIntervalSinceNow] > 0) {
                check_spin(0.05);
            }
            check(reader_leftovers.integerValue == 2, "reader: no link, attribute or image left (the sheet's and the column's own classes alone)");
            [tab run_command:reader];
            deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (tab.reader_on && [deadline timeIntervalSinceNow] > 0) {
                check_spin(0.05);
            }
            check(!tab.reader_on, "reader: off again");
            check(certificate.image == shared_ui_symbol(@"lock.open.fill", browser_look_glyph_font) && certificate.image.template && !certificate.enabled,
                  "browser window: the certificate button shows the open lock, disabled, on a local page");
            check(address != nil && address.frame.size.width > 400, "browser window: the address field takes the spare toolbar width");
            /* The status bar: the rule above it, the bar the full status
             * height beneath, the label's text box centred on the bar. */
            NSView *status_bar = nil;
            for (NSView *v in tab.window.contentView.subviews) {
                if (NSHeight(v.frame) == shared_look_status_h && NSMinY(v.frame) == 0) {
                    status_bar = v;
                }
            }
            NSTextField *status_label = (NSTextField *)status_bar.subviews.firstObject;
            NSProgressIndicator *loading_bar = (NSProgressIndicator *)status_bar.subviews.lastObject;
            check(status_bar != nil && status_bar.subviews.count == 2 && [status_label isKindOfClass:NSTextField.class]
                  && fabs(NSMidY(status_label.frame) - shared_look_status_h / 2) <= 0.5,
                  "browser window: the status label is centred on a bar of its own under the rule");
            check([loading_bar isKindOfClass:NSProgressIndicator.class] && loading_bar.style == NSProgressIndicatorStyleBar
                  && loading_bar.controlSize == NSControlSizeMini && !loading_bar.isIndeterminate
                  && loading_bar.isHidden && !tab.web_view.loading
                  && NSWidth(loading_bar.frame) == browser_look_loading_bar_w
                  && NSMaxX(loading_bar.frame) == NSWidth(status_bar.frame) - shared_look_status_inset
                  && fabs(NSMidY(loading_bar.frame) - shared_look_status_h / 2) <= 0.5,
                  "browser window: the page-load bar at the status bar's right, hidden while idle");
            /* The field is centred in a 24 pt box, as Files' path field; a
             * bare field in the toolbar gets squeezed and clips its text. */
            NSTextField *field = (NSTextField *)address.subviews.firstObject;
            /* A click into the field while it is not being edited selects the
             * whole address, once the click is over: the mouse-up waits in
             * the queue for AppKit's tracking, and the selection follows on
             * the next turn of the run loop. */
            [tab.window makeFirstResponder:tab.web_view];
            NSPoint in_window = [field.superview convertPoint:NSMakePoint(NSMidX(field.frame), NSMidY(field.frame)) toView:nil];
            NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:in_window modifierFlags:0
                                               timestamp:0 windowNumber:tab.window.windowNumber context:nil
                                             eventNumber:0 clickCount:1 pressure:1];
            NSEvent *release = [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:in_window modifierFlags:0
                                                 timestamp:0.05 windowNumber:tab.window.windowNumber context:nil
                                               eventNumber:0 clickCount:1 pressure:0];
            /* Dequeued through NSApp, so NSApp.currentEvent is the click, as
             * when the run loop delivers it; the window cannot be key in a
             * test process, so the field gets it directly. */
            [NSApp postEvent:release atStart:NO];
            [NSApp postEvent:click atStart:YES];
            NSEvent *dequeued = [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown untilDate:nil inMode:NSDefaultRunLoopMode dequeue:YES];
            [field mouseDown:dequeued];
            NSTextView *editor = (NSTextView *)field.currentEditor;
            check(editor != nil && editor.selectedRange.length == 0, "browser window: the click itself placed the caret, as AppKit does");
            check_spin(0.2);
            check(editor != nil && tab.window.firstResponder == editor && field.stringValue.length > 0
                  && NSEqualRanges(editor.selectedRange, NSMakeRange(0, field.stringValue.length)),
                  "browser window: a click into the address field selects the whole address");
            [tab.window makeFirstResponder:tab.web_view];
            CGFloat line_h = field.font != nil ? field.font.ascender - field.font.descender + field.font.leading : 0;
            check([field isKindOfClass:NSTextField.class] && address.frame.size.height == 24
                  && field.frame.size.height >= line_h + 4 && field.bezelStyle == NSTextFieldRoundedBezel,
                  "browser window: the address field is a rounded field, tall enough for its text, in a 24 pt box");
            NSUInteger image_views = 0;
            for (NSView *sub in address.subviews) {
                image_views += [sub isKindOfClass:NSImageView.class];
            }
            check(image_views == 0, "browser window: no site icon in the address field (the tab shows it)");
            if (field != nil) printf("     address box %.0f high, field %.0f, line %.1f\n",
                                     address.frame.size.height, field.frame.size.height, line_h);
            check(snapshot(tab.window, dir, @"browser"), "snapshot: browser window");
            tab.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            check(snapshot(tab.window, dir, @"browser-dark"), "snapshot: browser window, dark");
            tab.window.appearance = nil;

            /* Commands reach the window: a bookmark through the command path
             * is a panel; here the state alone is checked. */
            NSMenuItem *bookmark = shared_command_menu_item(@"bookmark-page", nil);
            check([tab validateUserInterfaceItem:bookmark] && [bookmark.title hasPrefix:@"Add Bookmark"], "commands: Add Bookmark offered for a page");
            browser_store_bookmark_add(store, "page", tab.current_url.UTF8String, 0, 0, NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            [tab validateUserInterfaceItem:bookmark];
            check([bookmark.title hasPrefix:@"Remove Bookmark"], "commands: the other face once bookmarked");
            /* The bookmark glyph inside the address field at its right end,
             * the field as wide as the box and its text kept clear: filled
             * for a bookmarked page. */
            NSButton *mark = (NSButton *)address.subviews.lastObject;
            NSRect mark_in_field = [field convertRect:[mark alignmentRectForFrame:mark.bounds] fromView:mark];
            NSRect field_text    = [field.cell drawingRectForBounds:field.bounds];
            NSRect field_edges   = [field alignmentRectForFrame:field.frame];   /* the field's layout edges, in the address item */
            check([mark isKindOfClass:shared_link_button.class] && !mark.bordered
                  && mark.image == shared_ui_symbol(@"bookmark.fill", browser_look_glyph_font)
                  && mark_in_field.size.width == browser_look_bookmark_w
                  && NSMaxX(mark_in_field) == NSMaxX([field convertRect:field_edges fromView:address]) - browser_look_field_pad
                  && NSMaxX(field_text) <= NSMinX(mark_in_field) - browser_look_field_gap
                  && NSMaxX(field_edges) == address.frame.size.width,
                  "browser window: a filled bookmark inside the address field's right end for a bookmarked page");
            int64_t bookmark_id = 0;
            browser_store_bookmark_find(store, tab.current_url.UTF8String, &bookmark_id, NULL);
            browser_store_bookmark_remove(store, bookmark_id, NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            check(mark.image == shared_ui_symbol(@"bookmark", browser_look_glyph_font), "browser window: the outline once the bookmark is gone");
            browser_store_bookmark_add(store, "page", tab.current_url.UTF8String, 0, 0, NULL);   /* the Library counts it below */
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            NSMenuItem *back = shared_command_menu_item(@"back", nil);
            check(![tab validateUserInterfaceItem:back], "commands: Back disabled on the first page");
            NSMenuItem *shield = shared_command_menu_item(@"toggle-site-adblock", nil);
            check(![tab validateUserInterfaceItem:shield], "commands: no site to allow on a local page");

            /* The title-bar setting: the page's address after its title,
             * applied to open windows at once, and taken away again. */
            check([tab.window.title isEqualToString:@"A test page"], "title: the page's title alone by default");
            context.url_in_title = YES;
            check_spin(0.2);
            check([tab.window.title isEqualToString:[NSString stringWithFormat:@"A test page — %@", tab.current_url]],
                  "title: the address follows the title once the setting is on");
            context.url_in_title = NO;
            check_spin(0.2);
            check([tab.window.title isEqualToString:@"A test page"], "title: the title alone again once it is off");

            /* The Back cache setting: on by default, and off or on again
             * in open tabs at once. */
            WKPreferences *tab_prefs = tab.web_view.configuration.preferences;
            check(context.back_cache && [[tab_prefs valueForKey:@"_usesPageCache"] boolValue], "back cache: on by default");
            context.back_cache = NO;
            check_spin(0.2);
            check(![[tab_prefs valueForKey:@"_usesPageCache"] boolValue], "back cache: an open tab stops keeping the page it left");
            context.back_cache = YES;
            check_spin(0.2);
            check([[tab_prefs valueForKey:@"_usesPageCache"] boolValue], "back cache: and keeps it again once the setting is on");

            /* The switches that start on the next page early: off by
             * default, applied to open tabs at once. */
            check(!context.connect_early && !context.link_prefetch && !context.speculation_rules, "loading: nothing is fetched ahead by default");
            NSUInteger script_count = tab.web_view.configuration.userContentController.userScripts.count;
            context.connect_early = YES;
            check_spin(0.2);
            check(tab.web_view.configuration.userContentController.userScripts.count == script_count + 1, "loading: connecting early adds its script");
            context.connect_early = NO;
            check_spin(0.2);
            check(tab.web_view.configuration.userContentController.userScripts.count == script_count, "loading: and takes it out once off");

            /* A popup's tab is built on WebKit's copy of the opener's
             * configuration, whose content controller is the opener's own:
             * the tab must take a controller of its own or adding its
             * handlers raises. */
            {
                WKWebViewConfiguration *popup_config = [tab.web_view.configuration copy];
                browser_window *popup = [[browser_window alloc] init_with_context:context private:NO data_store:nil
                                                                     configuration:popup_config];
                check(popup.web_view.configuration.userContentController != tab.web_view.configuration.userContentController
                      && popup.web_view.configuration.userContentController != nil,
                      "popup: a tab from a handed-over configuration gets its own content controller");
                [popup.window close];
                check_spin(0.2);
            }

            /* Whom sites see: the setting reaches the open window's web view
             * on the store's notice, and the browser's own identity clears it. */
            check(tab.web_view.customUserAgent.length == 0, "user agent: WebKit's own by default (WebKit reports it as an empty string)");
            browser_store_set_setting(store, BROWSER_SETTING_USER_AGENT, "firefox", NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            check([tab.web_view.customUserAgent containsString:@"Firefox/"], "user agent: Firefox's string once chosen");
            browser_store_set_setting(store, BROWSER_SETTING_USER_AGENT, "custom", NULL);
            browser_store_set_setting(store, BROWSER_SETTING_USER_AGENT_CUSTOM, "Probe/2.0", NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            check([tab.web_view.customUserAgent isEqualToString:@"Probe/2.0"], "user agent: the custom string as typed");
            browser_store_set_setting(store, BROWSER_SETTING_USER_AGENT, "browser", NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
            check(tab.web_view.customUserAgent.length == 0, "user agent: WebKit's own again");

            /* Downloads: Show Downloads opens a popover of the recent
             * downloads, newest first, a Show in Files link each and an Open
             * Downloads Folder link; with nothing downloaded it says so. */
            NSUInteger links = 0;
            browser_downloads_popover *empty = [[browser_downloads_popover alloc] init];
            check(labels_and_links(empty.contentViewController.view, @"Nothing downloaded yet.", &links) != nil && links == 1,
                  "downloads: an empty popover says so, with the folder link alone");
            NSString *report = [NSString stringWithFormat:@"%s/report.pdf", scratch];
            NSString *photo  = [NSString stringWithFormat:@"%s/photo.jpg", scratch];
            [@"pdf" writeToFile:report atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            [@"jpeg" writeToFile:photo atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            check(browser_downloads_record(report.fileSystemRepresentation, 1700000000, NULL) == 0
                  && browser_downloads_record(photo.fileSystemRepresentation, 1700000100, NULL) == 0, "downloads: two recorded");
            browser_downloads_popover *popover = [[browser_downloads_popover alloc] init];
            NSView *popover_root = popover.contentViewController.view;
            links = 0;
            NSTextField *photo_label  = labels_and_links(popover_root, @"photo.jpg", &links);
            NSTextField *report_label = labels_and_links(popover_root, @"report.pdf", &links);
            check(photo_label != nil && report_label != nil && links == 12   /* each call counts all six */
                  && NSMinY([photo_label convertRect:photo_label.bounds toView:popover_root])
                     > NSMinY([report_label convertRect:report_label.bounds toView:popover_root]),
                  "downloads: a row per file, the newest first, Show in Files and Open each, the folder link and Clear");
            [popover_root layoutSubtreeIfNeeded];
            /* The second line: the date and size ending in a dot, the
             * magnifying glass, a dot, the Open glyph, edge to edge. */
            NSArray<NSView *> *detail_line = nil;
            for (NSView *line in photo_label.superview.subviews) {
                if ([line isKindOfClass:NSStackView.class]) detail_line = ((NSStackView *)line).arrangedSubviews;
            }
            NSTextField *photo_detail = detail_line.count == 4 ? (NSTextField *)detail_line[0] : nil;
            NSButton    *photo_show   = detail_line.count == 4 ? (NSButton *)detail_line[1] : nil;
            NSTextField *photo_dot    = detail_line.count == 4 ? (NSTextField *)detail_line[2] : nil;
            NSButton    *photo_open   = detail_line.count == 4 ? (NSButton *)detail_line[3] : nil;
            BOOL edge_to_edge = detail_line.count == 4;
            for (NSUInteger i = 1; edge_to_edge && i < detail_line.count; i++) {
                NSRect before = [detail_line[i - 1] convertRect:detail_line[i - 1].bounds toView:popover_root];
                NSRect after  = [detail_line[i] convertRect:detail_line[i].bounds toView:popover_root];
                edge_to_edge  = fabs(NSMinX(after) - NSMaxX(before)) <= 3;   /* a label's own inset */
            }
            NSRect show_frame = photo_show == nil ? NSZeroRect : [photo_show convertRect:photo_show.bounds toView:popover_root];
            NSRect name_frame = [photo_label convertRect:photo_label.bounds toView:popover_root];
            check([photo_detail isKindOfClass:NSTextField.class] && [photo_detail.stringValue hasSuffix:@" · "]
                  && [photo_show isKindOfClass:NSButton.class] && [photo_show.toolTip isEqualToString:@"Show in Files"]
                  && photo_show.image != nil && photo_show.title.length == 0
                  && [photo_dot isKindOfClass:NSTextField.class] && [photo_dot.stringValue isEqualToString:@" · "]
                  && [photo_open isKindOfClass:NSButton.class] && [photo_open.toolTip isEqualToString:@"Open"]
                  && photo_open.image != nil && photo_open.title.length == 0 && photo_open.action == NSSelectorFromString(@"open_file:")
                  && edge_to_edge && NSMidY(show_frame) < NSMinY(name_frame),
                  "downloads: the second line: date · size · magnifying glass · Open glyph");
            check(photo_label.font.pointSize == shared_look_ui_font + browser_look_downloads_name_grow
                  && photo_detail.font.pointSize == shared_look_ui_font,
                  "downloads: the name two points over the date and size");
            check(labels_and_links(popover_root, @"Nothing downloaded yet.", &links) == nil, "downloads: no empty note with rows");
            /* Clear empties the list in place; the files stay. */
            [NSApp sendAction:NSSelectorFromString(@"clear:") to:popover from:nil];
            size_t left = 1;
            browser_download_record *cleared = browser_downloads_recent(&left);
            browser_downloads_free(cleared, left);
            links = 0;
            check(left == 0 && labels_and_links(popover.contentViewController.view, @"Nothing downloaded yet.", &links) != nil
                  && links == 1 && [NSFileManager.defaultManager fileExistsAtPath:report],
                  "downloads: Clear empties the list, leaves the files, and the popover says so");
            check(browser_downloads_record(report.fileSystemRepresentation, 1700000000, NULL) == 0, "downloads: one recorded again");
            /* The Downloads button's badge counts downloads finished since
             * the popover was last opened; opening it clears the count. */
            NSToolbarItem *downloads_item = nil;
            for (NSToolbarItem *item in tab.window.toolbar.items) {
                if ([item.itemIdentifier isEqualToString:@"show-downloads"]) {
                    downloads_item = item;
                }
            }
            context.unseen_downloads = 2;
            [tab validateUserInterfaceItem:downloads_item];
            BOOL badged = YES;
            if (@available(macOS 26.0, *)) {
                badged = [downloads_item.badge.text isEqualToString:[NSItemBadge badgeWithCount:2].text];
            }
            check(badged && [downloads_item.toolTip isEqualToString:@"2 new downloads"],
                  "downloads: the button's badge and tooltip count the new downloads");
            [tab run_command:shared_command_menu_item(@"show-downloads", nil)];
            check_spin(0.2);
            NSPopover *shown = [tab valueForKey:@"downloads_popover"];
            check(shown.shown, "downloads: the command shows the popover");
            BOOL cleared_badge = YES;
            if (@available(macOS 26.0, *)) {
                cleared_badge = downloads_item.badge == nil;
            }
            check(context.unseen_downloads == 0 && cleared_badge, "downloads: opening the popover clears the badge");
            [tab run_command:shared_command_menu_item(@"show-downloads", nil)];
            check_spin(0.2);
            check(!shown.shown, "downloads: the command again closes it");

            /* ── The content blocker's shield ── a page on a host loads an
             * image a rule list blocks: WebKit reports the block to the
             * tab, and the popover shows the site's switch at the top, the
             * count with its domains just above the list,
             * a checkbox per blocked item, and Eraser beside Restore Hidden.  The
             * rule list is the test's own, compiled into a scratch store
             * and added once the tab holds the blocker's (empty) set, so
             * apply_adblock_for_host: leaves it be until the blocker's set
             * changes. */
            browser_window *shield_tab = [tab add_tab:YES];
            NSString *site = @"https://site.example/";
            /* Not the page's own address: a reload of a string loaded twice at one address brings back the first. */
            [shield_tab.web_view loadHTMLString:@"<title>Shielded</title><p>s</p>" baseURL:[NSURL URLWithString:@"https://site.example/start"]];
            check(check_wait(^bool { return !shield_tab.load_pending && [shield_tab.current_host isEqualToString:@"site.example"]; }, 5),
                  "shield: a page on a host loaded");
            __block WKContentRuleList *test_rules = nil;
            WKContentRuleListStore *rule_store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/rules", scratch]]];
            [rule_store compileContentRuleListForIdentifier:@"ui-check" encodedContentRuleList:
                 @"[{\"trigger\":{\"url-filter\":\"blocked\\\\.example\"},\"action\":{\"type\":\"block\"}}]"
                                     completionHandler:^(WKContentRuleList *list, NSError *error) { test_rules = list; }];
            check(check_wait(^bool { return test_rules != nil; }, 5), "shield: a test rule list compiled");
            [shield_tab.web_view.configuration.userContentController addContentRuleList:test_rules];
            NSString *shield_page = @"<title>Shielded</title><img src=\"https://blocked.example/ad.png?v=1\">"
                                    @"<div id=\"ad\" style=\"height:40px\">ad</div><p class=\"promo big\">promo</p>"
                                    @"<section class=\"box\"><b>bold</b></section>";
            [shield_tab.web_view loadHTMLString:shield_page baseURL:[NSURL URLWithString:site]];
            check(check_wait(^bool { return !shield_tab.load_pending && shield_tab.page_report.blocked == 1; }, 5),
                  "shield: WebKit reports the blocked image to the tab's page report");
            check([shield_tab.page_report.hosts isEqualToArray:@[@"blocked.example"]]
                  && [shield_tab.page_report.items isEqualToArray:@[@"https://blocked.example/ad.png"]],
                  "shield: the report has the blocked item (without its query) and its host");
            NSToolbarItem *tab_shield = nil;
            for (NSToolbarItem *item in shield_tab.window.toolbar.items) {
                if ([item.itemIdentifier isEqualToString:@"content-blocker"]) {
                    tab_shield = item;
                }
            }
            [shield_tab validateUserInterfaceItem:tab_shield];
            if (@available(macOS 26.0, *)) {
                check([tab_shield.badge.text isEqualToString:[NSItemBadge badgeWithCount:1].text], "shield: a red badge counts the blocked item");
            }
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check_spin(0.3);
            NSPopover *shield_popover = [shield_tab valueForKey:@"blocker_popover"];
            __block NSView *shield_root = shield_popover.contentViewController.view;   /* item_rows reads the popover open now */
            NSSwitch *site_switch = (NSSwitch *)view_of_class(shield_root, NSSwitch.class);
            NSTextField *site_label = labels_and_links(shield_root, @"Block ads on site.example", &links);
            NSTextField *blocked_heading = labels_and_links(shield_root, @"1 item blocked from 1 domain", &links);
            check(shield_popover.shown && blocked_heading != nil,
                  "shield: the popover counts the block and its domains");
            check(site_switch != nil && site_label != nil && site_switch.enabled
                  && site_switch.state == NSControlStateValueOn
                  && NSMinY([site_switch convertRect:site_switch.bounds toView:shield_root])
                     > NSMinY([blocked_heading convertRect:blocked_heading.bounds toView:shield_root]),
                  "shield: the site's switch at the top, on for a site the blocker covers");
            NSArray<NSButton *> *(^item_rows)(void) = ^NSArray<NSButton *> * {
                NSMutableArray<NSButton *> *rows = [NSMutableArray array];
                NSMutableArray<NSView *> *todo = [NSMutableArray arrayWithObject:shield_root];
                while (todo.count > 0) {
                    NSView *view = todo.firstObject;
                    [todo removeObjectAtIndex:0];
                    [todo addObjectsFromArray:view.subviews];
                    if ([view isKindOfClass:NSButton.class] && ((NSButton *)view).action == NSSelectorFromString(@"item_toggled:")) {
                        [rows addObject:(NSButton *)view];
                    }
                }
                return rows;
            };
            /* The path beside an item's checkbox, in the checkbox's row. */
            NSTextField *(^row_label)(NSButton *) = ^NSTextField *(NSButton *check) {
                for (NSView *view in check.superview.subviews) {
                    if ([view isKindOfClass:NSTextField.class]) {
                        return (NSTextField *)view;
                    }
                }
                return nil;
            };
            NSArray<NSButton *> *rows = item_rows();
            NSClickGestureRecognizer *label_click = (NSClickGestureRecognizer *)row_label(rows.firstObject).gestureRecognizers.firstObject;
            check(rows.count == 1 && [rows[0].accessibilityLabel isEqualToString:@"/ad.png"] && [row_label(rows[0]).stringValue isEqualToString:@"/ad.png"]
                  && label_click.target == rows[0] && label_click.action == @selector(performClick:)
                  && labels_and_links(shield_root, @"blocked.example", &links) != nil && rows[0].state == NSControlStateValueOn
                  && rows[0].enabled && [rows[0].toolTip isEqualToString:@"https://blocked.example/ad.png"],
                  "shield: a ticked checkbox per blocked item beside its path, which toggles it too, under its host's header; nothing for the page's own domain");
            NSButton *eraser_button  = [shield_popover valueForKey:@"eraser_button"];
            NSButton *restore_button = [shield_popover valueForKey:@"restore_button"];
            check(eraser_button.enabled && [eraser_button.title isEqualToString:@"Eraser"]
                  && !restore_button.enabled && [restore_button.title isEqualToString:@"Restore Hidden"]
                  && NSMinY(eraser_button.frame) == NSMinY(restore_button.frame),
                  "shield: Eraser beside Restore Hidden, which waits for something hidden");
            check(snapshot(shield_root.window, dir, @"blocker"), "snapshot: the shield's popover");
            /* Each click reloads the page, which a string's page cannot
             * survive (a reload asks the network for its made-up address):
             * the checks read the choice and the row, and the page is
             * loaded again after. */
            [rows[0] performClick:nil];
            check_spin(0.5);   /* the reload under way */
            check(check_wait(^bool { return !shield_tab.load_pending && !context.adblock.busy; }, 10)
                  && [context.adblock allows_item:@"https://blocked.example/ad.png" on_site:@"site.example"]
                  && [row_label(item_rows().firstObject).stringValue isEqualToString:@"/ad.png  allowed by you"]
                  && item_rows().firstObject.state == NSControlStateValueOff,
                  "shield: unticking a blocked item allows it on the site; it stays listed, marked as the user's choice");
            [item_rows().firstObject performClick:nil];
            check_spin(0.5);
            check(check_wait(^bool { return !shield_tab.load_pending && !context.adblock.busy; }, 10)
                  && [context.adblock allowed_items_on_site:@"site.example"].count == 0,
                  "shield: ticking it again hands the item back to the lists");
            [shield_tab.web_view loadHTMLString:shield_page baseURL:[NSURL URLWithString:site]];
            check(check_wait(^bool { return !shield_tab.load_pending; }, 5), "shield: the page loaded again");

            /* The element picker: the page's own events are dispatched
             * from the client world, where the picker listens; a click
             * hides the element by its id, its tag and classes, or its
             * place under an ancestor with one. */
            id (^page_js)(NSString *, NSDictionary *) = ^id (NSString *js, NSDictionary *args) {
                __block id result = nil;
                __block BOOL answered = NO;
                [shield_tab.web_view callAsyncJavaScript:js arguments:args inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                                       completionHandler:^(id value, NSError *error) { result = value; answered = YES; }];
                check_wait(^bool { return answered; }, 5);
                return result;
            };
            NSString *pick_js = @"if (typeof window.browser_picker_done !== 'function') { return false; }"
                                @"var el = document.querySelector(q), r = el.getBoundingClientRect();"
                                @"var o = { clientX: r.left + 2, clientY: r.top + 2, bubbles: true, cancelable: true };"
                                @"el.dispatchEvent(new MouseEvent('mousemove', o)); el.dispatchEvent(new MouseEvent('click', o));"
                                @"return getComputedStyle(el).display === 'none';";
            [eraser_button performClick:nil];
            check_spin(0.3);
            check(!shield_popover.shown && [page_js(pick_js, @{ @"q": @"#ad" }) boolValue], "picker: Eraser closes the popover; a click hides the element");
            [shield_tab start_element_picker];
            check_spin(0.2);
            check([page_js(pick_js, @{ @"q": @"p.promo" }) boolValue], "picker: a second pick");
            [shield_tab start_element_picker];
            check_spin(0.2);
            check([page_js(pick_js, @{ @"q": @"section.box b" }) boolValue], "picker: a third pick");
            NSArray<NSString *> *picked = @[@"#ad", @"p.promo.big", @"section.box > b:nth-of-type(1)"];
            check(check_wait(^bool { return [[context.adblock hidden_on_site:@"site.example"] isEqualToArray:picked]; }, 5),
                  "picker: hidden on the site by id, by tag and class names, and under an ancestor with a class");
            [shield_tab start_element_picker];
            check_spin(0.2);
            page_js(@"document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); return true;", @{});
            check(check_wait(^bool { return [page_js(@"return typeof window.browser_picker_done;", @{}) isEqualToString:@"undefined"]
                                       || [page_js(@"return window.browser_picker_done === null;", @{}) boolValue]; }, 5)
                  && [context.adblock hidden_on_site:@"site.example"].count == 3,
                  "picker: Esc stops it with nothing hidden");
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check_spin(0.3);
            shield_popover = [shield_tab valueForKey:@"blocker_popover"];
            restore_button   = [shield_popover valueForKey:@"restore_button"];
            check(restore_button.enabled && [restore_button.title isEqualToString:@"Restore Hidden (3)"], "shield: Restore Hidden counts the hidden elements");
            page_js(@"window.before_reset = true; return true;", @{});
            [restore_button performClick:nil];
            check_spin(0.5);
            check(check_wait(^bool { return !shield_tab.load_pending && [context.adblock hidden_on_site:@"site.example"].count == 0
                                           && [page_js(@"return window.before_reset === undefined;", @{}) boolValue]; }, 10),
                  "shield: Restore Hidden forgets them and reloads the page (a new document)");
            site_switch = (NSSwitch *)view_of_class(shield_popover.contentViewController.view, NSSwitch.class);
            [site_switch performClick:nil];
            check(check_wait(^bool { return !shield_tab.load_pending && ![context.adblock blocks_host:@"site.example"]; }, 5)
                  && shield_popover.shown && site_switch.state == NSControlStateValueOff,
                  "shield: the switch allows the site's ads and reloads, and the popover stays");
            check([shield_tab validateUserInterfaceItem:tab_shield] && tab_shield.image == shared_ui_symbol(@"shield.slash", 0.0),
                  "shield: struck through while the site's ads are allowed");
            if (@available(macOS 26.0, *)) {
                check(tab_shield.badge == nil, "shield: no badge while the site's ads are allowed");
            }
            [context.adblock set_host:@"site.example" blocks:YES];
            [shield_popover close];
            /* Closing animates: the command would close it again rather than open a new one. */
            check(check_wait(^bool { return !shield_popover.shown; }, 2), "shield: the popover closed");
            /* A transient popover closes itself on the mouse-down of a click
             * outside it, and AppKit does not always count the shield as
             * inside (not while its badge is redrawn as a page loads): the
             * shield's action, on that click's mouse-up, must not open it
             * again.  A later click does.  The clicks are dequeued through
             * NSApp, so NSApp.currentEvent is each in turn. */
            NSEvent *(^dequeue_click)(NSEventType, NSInteger) = ^NSEvent *(NSEventType type, NSInteger number) {
                [NSApp postEvent:[NSEvent mouseEventWithType:type location:NSMakePoint(10, 10) modifierFlags:0 timestamp:0
                                                 windowNumber:shield_tab.window.windowNumber context:nil
                                                  eventNumber:number clickCount:1 pressure:1] atStart:YES];
                return [NSApp nextEventMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp untilDate:nil
                                             inMode:NSDefaultRunLoopMode dequeue:YES];
            };
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check_spin(0.3);
            NSPopover *toggled = [shield_tab valueForKey:@"blocker_popover"];
            dequeue_click(NSEventTypeLeftMouseDown, 4242);
            [toggled close];   /* what the transient behaviour does on the mouse-down */
            dequeue_click(NSEventTypeLeftMouseUp, 4242);
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check(check_wait(^bool { return !toggled.shown; }, 2) && [shield_tab valueForKey:@"blocker_popover"] == toggled,
                  "shield: the click whose mouse-down closed the popover does not open it again");
            dequeue_click(NSEventTypeLeftMouseUp, 4243);
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check_spin(0.3);
            NSPopover *reopened = [shield_tab valueForKey:@"blocker_popover"];
            check(reopened != toggled && reopened.shown, "shield: the next click opens it");
            [reopened close];
            check(check_wait(^bool { return !reopened.shown; }, 2), "shield: closed again");

            /* A busy page: items from three hosts, some with paths longer
             * than the popover is wide, more rows than fit before the list
             * scrolls.  Each host heads its group, and every row is as
             * tall as its wrapped path needs, at the font of the rest. */
            NSMutableString *busy_page = [NSMutableString stringWithString:@"<title>Busy</title>"];
            NSArray<NSString *> *busy_hosts = @[@"improving.blocked.example", @"ads.blocked.example", @"blocked.example"];
            for (NSString *host in busy_hosts) {
                for (int i = 0; i < 4; i++) {
                    [busy_page appendFormat:@"<img src=\"https://%@/%@%d.png\">", host,
                        i % 2 == 0 ? @"t/sl_c_android_v_8_mobile_app_launch_q_dist_link_and_more_of_a_tracking_path_" : @"p", i];
                }
            }
            /* Blocking the site again re-applied the blocker's own (empty) set over the test's list. */
            check_wait(^bool { return !context.adblock.busy; }, 10);
            check_spin(0.3);
            [shield_tab.web_view.configuration.userContentController addContentRuleList:test_rules];
            [shield_tab.web_view loadHTMLString:busy_page baseURL:[NSURL URLWithString:site]];
            check(check_wait(^bool { return !shield_tab.load_pending && shield_tab.page_report.blocked == 12; }, 5),
                  "shield: a busy page's twelve blocked items reported");
            [shield_tab run_command:shared_command_menu_item(@"content-blocker", nil)];
            check_spin(0.3);
            shield_popover = [shield_tab valueForKey:@"blocker_popover"];
            shield_root    = shield_popover.contentViewController.view;
            /* Scroll bars shown always (System Settings ▸ Appearance), as
             * with a mouse: the scroller takes its width from the list. */
            NSScrollView *items_scroll = [shield_popover valueForKey:@"items_scroll"];
            items_scroll.scrollerStyle = NSScrollerStyleLegacy;
            [NSNotificationCenter.defaultCenter postNotificationName:browser_adblock_changed object:context.adblock];   /* the popover redraws */
            check_spin(0.3);
            [shield_root layoutSubtreeIfNeeded];
            rows = item_rows();
            BOOL rows_fit = rows.count == 12;
            CGFloat visible_w = NSWidth(items_scroll.contentView.bounds);
            NSFont *path_font = nil;
            for (NSButton *check_box in rows) {
                /* The wrapped text's own height at the label's width, measured apart from AppKit's cells. */
                NSTextField *label = row_label(check_box);
                NSRect text = [label.attributedStringValue boundingRectWithSize:NSMakeSize(NSWidth(label.frame) - 4.0, 10000.0)
                                                                        options:NSStringDrawingUsesLineFragmentOrigin];
                NSView *row = check_box.superview;
                path_font = [label.attributedStringValue attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
                /* The checkbox centred on the path's first line (rows are not flipped: the top is maxY). */
                CGFloat first_line_mid = NSMaxY([label alignmentRectForFrame:label.frame])
                                       - [[[NSLayoutManager alloc] init] defaultLineHeightForFont:path_font] / 2.0;
                rows_fit = rows_fit && fabs(NSMidY([check_box alignmentRectForFrame:check_box.frame]) - first_line_mid) <= 1.0;
                rows_fit = rows_fit && NSHeight(label.frame) >= ceil(NSHeight(text)) && NSHeight(label.frame) >= 13.0
                           && NSMinX(label.frame) <= NSMaxX(check_box.frame) + 8.0 && NSWidth(check_box.frame) <= 24.0
                           && NSHeight(row.frame) >= NSHeight(label.frame) && NSHeight(row.frame) >= NSHeight([check_box alignmentRectForFrame:check_box.frame])
                           && fabs(NSWidth(row.frame) - visible_w) < 0.5
                           /* A label's frame is padded past its layout edges: measure those. */
                           && NSMaxX([row convertRect:[label alignmentRectForFrame:label.frame] toView:items_scroll.contentView]) <= visible_w + 0.5;
            }
            NSTextField *busy_header = labels_and_links(shield_root, @"improving.blocked.example", &links);
            check(rows_fit && busy_header != nil && busy_header.font.pointSize == path_font.pointSize
                  && (busy_header.font.fontDescriptor.symbolicTraits & NSFontDescriptorTraitBold) != 0,
                  "shield: every row as tall as its wrapped path, its checkbox centred on the first line, inside the list beside a scroller, under bold host headers of the rows' size");
            check(snapshot(shield_root.window, dir, @"blocker-busy"), "snapshot: the shield's popover over a busy page");

            /* An item allowed on the site that this page never loaded is
             * listed for its allow alone.  Ticked, it is handed back but its
             * row stays where it was while the popover is open, so a quick
             * second click unticks the same item (which stops the recompile
             * the first started: adblock_test, with real filter lists; this
             * blocker has none to compile). */
            NSString *gone = @"https://blocked.example/gone.png";
            [context.adblock set_item:gone allowed:YES on_site:@"site.example"];
            check_wait(^bool { return !context.adblock.busy; }, 60);
            NSButton *(^row_for)(NSString *) = ^NSButton *(NSString *path) {
                for (NSButton *check_box in item_rows()) {
                    if ([row_label(check_box).stringValue hasPrefix:path]) {
                        return check_box;
                    }
                }
                return nil;
            };
            NSButton *gone_row = row_for(@"/gone.png");
            check(gone_row != nil && gone_row.state == NSControlStateValueOff, "shield: an allowed item the page did not load is listed, unticked");
            [gone_row performClick:nil];
            gone_row = row_for(@"/gone.png");
            check(gone_row != nil && gone_row.state == NSControlStateValueOn
                  && ![context.adblock allows_item:gone on_site:@"site.example"],
                  "shield: ticked, it is handed back, its row still there");
            [gone_row performClick:nil];
            check([context.adblock allows_item:gone on_site:@"site.example"] && row_for(@"/gone.png").state == NSControlStateValueOff,
                  "shield: a second click on the same row unticks the same item: allowed again");
            [context.adblock set_item:gone allowed:NO on_site:@"site.example"];
            check_wait(^bool { return !context.adblock.busy; }, 60);
            [shield_popover close];
            [shield_tab.window close];
            check(check_wait(^bool { return [browser_window all_windows].count == 1; }, 2), "shield: its tab closed");

            /* A second tab, private, joins no ordinary group. */
            browser_window *tab2 = [tab open_tab_with_url:[NSURL fileURLWithPath:page] in_front:NO];
            check(tab2 != nil && tab2.window.tabGroup == tab.window.tabGroup, "tabs: a new tab joins the window's group");
            check([browser_window all_windows].count == 2, "tabs: both listed");
            check([browser_window front_window] == tab || [browser_window front_window] == tab2, "tabs: a front window");

            /* Sort Tabs by Domain: hosts A to Z, "www." ignored, a local
             * file (no host) first; the shown tab stays shown.  The third
             * tab opens after the second, so the group starts out of order
             * and the sort has to move a tab, in the bar on screen too. */
            browser_window *tab3 = [tab2 open_tab_with_url:[NSURL URLWithString:@"about:blank"] in_front:NO];
            NSDate *sort_deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (tab2.web_view.loading && [sort_deadline timeIntervalSinceNow] > 0) {   /* its file page, else the next load loses to it */
                check_spin(0.1);
            }
            [tab2.web_view loadHTMLString:@"<title>Zeta</title><p>z</p>" baseURL:[NSURL URLWithString:@"https://zeta.example/"]];
            [tab3.web_view loadHTMLString:@"<title>Alpha</title><p>a</p>" baseURL:[NSURL URLWithString:@"https://www.alpha.example/"]];
            sort_deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while ((![tab2.window.title isEqualToString:@"Zeta"] || ![tab3.window.title isEqualToString:@"Alpha"])
                   && [sort_deadline timeIntervalSinceNow] > 0) {
                check_spin(0.1);
            }
            check_spin(0.5);
            NSArray<NSWindow *> *order = tab.window.tabGroup.windows;
            check(order.count == 3 && order[1] == tab2.window && order[2] == tab3.window
                  && [tab_bar_titles(tab.window) isEqualToString:@"[A test page][Zeta][Alpha]"],
                  "tabs: three tabs out of domain order, the bar on screen agreeing");
            if (![tab_bar_titles(tab.window) isEqualToString:@"[A test page][Zeta][Alpha]"]) {
                printf("     group:");
                for (NSWindow *w in order) printf(" [%s]", w.title.UTF8String);
                printf("  bar: %s\n", tab_bar_titles(tab.window).UTF8String);
            }
            NSMenuItem *sort_item = shared_command_menu_item(@"sort-tabs", nil);
            check([tab validateUserInterfaceItem:sort_item], "tabs: Sort Tabs enabled with three tabs");
            tab.window.tabGroup.selectedWindow = tab2.window;
            __block int resizes = 0;   /* the shown tab's content must not be laid out again: that is the flicker */
            id resize_watch = [NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification
                                   object:tab2.window.contentView queue:nil usingBlock:^(NSNotification *n) { resizes++; }];
            [tab2 run_command:sort_item];
            check_spin(0.5);
            order = tab.window.tabGroup.windows;
            check(order.count == 3 && order[0] == tab.window && order[1] == tab3.window && order[2] == tab2.window,
                  "tabs: sorted local file, alpha.example, zeta.example");
            check([tab_bar_titles(tab.window) isEqualToString:@"[A test page][Alpha][Zeta]"], "tabs: the bar on screen shows the sorted order");
            if (![tab_bar_titles(tab.window) isEqualToString:@"[A test page][Alpha][Zeta]"]) {
                printf("     group:");
                for (NSWindow *w in order) printf(" [%s]", w.title.UTF8String);
                printf("  bar: %s\n", tab_bar_titles(tab.window).UTF8String);
            }
            check(tab.window.tabGroup.selectedWindow == tab2.window && tab2.window.visible && resizes == 0,
                  "tabs: the shown tab stays shown, its content never laid out again");
            tab.window.tabGroup.selectedWindow = tab3.window;
            check_spin(0.3);
            check(tab3.window.visible && tab.window.tabGroup.selectedWindow == tab3.window, "tabs: a moved tab shows when picked");
            [tab2 run_command:sort_item];
            check_spin(0.3);
            check([tab_bar_titles(tab.window) isEqualToString:@"[A test page][Alpha][Zeta]"], "tabs: sorting a sorted group changes nothing");

            /* Two tabs: the shown one has to move behind the other, and
             * the bar must not hide while one tab is out of the group. */
            [tab2.window close];
            check_spin(0.3);
            [tab.web_view loadHTMLString:@"<title>Zulu</title><p>z</p>" baseURL:[NSURL URLWithString:@"https://zulu.example/"]];
            sort_deadline = [NSDate dateWithTimeIntervalSinceNow:5];
            while (![tab.window.title isEqualToString:@"Zulu"] && [sort_deadline timeIntervalSinceNow] > 0) {
                check_spin(0.1);
            }
            tab.window.tabGroup.selectedWindow = tab.window;
            check_spin(0.3);
            resizes = 0;
            id resize_watch2 = [NSNotificationCenter.defaultCenter addObserverForName:NSViewFrameDidChangeNotification
                                    object:tab.window.contentView queue:nil usingBlock:^(NSNotification *n) { resizes++; }];
            check([tab_bar_titles(tab.window) isEqualToString:@"[Zulu][Alpha]"], "tabs: two tabs out of order");
            [tab run_command:sort_item];
            check_spin(0.5);
            check([tab_bar_titles(tab.window) isEqualToString:@"[Alpha][Zulu]"] && tab.window.tabGroup.windows.count == 2
                  && tab.window.tabGroup.selectedWindow == tab.window && resizes == 0 && tab.window.tabGroup.tabBarVisible,
                  "tabs: two tabs sorted on screen, the shown one kept, no relayout, the bar still there");
            if (![tab_bar_titles(tab.window) isEqualToString:@"[Alpha][Zulu]"] || resizes != 0) {
                printf("     bar: %s  resizes %d\n", tab_bar_titles(tab.window).UTF8String, resizes);
            }
            [NSNotificationCenter.defaultCenter removeObserver:resize_watch];
            [NSNotificationCenter.defaultCenter removeObserver:resize_watch2];
            [tab3.window close];
            check(check_wait(^bool { return [browser_window all_windows].count == 1; }, 2), "tabs: the closed one is gone");
            [tab.window close];
            check_spin(0.3);
        }
        check_spin(0.5);
        check(weak_tab == nil, "release: the tab controller is gone after close");
        check(weak_window == nil, "release: its window is gone");
        check([browser_window all_windows].count == 0, "release: no tabs listed");

        /* ── The library ── */
        __weak browser_library_window *weak_library = nil;
        @autoreleasepool {
            browser_library_window *library = [[browser_library_window alloc] init_with_context:context];
            weak_library = library;
            [library show_page:browser_library_bookmarks];
            check_chrome(library.window, "library");
            NSTableView *sidebar = library.sidebar;
            /* Every folder starts folded: the toolbar folder holds Web, so
             * it has the folding triangle, folded, and Web is hidden. */
            check(sidebar.numberOfRows == 3, "library: sidebar opens with Bookmarks, the Bookmarks Toolbar folder folded, and History");
            NSTableCellView *first = [sidebar viewAtColumn:0 row:0 makeIfNecessary:YES];
            NSTableCellView *last  = [sidebar viewAtColumn:0 row:2 makeIfNecessary:YES];
            check([first.textField.stringValue isEqualToString:@"Bookmarks"] && [last.textField.stringValue isEqualToString:@"History"]
                  && first.textField.frame.size.width > 40, "library: sidebar rows are labelled");
            check(sidebar.selectedRow == 0, "library: Bookmarks selected");
            NSTableCellView *toolbar_side = [sidebar viewAtColumn:0 row:1 makeIfNecessary:YES];
            NSButton *fold = nil, *web_fold = nil, *top_fold = nil;
            for (NSView *sub in toolbar_side.subviews) if ([sub.identifier isEqualToString:@"fold"]) fold = (NSButton *)sub;
            for (NSView *sub in first.subviews)        if ([sub.identifier isEqualToString:@"fold"]) top_fold = (NSButton *)sub;
            check(fold != nil && !fold.hidden && fold.state == NSControlStateValueOff && fold.bezelStyle == NSBezelStyleDisclosure
                  && NSMaxX(fold.frame) == NSMinX(toolbar_side.imageView.frame) && top_fold.hidden,
                  "library: a folder with folders in it has the folding triangle, folded, just before its icon");
            /* Unfolding shows Web, indented, with no triangle; folding hides
             * it again. */
            [fold performClick:nil];
            check(sidebar.numberOfRows == 4, "library: unfolding the toolbar folder shows Web");
            NSTableCellView *web_side = [sidebar viewAtColumn:0 row:2 makeIfNecessary:YES];
            for (NSView *sub in web_side.subviews) if ([sub.identifier isEqualToString:@"fold"]) web_fold = (NSButton *)sub;
            check([web_side.textField.stringValue isEqualToString:@"Web"] && web_side.imageView.image != nil
                  && NSMinX(web_side.imageView.frame) == 2 * 14 && NSMinX(first.imageView.frame) == 0 && web_fold.hidden,
                  "library: a nested folder is indented by its depth, with a folder icon");
            fold = nil;
            for (NSView *sub in [(NSTableCellView *)[sidebar viewAtColumn:0 row:1 makeIfNecessary:YES] subviews]) if ([sub.identifier isEqualToString:@"fold"]) fold = (NSButton *)sub;
            check(fold.state == NSControlStateValueOn, "library: the triangle shows it unfolded");
            [fold performClick:nil];
            check(sidebar.numberOfRows == 3 && [[(NSTableCellView *)[sidebar viewAtColumn:0 row:2 makeIfNecessary:YES] textField].stringValue isEqualToString:@"History"],
                  "library: folding the toolbar folder hides Web");
            /* Reopening the window folds everything again. */
            fold = nil;
            for (NSView *sub in [(NSTableCellView *)[sidebar viewAtColumn:0 row:1 makeIfNecessary:YES] subviews]) if ([sub.identifier isEqualToString:@"fold"]) fold = (NSButton *)sub;
            [fold performClick:nil];
            [library.window orderOut:nil];
            [library show_page:browser_library_bookmarks];
            check(sidebar.numberOfRows == 3, "library: reopening the window folds every folder again");
            fold = nil;
            for (NSView *sub in [(NSTableCellView *)[sidebar viewAtColumn:0 row:1 makeIfNecessary:YES] subviews]) if ([sub.identifier isEqualToString:@"fold"]) fold = (NSButton *)sub;
            [fold performClick:nil];
            check(sidebar.numberOfRows == 4, "library: unfolding brings Web back");
            NSTableView *list = library.table;
            check([list tableColumnWithIdentifier:@"folder"] == nil, "library: no Folder column");
            check(list.numberOfRows == 3, "library: the top level: the Bookmarks Toolbar folder, Example and the page");
            NSTableCellView *first_cell = [list viewAtColumn:0 row:0 makeIfNecessary:YES];
            NSTableCellView *second_cell = [list viewAtColumn:0 row:1 makeIfNecessary:YES];
            check(first_cell.imageView != nil && first_cell.imageView.image != nil && first_cell.imageView.frame.size.width == 16
                  && NSMinX(first_cell.textField.frame) > NSMaxX(first_cell.imageView.frame)
                  && [first_cell.textField.stringValue isEqualToString:@BROWSER_BOOKMARKS_TOOLBAR]
                  && first_cell.imageView.image == shared_ui_symbol(@"folder", browser_look_favicon)
                  && second_cell.imageView.image == [browser_favicons placeholder],
                  "library: a folder row with the folder icon, a bookmark with its site icon (the globe until known)");
            /* A long address gives way: the Added dates still show whole. */
            int64_t long_id = browser_store_bookmark_add(store, "Long",
                "https://long.example/a/very/long/path/that/would/take/the/whole/width/of/the/list/and/more/besides/index.html",
                0, 1700000000, NULL);
            [library refresh];
            [library.window layoutIfNeeded];
            NSInteger when_column = [list columnWithIdentifier:@"when"];
            BOOL dates_whole = list.numberOfRows == 4 && when_column >= 0;
            for (NSInteger r = 0; dates_whole && r < list.numberOfRows; r++) {
                NSTextField *date = [(NSTableCellView *)[list viewAtColumn:when_column row:r makeIfNecessary:YES] textField];
                [date.superview layoutSubtreeIfNeeded];
                dates_whole = date.stringValue.length == 0 || ceil(date.intrinsicContentSize.width) <= NSWidth(date.frame);
            }
            check(dates_whole, "library: a long address leaves the Added dates whole");
            browser_store_bookmark_remove(store, long_id, NULL);
            [library refresh];
            /* A new folder inside the shown one, a drag of two rows onto it
             * (the pasteboard writer and the move), and its deletion with
             * its contents. */
            [library show_folder:toolbar_id];
            check(sidebar.selectedRow == 1 && list.numberOfRows == 2, "library: showing a folder selects it and lists its contents");
            int64_t made = browser_store_folder_add(store, "Later", toolbar_id, 0, NULL);
            [library refresh];
            check(list.numberOfRows == 3 && sidebar.numberOfRows == 5, "library: a new folder appears in the list and the sidebar");
            NSPasteboardItem *writer = (NSPasteboardItem *)[(id<NSTableViewDataSource>)library tableView:list pasteboardWriterForRow:0];
            check([[writer stringForType:browser_bookmark_pasteboard_type] isEqualToString:[NSString stringWithFormat:@"%lld", web_id]],
                  "library: a dragged row carries its id");
            /* A browser window watches the move: its bookmarks bar must
             * follow at once (browser_store_touched), without a poll. */
            browser_window *watcher = [[browser_window alloc] init_with_context:context private:NO data_store:nil configuration:nil];
            [watcher showWindow:nil];
            check_spin(0.1);
            [library move_ids:@[@(web_id), @(made)] to_folder:made before:0];   /* Later into itself is refused: a panel says so */
            check_spin(0.1);
            browser_bookmark_list after = { 0 };
            browser_store_bookmarks(store, NULL, &after, NULL);
            check(browser_bookmark_list_find(&after, web_id)->parent_id == made && browser_bookmark_list_find(&after, made)->parent_id == toolbar_id,
                  "library: a drop files the rows in the folder; the folder itself stays where it was");
            /* The move is announced (browser_store_touched), so the bookmarks
             * bar of the browser window follows at once: Later took Web's
             * place in the Bookmarks Toolbar folder. */
            NSArray<NSButton *> *bar_now = nil;
            for (NSTitlebarAccessoryViewController *acc in watcher.window.titlebarAccessoryViewControllers) {
                if ([acc.view respondsToSelector:@selector(buttons)]) {
                    bar_now = [acc.view performSelector:@selector(buttons)];
                }
            }
            check(bar_now.count == 2 && [bar_now[0].title isEqualToString:@"Acid3"] && [bar_now[1].title isEqualToString:@"Later"],
                  "bookmarks bar: a Library move into the Bookmarks Toolbar folder shows on the bar at once (Web gone into Later, which follows Acid3)");
            /* Reordering: a drop above Acid3 (move_ids…before:) puts Later
             * first in the folder, and so on the bar. */
            int64_t acid3_id = 0;
            for (size_t i = 0; i < after.count; i++) {
                if (strcmp(after.items[i].title, "Acid3") == 0) {
                    acid3_id = after.items[i].id;
                }
            }
            [library move_ids:@[@(made)] to_folder:toolbar_id before:acid3_id];
            check_spin(0.1);
            bar_now = nil;
            for (NSTitlebarAccessoryViewController *acc in watcher.window.titlebarAccessoryViewControllers) {
                if ([acc.view respondsToSelector:@selector(buttons)]) {
                    bar_now = [acc.view performSelector:@selector(buttons)];
                }
            }
            check(bar_now.count == 2 && [bar_now[0].title isEqualToString:@"Later"] && [bar_now[1].title isEqualToString:@"Acid3"]
                  && [[[library valueForKey:@"rows"][0] valueForKey:@"title"] isEqualToString:@"Later"],
                  "library: a drop above a row reorders the folder; the bar and the list follow");
            [watcher.window close];
            check_spin(0.2);
            for (NSWindow *w in NSApp.windows) {
                if ([w isKindOfClass:NSPanel.class] && w.isVisible) {
                    [w close];
                }
            }
            browser_bookmark_list_free(&after);
            check(list.numberOfRows == 2, "library: the moved folder left the list");
            browser_store_bookmark_remove(store, made, NULL);
            [library refresh];
            browser_store_bookmarks(store, NULL, &after, NULL);
            check(after.count == 4 && sidebar.numberOfRows == 3, "library: deleting the folder took Web and WebKit with it");
            browser_bookmark_list_free(&after);
            [library show_page:browser_library_bookmarks];
            [library refresh];
            /* Edit Bookmark…: the context menu's item, for one bookmark
             * only, opens the Add Bookmark panel filled in; an address
             * that is only words is refused with the panel left open; a
             * new folder path is made and the bookmark moved into it. */
            NSArray *edit_rows = [library valueForKey:@"rows"];
            NSUInteger example_row = [edit_rows indexOfObjectPassingTest:^BOOL(id row, NSUInteger i, BOOL *stop) {
                return [[row valueForKey:@"title"] isEqualToString:@"Example"];
            }];
            NSUInteger folder_row = [edit_rows indexOfObjectPassingTest:^BOOL(id row, NSUInteger i, BOOL *stop) {
                return [[row valueForKey:@"is_folder"] boolValue];
            }];
            NSMenuItem *edit_item = shared_command_menu_item(@"edit-item", nil);
            check([list.menu indexOfItemWithTitle:edit_item.title] >= 0, "library: the list's context menu offers Edit Bookmark…");
            [list selectRowIndexes:[NSIndexSet indexSetWithIndex:folder_row] byExtendingSelection:NO];
            check(![(id)library validateMenuItem:edit_item], "library: Edit Bookmark… is off for a folder");
            [list selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)] byExtendingSelection:NO];
            check(![(id)library validateMenuItem:edit_item], "library: Edit Bookmark… is off for several rows");
            [list selectRowIndexes:[NSIndexSet indexSetWithIndex:example_row] byExtendingSelection:NO];
            check([(id)library validateMenuItem:edit_item], "library: Edit Bookmark… is on for one bookmark");
            int64_t example_id = [[edit_rows[example_row] valueForKey:@"row_id"] longLongValue];
            [library run_command:edit_item];
            check_spin(0.1);
            NSPanel *edit_panel = visible_panel();
            NSTextField *edit_title   = panel_control(edit_panel.contentView, NSTextField.class, @"Title");
            NSTextField *edit_address = panel_control(edit_panel.contentView, NSTextField.class, @"Address");
            NSComboBox  *edit_folder  = panel_control(edit_panel.contentView, NSComboBox.class, @"Folder");
            NSButton *edit_save = panel_control(edit_panel.contentView, NSButton.class, @"Save");
            check([edit_panel.title isEqualToString:@"Edit Bookmark"] && edit_save != nil
                  && [edit_title.stringValue isEqualToString:@"Example"]
                  && [edit_address.stringValue isEqualToString:@"https://example.com/"]
                  && [edit_folder.stringValue isEqualToString:@"Bookmarks"],
                  "library: Edit Bookmark… shows the bookmark's title, address and folder");
            edit_title.stringValue   = @"Example Edited";
            edit_address.stringValue = @"not an address";
            [edit_save performClick:nil];
            check_spin(0.1);
            check(edit_panel.isVisible, "edit bookmark: words that are not an address are refused, the panel stays");
            edit_address.stringValue = @"example.org/x";
            edit_folder.stringValue  = @"Edited / Deeper";
            [edit_save performClick:nil];
            check_spin(0.1);
            browser_bookmark_list edited = { 0 };
            browser_store_bookmarks(store, NULL, &edited, NULL);
            const browser_bookmark *changed = browser_bookmark_list_find(&edited, example_id);
            char *changed_path = changed != NULL ? browser_bookmark_list_path(&edited, changed->parent_id) : NULL;
            check(!edit_panel.isVisible && changed != NULL && strcmp(changed->title, "Example Edited") == 0
                  && strcmp(changed->url, "https://example.org/x") == 0
                  && changed_path != NULL && strcmp(changed_path, "Edited / Deeper") == 0,
                  "edit bookmark: saved the title, the address as typed in the address field, and moved it to a new folder");
            free(changed_path);
            browser_bookmark_list_free(&edited);
            int64_t edited_folder = 0;
            browser_store_folder_find(store, "Edited", 0, &edited_folder, NULL);
            browser_store_bookmark_update(store, example_id, "Example", "https://example.com/", NULL);
            browser_store_bookmark_move(store, example_id, 0, 0, NULL);
            browser_store_bookmark_remove(store, edited_folder, NULL);
            [library refresh];
            /* The sidebar alone, so its rows can be seen: a vibrant sidebar
             * renders as a blank pane in a whole-window snapshot.  Even so
             * only the selected row's text survives the capture: the rest is
             * vibrant text, which cacheDisplayInRect does not blend. */
            NSView *pane = sidebar.enclosingScrollView;
            NSBitmapImageRep *rep = [pane bitmapImageRepForCachingDisplayInRect:pane.bounds];
            [pane cacheDisplayInRect:pane.bounds toBitmapImageRep:rep];
            check([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                      writeToFile:[dir stringByAppendingPathComponent:@"library-sidebar.png"] atomically:YES], "snapshot: library sidebar");
            check(snapshot(library.window, dir, @"library"), "snapshot: library");
            [library show_page:browser_library_history];
            library.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
            check(snapshot(library.window, dir, @"library-history-dark"), "snapshot: library, history, dark");
            [library.window close];
        }
        check_spin(0.5);
        check(weak_library == nil, "release: the library is gone after close");

        /* ── Settings ── */
        __weak browser_settings_window *weak_settings = nil;
        @autoreleasepool {
            browser_settings_window *settings = [[browser_settings_window alloc] init_with_context:context];
            weak_settings = settings;
            [settings show];
            check((settings.window.styleMask & NSWindowStyleMaskTitled) != 0 && !settings.window.titlebarAppearsTransparent, "settings: titled window");
            /* The sections are a row of tabs under the title, in the title
             * bar, as Mail's settings: a tile icon over a label, spaced by
             * the look, not by a toolbar; one pane shows at a time and the
             * window takes its height. */
            NSView *header = settings.window.contentView.subviews.firstObject;
            NSView *row    = header.subviews.firstObject;
            NSArray<NSView *> *tabs = row.subviews;
            check(settings.window.toolbar == nil && tabs.count == 8 && [settings.window.title isEqualToString:@"General"]
                  && NSMaxY(header.frame) == NSMaxY(settings.window.contentView.bounds)
                  && NSMinX(tabs.firstObject.frame) >= 0 && NSMaxX(tabs.lastObject.frame) <= NSWidth(row.frame)
                  && NSWidth(row.frame) <= NSWidth(settings.window.contentView.bounds),
                  "settings: eight section tabs in a row at the top, inside the window, General titled");
            BOOL tabs_ok = tabs.count == 8;
            for (NSView *tab in tabs) {
                NSImageView *icon  = (NSImageView *)tab.subviews.firstObject;
                NSTextField *label = (NSTextField *)tab.subviews.lastObject;
                NSRect text = [label alignmentRectForFrame:label.frame];   /* the label's frame carries its own 2 pt inset */
                tabs_ok = tabs_ok && [icon isKindOfClass:NSImageView.class] && icon.image != nil && !icon.image.template
                          && [label isKindOfClass:NSTextField.class] && label.stringValue.length > 0
                          && NSMinY(icon.frame) - NSMaxY(text) == 5                  /* the label 5 pt under the tile */
                          && NSMinX(text) - NSMinX(tab.bounds) == 8 && NSMaxX(tab.bounds) - NSMaxX(text) == 8;
            }
            if (tabs.count == 8) {
                NSView *tab = tabs.firstObject;
                NSView *icon = tab.subviews.firstObject, *label = tab.subviews.lastObject;
                printf("     tab %s icon %s label %s\n", NSStringFromRect(tab.frame).UTF8String,
                       NSStringFromRect(icon.frame).UTF8String, NSStringFromRect(label.frame).UTF8String);
            }
            check(tabs_ok, "settings: every tab has a full-colour icon 5 pt above its label, with 8 pt of highlight at the sides");
            /* Every tab as wide as the others, so the icons are evenly
             * spaced; Content Blocking wraps onto a second line instead. */
            BOOL even = tabs.count == 8;
            for (NSUInteger i = 1; even && i < tabs.count; i++) {
                even = NSWidth(tabs[i].frame) == NSWidth(tabs[0].frame)
                    && NSMinX(tabs[i].frame) - NSMaxX(tabs[i - 1].frame) == NSMinX(tabs[1].frame) - NSMaxX(tabs[0].frame);
            }
            NSTextField *general_label  = tabs.count == 8 ? (NSTextField *)tabs[0].subviews.lastObject : nil;
            NSTextField *blocking_label = tabs.count == 8 ? (NSTextField *)tabs[3].subviews.lastObject : nil;
            check(even && [blocking_label.stringValue isEqualToString:@"Content Blocking"]
                  && NSHeight(blocking_label.frame) > 1.5 * NSHeight(general_label.frame),
                  "settings: the tabs are equally wide and evenly spaced; Content Blocking wraps to two lines");
            check(settings.window.contentView.subviews.count == 2, "settings: the row and one pane in the window");
            CGFloat general_h = settings.window.frame.size.height;
            NSButton *url_switch = [settings valueForKey:@"url_title_switch"];
            check([url_switch isKindOfClass:NSButton.class] && url_switch.state == NSControlStateValueOff
                  && [url_switch.title containsString:@"address"] && url_switch.window == settings.window,
                  "settings: General offers the address-in-title switch, off");
            NSButton *control_switch = [settings valueForKey:@"control_switch"];
            check(control_switch != nil && control_switch.state == NSControlStateValueOff
                  && [control_switch.title containsString:@"automation"] && control_switch.window == settings.window,
                  "settings: General offers the automation switch, off");
            NSPopUpButton *agent_popup = [settings valueForKey:@"agent_popup"];
            NSTextField *agent_field = [settings valueForKey:@"agent_field"];
            check(agent_popup.numberOfItems == 6 && [agent_popup.selectedItem.title hasPrefix:@"Browser"]
                  && [[agent_popup itemAtIndex:1].title isEqualToString:[@"Safari " stringByAppendingString:context.safari_version]]
                  && [[agent_popup itemAtIndex:2].title isEqualToString:@"Chrome"] && !agent_field.enabled,
                  "settings: Appear as offers the browser, Safari with its version, Chrome, Firefox, Edge and Custom; the field waits for Custom");
            [agent_popup selectItemAtIndex:5];
            [NSApp sendAction:agent_popup.action to:agent_popup.target from:agent_popup];
            check(agent_field.enabled && settings.window.firstResponder != nil, "settings: Custom frees the field and puts the cursor in it");
            agent_field.stringValue = @"  Probe/3.0 ";
            [NSApp sendAction:agent_field.action to:agent_field.target from:agent_field];
            char *custom = browser_store_setting(store, BROWSER_SETTING_USER_AGENT_CUSTOM, "");
            check_str(custom, "Probe/3.0", "settings: the custom string is stored trimmed");
            free(custom);
            [agent_popup selectItemAtIndex:0];
            [NSApp sendAction:agent_popup.action to:agent_popup.target from:agent_popup];
            check(!agent_field.enabled, "settings: back to the browser's own, the field is read-only again");
            check(snapshot(settings.window, dir, @"settings"), "snapshot: settings");
            check((settings.window.styleMask & NSWindowStyleMaskResizable) != 0
                  && settings.window.contentMaxSize.height == settings.window.contentMinSize.height
                  && settings.window.contentMaxSize.width > settings.window.contentMinSize.width,
                  "settings: resizable; General, with no table, only wider");

            /* Toolbar: a row per button, the defaults ticked; a change
             * writes the choice, Restore Default clears it. */
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[1]];
            check_spin(0.3);
            NSTableView *toolbar_table = [settings valueForKey:@"toolbar_table"];
            NSButton *back_box = [toolbar_table viewAtColumn:0 row:0 makeIfNecessary:YES];
            NSButton *reader_box = [toolbar_table viewAtColumn:0 row:4 makeIfNecessary:YES];
            NSButton *downloads_box = [toolbar_table viewAtColumn:0 row:5 makeIfNecessary:YES];
            NSTableCellView *downloads_name = [toolbar_table viewAtColumn:1 row:5 makeIfNecessary:YES];
            NSButton *automation_box = [toolbar_table viewAtColumn:0 row:8 makeIfNecessary:YES];
            check([settings.window.title isEqualToString:@"Toolbar"] && toolbar_table.numberOfRows == 9
                  && back_box.state == NSControlStateValueOn && downloads_box.state == NSControlStateValueOn
                  && automation_box.state == NSControlStateValueOn && reader_box.state == NSControlStateValueOff
                  && [downloads_name.textField.stringValue isEqualToString:@"Downloads"],
                  "settings: Toolbar lists nine buttons, Back, Downloads and Automation ticked, Reader not");
            check(snapshot(settings.window, dir, @"settings-toolbar"), "snapshot: settings, Toolbar");
            downloads_box.state = NSControlStateValueOff;
            [NSApp sendAction:downloads_box.action to:downloads_box.target from:downloads_box];
            char *chosen = browser_store_setting(store, BROWSER_SETTING_TOOLBAR, "");
            check_str(chosen, "back,forward,reload,content-blocker,show-library,show-automation", "settings: an untick takes the button out of the stored choice");
            free(chosen);
            [NSApp sendAction:NSSelectorFromString(@"restore_toolbar:") to:settings from:nil];
            char *restored = browser_store_setting(store, BROWSER_SETTING_TOOLBAR, NULL);
            check(restored == NULL, "settings: Restore Default clears the choice");
            free(restored);

            /* Loading: the Back cache ticked, the three that fetch ahead not;
             * a tick is stored. */
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[2]];
            check_spin(0.3);
            NSButton *back_cache_box = [settings valueForKey:@"back_cache_switch"], *connect_box = [settings valueForKey:@"connect_switch"];
            NSButton *prefetch_box = [settings valueForKey:@"prefetch_switch"], *speculation_box = [settings valueForKey:@"speculation_switch"];
            check([settings.window.title isEqualToString:@"Loading"] && connect_box.window == settings.window
                  && back_cache_box.state == NSControlStateValueOn && connect_box.state == NSControlStateValueOff
                  && prefetch_box.state == NSControlStateValueOff && speculation_box.state == NSControlStateValueOff,
                  "settings: Loading has the Back cache on and the three that fetch ahead off");
            check(snapshot(settings.window, dir, @"settings-loading"), "snapshot: settings, Loading");
            for (NSButton *box in @[connect_box, prefetch_box, speculation_box]) {
                [box performClick:nil];
            }
            check(context.connect_early && context.link_prefetch && context.speculation_rules && context.back_cache,
                  "settings: each Loading switch turns on its own setting");
            for (NSButton *box in @[connect_box, prefetch_box, speculation_box]) {
                [box performClick:nil];
            }
            check(!context.connect_early && !context.link_prefetch && !context.speculation_rules, "settings: and off again");

            NSButton *redirect_box = [settings valueForKey:@"redirect_switch"], *forget = [settings valueForKey:@"redirect_forget"];
            check(redirect_box.state == NSControlStateValueOn && !forget.enabled, "settings: pages that leave by themselves are asked about, none remembered");
            context.redirect_sites = @{ @"a.example": @YES };
            check_spin(0.2);
            check(forget.enabled, "settings: a remembered site can be forgotten");
            [forget performClick:nil];
            check(context.redirect_sites.count == 0 && !forget.enabled, "settings: and is");
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[3]];
            check_spin(0.3);
            check(snapshot(settings.window, dir, @"settings-blocking"), "snapshot: settings, Content Blocking");

            NSView *autofill_tab = tabs[5];
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:autofill_tab];
            check_spin(0.3);
            check([settings.window.title isEqualToString:@"Autofill"] && settings.window.contentView.subviews.count == 2
                  && settings.window.frame.size.height > general_h,
                  "settings: choosing Autofill swaps the pane, retitles, and the window grows to fit");
            check(snapshot(settings.window, dir, @"settings-autofill"), "snapshot: settings, Autofill");
            /* A taller, wider window goes to the tables, shared equally,
             * and Autofill keeps that height when it is shown again. */
            NSTableView *addresses = [settings valueForKey:@"addresses_table"];
            NSTableView *cards     = [settings valueForKey:@"cards_table"];
            CGFloat table_h = NSHeight(addresses.enclosingScrollView.frame), table_w = NSWidth(addresses.enclosingScrollView.frame);
            NSRect taller = settings.window.frame;
            taller.size.height += 200;
            taller.size.width  += 100;
            taller.origin.y    -= 200;
            [settings.window setFrame:taller display:YES];
            [settings.window.contentView layoutSubtreeIfNeeded];
            [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEndLiveResizeNotification object:settings.window];
            check(fabs(NSHeight(addresses.enclosingScrollView.frame) - (table_h + 100)) < 1
                  && fabs(NSHeight(cards.enclosingScrollView.frame) - NSHeight(addresses.enclosingScrollView.frame)) < 1
                  && fabs(NSWidth(addresses.enclosingScrollView.frame) - (table_w + 100)) < 1,
                  "settings: a bigger window makes both Autofill tables taller, equally, and wider");
            CGFloat autofill_h = settings.window.frame.size.height;
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[0]];
            check_spin(0.3);
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:autofill_tab];
            check_spin(0.3);
            check(fabs(settings.window.frame.size.height - autofill_h) < 1, "settings: Autofill comes back at the height it was given");

            /* Websites: a site's remembered choice is listed under its
             * kind with a menu of the choices, Remove puts it back on the
             * default, and the default for other sites is a setting. */
            browser_store_site_set_permission(store, "meet.example", BROWSER_PERMISSION_CAMERA, SHARED_DB_SITE_ALLOW, NULL);
            browser_store_site_set_zoom(store, "zoom.example", 125, NULL);
            browser_store_touched();
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[6]];
            check_spin(0.3);
            id websites = [settings valueForKey:@"websites"];
            NSTableView *sites_table = [websites valueForKey:@"table"];
            NSPopUpButton *kind_popup = [websites valueForKey:@"kind_popup"];
            NSPopUpButton *default_popup = [websites valueForKey:@"default_popup"];
            NSPopUpButton *site_menu = sites_table.numberOfRows == 1 ? [sites_table viewAtColumn:1 row:0 makeIfNecessary:YES] : nil;
            check([settings.window.title isEqualToString:@"Websites"] && kind_popup.numberOfItems == 6
                  && sites_table.numberOfRows == 1 && [site_menu isKindOfClass:NSPopUpButton.class]
                  && [site_menu.titleOfSelectedItem isEqualToString:@"Allow"] && site_menu.numberOfItems == 3
                  && [default_popup.titleOfSelectedItem isEqualToString:@"Ask"] && default_popup.enabled,
                  "settings: Websites lists the camera site as Allow, other sites Ask");
            check(snapshot(settings.window, dir, @"settings-websites"), "snapshot: settings, Websites");
            [site_menu selectItemWithTitle:@"Deny"];
            [NSApp sendAction:site_menu.action to:site_menu.target from:site_menu];
            check(browser_store_permission(store, "meet.example", BROWSER_PERMISSION_CAMERA) == SHARED_DB_SITE_DENY,
                  "settings: a site's menu stores its choice");
            [kind_popup selectItemWithTitle:@"Page Zoom"];
            [NSApp sendAction:kind_popup.action to:kind_popup.target from:kind_popup];
            check(sites_table.numberOfRows == 1 && !default_popup.enabled, "settings: Page Zoom lists the zoomed site, no default to set");
            [sites_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
            NSButton *remove_site = [websites valueForKey:@"remove_button"];
            [NSApp sendAction:remove_site.action to:remove_site.target from:remove_site];
            check_spin(0.2);
            int zoom = 0;
            browser_store_site_zoom(store, "zoom.example", &zoom, NULL);
            check(zoom == 100 && sites_table.numberOfRows == 0, "settings: Remove puts the site's zoom back at 100%");
            [kind_popup selectItemWithTitle:@"Pop-up Windows"];
            [NSApp sendAction:kind_popup.action to:kind_popup.target from:kind_popup];
            check([default_popup.titleOfSelectedItem isEqualToString:@"Block"] && default_popup.numberOfItems == 2,
                  "settings: pop-ups are blocked by default, and are allowed or blocked, never asked");
            browser_store_site_set_permission(store, "meet.example", BROWSER_PERMISSION_CAMERA, SHARED_DB_SITE_DEFAULT, NULL);

            /* Cookies: every cookie of the default store, its value shown. */
            NSHTTPCookie *probe = [NSHTTPCookie cookieWithProperties:@{
                NSHTTPCookieDomain: @".cookie.example", NSHTTPCookiePath: @"/", NSHTTPCookieName: @"probe",
                NSHTTPCookieValue: @"value-123", NSHTTPCookieExpires: [NSDate dateWithTimeIntervalSinceNow:3600] }];
            __block BOOL cookie_set = NO;
            [WKWebsiteDataStore.defaultDataStore.httpCookieStore setCookie:probe completionHandler:^{ cookie_set = YES; }];
            check_wait(^bool { return cookie_set; }, 5);
            [NSApp sendAction:NSSelectorFromString(@"section_chosen:") to:settings from:tabs[7]];
            id cookies_pane = [settings valueForKey:@"cookies"];
            NSTableView *cookie_table = [cookies_pane valueForKey:@"table"];
            check_wait(^bool { return cookie_table.numberOfRows > 0; }, 5);
            NSInteger probe_row = -1;
            for (NSInteger r = 0; r < cookie_table.numberOfRows; r++) {
                NSTableCellView *name = [cookie_table viewAtColumn:1 row:r makeIfNecessary:YES];
                if ([name.textField.stringValue isEqualToString:@"probe"]) {
                    probe_row = r;
                }
            }
            NSTableCellView *value_cell = probe_row >= 0 ? [cookie_table viewAtColumn:2 row:probe_row makeIfNecessary:YES] : nil;
            NSTableCellView *site_cell  = probe_row >= 0 ? [cookie_table viewAtColumn:0 row:probe_row makeIfNecessary:YES] : nil;
            check([settings.window.title isEqualToString:@"Cookies"] && [value_cell.textField.stringValue isEqualToString:@"value-123"]
                  && [site_cell.textField.stringValue isEqualToString:@"cookie.example"],
                  "settings: Cookies lists the cookie's site, name and value");
            check(snapshot(settings.window, dir, @"settings-cookies"), "snapshot: settings, Cookies");
            [cookie_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)MAX(probe_row, 0)] byExtendingSelection:NO];
            NSButton *remove_cookie = [cookies_pane valueForKey:@"remove_button"];
            [NSApp sendAction:remove_cookie.action to:remove_cookie.target from:remove_cookie];
            __block BOOL gone = NO;
            check_wait(^bool {
                [WKWebsiteDataStore.defaultDataStore.httpCookieStore getAllCookies:^(NSArray<NSHTTPCookie *> *all) {
                    gone = [[all valueForKey:@"name"] indexOfObject:@"probe"] == NSNotFound;
                }];
                return gone;
            }, 5);
            check(gone, "settings: Remove deletes the cookie from the store");
            [settings.window close];
        }
        check_spin(0.5);
        check(weak_settings == nil, "release: settings is gone after close");

        /* ── The menu bar ── built as the app builds it: every command has a
         * place, and no shortcut is used twice. */
        browser_app_delegate *delegate = [[browser_app_delegate alloc] init];
        delegate.context = context;
        [delegate build_menu_bar];
        /* View ▸ Bookmarks Bar names what a click will do. */
        NSMenuItem *bar_item = shared_command_menu_item(@"toggle-bookmarks-bar", nil);
        [(id<NSUserInterfaceValidations>)delegate validateUserInterfaceItem:bar_item];
        check([bar_item.title isEqualToString:@"Hide Bookmarks Bar"], "view menu: offers to hide the bookmarks bar");
        context.bookmarks_bar_shown = NO;
        [(id<NSUserInterfaceValidations>)delegate validateUserInterfaceItem:bar_item];
        check([bar_item.title isEqualToString:@"Show Bookmarks Bar"], "view menu: offers to show it once hidden");
        context.bookmarks_bar_shown = YES;
        size_t n = 0;
        const shared_command_t *table = shared_commands_table(&n);
        BOOL all = YES;
        for (size_t i = 0; i < n; i++) {
            /* Fetch Missing Icons is the Library toolbar's button alone. */
            if ([table[i].ident isEqualToString:@"fetch-icons"]) {
                continue;
            }
            if (!menu_reaches(NSApp.mainMenu, table[i].ident)) {
                printf("     %s is not in the menu bar\n", table[i].ident.UTF8String);
                all = NO;
            }
        }
        check(all, "menu bar: every command has an item");
        NSMutableArray<NSString *> *shortcuts = [NSMutableArray array];
        collect_shortcuts(NSApp.mainMenu, shortcuts);
        NSCountedSet *counted = [NSCountedSet setWithArray:shortcuts];
        BOOL unique = YES;
        for (NSString *key in counted) {
            if ([counted countForObject:key] > 1) {
                printf("     shortcut %s used %lu times\n", key.UTF8String, (unsigned long)[counted countForObject:key]);
                unique = NO;
            }
        }
        check(unique, "menu bar: no shortcut used twice");

        browser_store_close(store);
    }
    return check_result();
}
