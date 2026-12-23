/*
 * shared_menus.m — see shared_menus.h.
 */

#import "shared_menus.h"

static const NSEventModifierFlags cmd = NSEventModifierFlagCommand;

/* shared_menu_item — documented in shared_menus.h.                          */
NSMenuItem *
shared_menu_item(NSString *title, SEL action, NSString *key, NSEventModifierFlags mods)
{
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = mods;
    return item;
}

/* shared_menu_add — documented in shared_menus.h.                           */
NSMenu *
shared_menu_add(NSMenu *parent, NSString *title)
{
    NSMenuItem *holder = [parent addItemWithTitle:title action:NULL keyEquivalent:@""];
    holder.submenu     = [[NSMenu alloc] initWithTitle:title];
    return holder.submenu;
}

/* shared_menu_add_app_items — documented in shared_menus.h.                 */
void
shared_menu_add_app_items(NSMenu *menu, NSString *app_name)
{
    NSApp.servicesMenu = shared_menu_add(menu, @"Services");
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_menu_item([@"Hide " stringByAppendingString:app_name], @selector(hide:), @"h", cmd)];
    [menu addItem:shared_menu_item(@"Hide Others", @selector(hideOtherApplications:), @"h",
                                   cmd | NSEventModifierFlagOption)];
    [menu addItem:shared_menu_item(@"Show All", @selector(unhideAllApplications:), @"", 0)];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_menu_item([@"Quit " stringByAppendingString:app_name], @selector(terminate:), @"q", cmd)];
}

/* shared_menu_add_edit_items — documented in shared_menus.h.                */
void
shared_menu_add_edit_items(NSMenu *menu)
{
    [menu addItem:shared_menu_item(@"Undo", @selector(undo:), @"z", cmd)];
    [menu addItem:shared_menu_item(@"Redo", @selector(redo:), @"z", cmd | NSEventModifierFlagShift)];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_menu_item(@"Cut", @selector(cut:), @"x", cmd)];
    [menu addItem:shared_menu_item(@"Copy", @selector(copy:), @"c", cmd)];
    [menu addItem:shared_menu_item(@"Paste", @selector(paste:), @"v", cmd)];
    [menu addItem:shared_menu_item(@"Delete", @selector(delete:), @"", 0)];
    [menu addItem:shared_menu_item(@"Select All", @selector(selectAll:), @"a", cmd)];
}

/* shared_menu_add_full_screen — documented in shared_menus.h.               */
void
shared_menu_add_full_screen(NSMenu *menu)
{
    [menu addItem:shared_menu_item(@"Enter Full Screen", @selector(toggleFullScreen:), @"f",
                                   cmd | NSEventModifierFlagControl)];
}

/* shared_menu_add_window_menu — documented in shared_menus.h.               */
void
shared_menu_add_window_menu(NSMenu *bar, NSArray<NSMenuItem *> *items)
{
    NSMenu *menu = shared_menu_add(bar, @"Window");
    [menu addItem:shared_menu_item(@"Minimize", @selector(performMiniaturize:), @"m", cmd)];
    [menu addItem:shared_menu_item(@"Zoom", @selector(performZoom:), @"", 0)];
    [menu addItem:NSMenuItem.separatorItem];
    for (NSMenuItem *item in items) [menu addItem:item];
    if (items.count > 0) [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_menu_item(@"Bring All to Front", @selector(arrangeInFront:), @"", 0)];
    NSApp.windowsMenu = menu;
}
