/*
 * vault_main_menu — Vault's menu bar, built in code. It is MacPass's
 * MainMenu interface file item for item, less Check for Updates (Vault has
 * no updater); titles come from the MainMenu translation table.
 */

#import "vault_main_menu.h"
#import "vault_ui.h"
#import "MPAppDelegate.h"

#define MENU_STRING(key, english) VAULT_UI_STRING(@"MainMenu", key, english)

static const NSEventModifierFlags cmd = NSEventModifierFlagCommand;
static const NSEventModifierFlags cmd_option = NSEventModifierFlagCommand | NSEventModifierFlagOption;
static const NSEventModifierFlags cmd_shift = NSEventModifierFlagCommand | NSEventModifierFlagShift;

/*
 * vault_recent_menu — fills File ▸ Open Recent from the document
 * controller's recent documents each time it opens. AppKit fills that menu
 * only for a menu bar loaded from an interface file, so a menu bar built in
 * code does it itself.
 */
@interface vault_recent_menu : NSObject <NSMenuDelegate>
@end

@implementation vault_recent_menu

/*
 * menuNeedsUpdate: — rebuild the menu: one item per recent document, most
 * recent first, each opening its document, then Clear Menu.
 *
 * Inputs:
 *   menu — the Open Recent menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    [menu removeAllItems];
    NSArray<NSURL *> *urls = NSDocumentController.sharedDocumentController.recentDocumentURLs;
    for (NSURL *url in urls) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:url.lastPathComponent
                                                      action:@selector(open_recent:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = url;
        item.image = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        item.image.size = NSMakeSize(16, 16);
        [menu addItem:item];
    }
    if (urls.count > 0) {
        [menu addItem:NSMenuItem.separatorItem];
    }
    [menu addItemWithTitle:MENU_STRING(@"126.title", @"Clear Menu")
                    action:@selector(clearRecentDocuments:)
             keyEquivalent:@""];
}

/*
 * open_recent: — open the recent document a menu item stands for.
 *
 * Inputs:
 *   sender — the menu item; its representedObject is the document's URL
 */
- (void)
open_recent:(NSMenuItem *)sender
{
    [NSDocumentController.sharedDocumentController
        openDocumentWithContentsOfURL:sender.representedObject
                              display:YES
                    completionHandler:^(NSDocument *document, BOOL was_open, NSError *error) {
                        if (error != nil) {
                            [NSApp presentError:error];
                        }
                    }];
}

@end

/*
 * item — a menu item.
 *
 * Inputs:
 *   title  — its title
 *   action — its action; NULL for an item that holds a submenu
 *   key    — its key equivalent, @"" for none
 *   mods   — the key equivalent's modifiers
 *   target — its target; nil sends the action up the responder chain
 *
 * Output: the item.
 */
static NSMenuItem *
item(NSString *title, SEL action, NSString *key, NSEventModifierFlags mods, id target)
{
    NSMenuItem *menu_item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
    menu_item.keyEquivalentModifierMask = mods;
    menu_item.target = target;
    return menu_item;
}

/*
 * submenu — add a menu to a menu, as the submenu of a new item.
 *
 * Inputs:
 *   parent — the menu to add it to
 *   title  — the submenu's (and its item's) title
 *
 * Output: the new, empty submenu.
 */
static NSMenu *
submenu(NSMenu *parent, NSString *title)
{
    NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    holder.submenu = menu;
    [parent addItem:holder];
    return menu;
}

void
vault_install_main_menu(MPAppDelegate *delegate)
{
    static vault_recent_menu *recent_delegate;
    NSString *app_name = NSRunningApplication.currentApplication.localizedName;
    NSMenu *bar = [[NSMenu alloc] initWithTitle:@"AMainMenu"];

    /* App menu. The MainMenu table's titles here name MacPass, so these
     * are built from the app's name instead. */
    NSMenu *app_menu = submenu(bar, app_name);
    [app_menu addItem:item([NSString stringWithFormat:@"About %@", app_name],
                           @selector(orderFrontStandardAboutPanel:), @"", 0, NSApp)];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:item(MENU_STRING(@"129.title", @"Preferences…"),
                           @selector(showPreferences:), @",", cmd, delegate)];
    [app_menu addItem:NSMenuItem.separatorItem];
    NSMenu *services = submenu(app_menu, MENU_STRING(@"131.title", @"Services"));
    NSApp.servicesMenu = services;
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:item([NSString stringWithFormat:@"Hide %@", app_name],
                           @selector(hide:), @"h", cmd, nil)];
    [app_menu addItem:item(MENU_STRING(@"145.title", @"Hide Others"),
                           @selector(hideOtherApplications:), @"h", cmd_option, nil)];
    [app_menu addItem:item(MENU_STRING(@"150.title", @"Show All"),
                           @selector(unhideAllApplications:), @"", 0, nil)];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItem:item([NSString stringWithFormat:@"Quit %@", app_name],
                           @selector(terminate:), @"q", cmd, NSApp)];

    /* File menu. */
    NSMenu *file_menu = submenu(bar, MENU_STRING(@"81.title", @"File"));
    delegate.fileNewMenuItem = item(MENU_STRING(@"82.title", @"New Database"),
                                    @selector(newDocument:), @"n", cmd_option, nil);
    [file_menu addItem:delegate.fileNewMenuItem];
    [file_menu addItem:item(MENU_STRING(@"72.title", @"Open…"), @selector(openDocument:), @"o", cmd, nil)];
    NSMenu *recent = submenu(file_menu, MENU_STRING(@"125.title", @"Open Recent"));
    recent_delegate = [[vault_recent_menu alloc] init];
    recent.delegate = recent_delegate;
    [file_menu addItem:NSMenuItem.separatorItem];
    delegate.fixAutotypeMenuItem = item(MENU_STRING(@"nx7-Vf-LiD.title", @"Fix Autotype…"),
                                        @selector(fixAutotype:), @"", 0, nil);
    delegate.fixAutotypeMenuItem.hidden = YES;
    [file_menu addItem:delegate.fixAutotypeMenuItem];
    [file_menu addItem:item(MENU_STRING(@"aVO-9F-Lwc.title", @"Quicklook"),
                            @selector(toggleQuicklookPreview:), @"y", cmd, nil)];
    [file_menu addItem:item(MENU_STRING(@"1261.title", @"Lock"), @selector(lock:), @"l", cmd, nil)];
    [file_menu addItem:item(MENU_STRING(@"73.title", @"Close"), @selector(performClose:), @"w", cmd, nil)];
    delegate.saveMenuItem = item(MENU_STRING(@"75.title", @"Save…"), @selector(saveDocument:), @"s", cmd, nil);
    [file_menu addItem:delegate.saveMenuItem];
    [file_menu addItem:item(MENU_STRING(@"1243.title", @"Save As…"),
                            @selector(saveDocumentAs:), @"S", cmd, nil)];
    NSMenuItem *save_copy = item(MENU_STRING(@"i24-Gn-j9c.title", @"Save a Copy…"),
                                 @selector(saveDocumentTo:), @"s", cmd_option, nil);
    save_copy.alternate = YES;
    [file_menu addItem:save_copy];
    [file_menu addItem:item(MENU_STRING(@"112.title", @"Revert to Saved"),
                            @selector(revertDocumentToSaved:), @"", 0, nil)];
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:item(MENU_STRING(@"zvE-0h-UxI.title", @"Merge With…"),
                            @selector(mergeWithOther:), @"", 0, nil)];
    delegate.importMenu = submenu(file_menu, MENU_STRING(@"4q9-u1-pcm.title", @"Import From"));
    [delegate.importMenu addItem:item(MENU_STRING(@"rW0-r1-QYL.title", @"XML…"),
                                      @selector(importFromXML:), @"", 0, nil)];
    delegate.importMenu.delegate = delegate;
    delegate.exportMenu = submenu(file_menu, MENU_STRING(@"p8h-Fg-h1O.title", @"Export To"));
    [delegate.exportMenu addItem:item(MENU_STRING(@"1259.title", @"XML…"),
                                      @selector(exportAsXML:), @"", 0, nil)];
    delegate.exportMenu.delegate = delegate;
    [file_menu addItem:NSMenuItem.separatorItem];
    [file_menu addItem:item(MENU_STRING(@"1231.title", @"Database Settings…"),
                            @selector(showDatabaseSettings:), @"", 0, nil)];
    [file_menu addItem:item(MENU_STRING(@"1203.title", @"Change Master Password…"),
                            @selector(editPassword:), @"", 0, nil)];

    /* Edit menu: AppKit's own selectors, sent up the responder chain, so
     * they work in every text field. Delete's key is Backspace (0x08). */
    NSMenu *edit_menu = submenu(bar, MENU_STRING(@"205.title", @"Edit"));
    [edit_menu addItem:item(MENU_STRING(@"207.title", @"Undo"), @selector(undo:), @"z", cmd, nil)];
    [edit_menu addItem:item(MENU_STRING(@"215.title", @"Redo"), @selector(redo:), @"Z", cmd_shift, nil)];
    [edit_menu addItem:NSMenuItem.separatorItem];
    [edit_menu addItem:item(MENU_STRING(@"199.title", @"Cut"), @selector(cut:), @"x", cmd, nil)];
    [edit_menu addItem:item(MENU_STRING(@"197.title", @"Copy"), @selector(copy:), @"c", cmd, nil)];
    [edit_menu addItem:item(MENU_STRING(@"203.title", @"Paste"), @selector(paste:), @"v", cmd, nil)];
    [edit_menu addItem:item(MENU_STRING(@"202.title", @"Delete"), @selector(delete:), @"\b", cmd, nil)];
    [edit_menu addItem:item(MENU_STRING(@"198.title", @"Select All"), @selector(selectAll:), @"a", cmd, nil)];
    [edit_menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *find = item(MENU_STRING(@"209.title", @"Find…"), @selector(performCustomSearch:), @"f", cmd, nil);
    find.tag = 1;
    [edit_menu addItem:find];

    /* Item menu: the delegate fills it in -menu_bar_installed. */
    delegate.itemMenu = submenu(bar, MENU_STRING(@"Ttt-tR-emo.title", @"Item"));

    /* View menu. */
    NSMenu *view_menu = submenu(bar, MENU_STRING(@"296.title", @"View"));
    [view_menu addItem:item(MENU_STRING(@"1181.title", @"Toggle Inspector"),
                            @selector(toggleInspector:), @"i", cmd, nil)];
    [view_menu addItem:NSMenuItem.separatorItem];
    [view_menu addItem:item(MENU_STRING(@"HxM-dV-LIH.title", @"Focus Groups"),
                            @selector(focusGroups:), @"g", cmd_option, nil)];
    [view_menu addItem:item(MENU_STRING(@"2VP-vB-IeX.title", @"Focus Entries"),
                            @selector(focusEntries:), @"e", cmd_option, nil)];
    [view_menu addItem:item(MENU_STRING(@"Zje-Me-5c8.title", @"Focus Inspector"),
                            @selector(focusInspector:), @"i", cmd_option, nil)];
    [view_menu addItem:NSMenuItem.separatorItem];
    [view_menu addItem:item(MENU_STRING(@"297.title", @"Show Toolbar"),
                            @selector(toggleToolbarShown:), @"t", cmd_option, nil)];

    /* Window menu. */
    NSMenu *window_menu = submenu(bar, MENU_STRING(@"24.title", @"Window"));
    [window_menu addItem:item(MENU_STRING(@"23.title", @"Minimize"),
                              @selector(performMiniaturize:), @"m", cmd, nil)];
    [window_menu addItem:item(MENU_STRING(@"239.title", @"Zoom"), @selector(performZoom:), @"", 0, nil)];
    [window_menu addItem:NSMenuItem.separatorItem];
    [window_menu addItem:item(MENU_STRING(@"1200.title", @"Password Generator"),
                              @selector(showPasswordCreator:), @"p", cmd_option, delegate)];
    [window_menu addItem:item(MENU_STRING(@"zWx-Re-iuJ.title", @"Autotype Doctor"),
                              @selector(showAutotypeDoctor:), @"", 0, delegate)];
    [window_menu addItem:NSMenuItem.separatorItem];
    [window_menu addItem:item(MENU_STRING(@"5.title", @"Bring All to Front"),
                              @selector(arrangeInFront:), @"", 0, nil)];
    NSApp.windowsMenu = window_menu;

    /* Help menu. */
    NSMenu *help_menu = submenu(bar, MENU_STRING(@"491.title", @"Help"));
    [help_menu addItem:item([NSString stringWithFormat:@"%@ Help", app_name],
                            @selector(showHelp:), @"?", cmd, delegate)];
    NSApp.helpMenu = help_menu;

    NSApp.mainMenu = bar;
    [delegate menu_bar_installed];
}
