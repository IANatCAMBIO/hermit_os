/*
 * vault_menu_bar.m — Vault in the menu bar (see vault_menu_bar.h)
 */

#import "vault_menu_bar.h"

#import "MPAppDelegate.h"
#import "MPDocument.h"
#import "MPSettingsHelper.h"
#import "NSApplication+MPAdditions.h"
#import "shared_ui.h"
#import "vault_ui.h"

#define MENU_BAR_STRING(key, english) VAULT_UI_STRING(@"MenuBarItem", key, english)

/* The chest's size in the menu bar, in points. Its image has no margin
 * (the app icon's would shrink it) and is squat, so it is drawn a little
 * larger than the 18 points hermit_db's tall lantern uses, to look as big
 * beside it; the item itself is 22 points. */
static const CGFloat item_icon_size = 20.0;

@interface vault_menu_bar ()
@property (nonatomic, strong, nullable) NSStatusItem *status_item;
@property (nonatomic, strong) NSMenu *item_menu;                     /* on a right or ⌃ click */
@property (nonatomic, strong) NSHashTable<NSWindow *> *hidden_windows; /* hidden into the menu bar */
@property (nonatomic, weak, nullable) NSWindow *last_hidden;         /* comes back in front */
@property (nonatomic, assign) BOOL enabled;                          /* the setting, as applied */
@end

/*
 * is_open_window — whether a window counts as Vault being open: a
 * document-style window (titled, can be main: a database, the welcome
 * window, Settings, the password generator; not a panel) that is on
 * screen or in the Dock.
 *
 * Inputs:
 *   window — the window
 *
 * Output: YES when it keeps Vault in the Dock.
 */
static BOOL
is_open_window(NSWindow *window)
{
    return (window.visible || window.miniaturized) && window.canBecomeMainWindow &&
           (window.styleMask & NSWindowStyleMaskTitled);
}

@implementation vault_menu_bar

/*
 * init — a menu bar item not yet started (see start).
 *
 * Output: the object.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _hidden_windows = [NSHashTable weakObjectsHashTable];
    }
    return self;
}

/*
 * dealloc — stop watching the defaults and the windows.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)
start
{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(settings_changed:)
                   name:NSUserDefaultsDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(window_changed:)
                   name:NSWindowDidBecomeKeyNotification object:nil];
    [center addObserver:self selector:@selector(window_changed:)
                   name:NSWindowWillCloseNotification object:nil];
    [self apply_setting];
}

/*
 * settings_changed: — the defaults changed, perhaps the menu bar setting:
 * apply it.
 *
 * Inputs:
 *   note — NSUserDefaultsDidChangeNotification (unused)
 */
- (void)
settings_changed:(NSNotification *)note
{
    [self apply_setting];
}

/*
 * apply_setting — make the menu bar item, the Minimize buttons and the
 * Dock follow the setting. Turning it off brings hidden windows back, as
 * there is no chest left to click for them.
 */
- (void)
apply_setting
{
    BOOL on = [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyShowInMenuBar];
    if (on == self.enabled && on == (self.status_item != nil)) {
        return;
    }
    self.enabled = on;
    if (on) {
        [self build_status_item];
    } else {
        [NSStatusBar.systemStatusBar removeStatusItem:self.status_item];
        self.status_item = nil;
        [self show_hidden_windows];
    }
    for (NSWindow *window in NSApp.windows) {
        [self adopt_window:window];
    }
    [self update_activation_policy];
}

/*
 * build_status_item — the chest in the menu bar, and its menu: a left
 * click shows or hides Vault's windows, a right or ⌃ click opens the
 * menu. About goes to the app delegate, as the app menu's does; the
 * other items are this object's.
 */
- (void)
build_status_item
{
    self.status_item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSStatusBarButton *button = self.status_item.button;
    button.image = shared_ui_app_icon(@"menu_bar_icon.png", item_icon_size);
    button.target = self;
    button.action = @selector(item_clicked:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    button.toolTip = NSRunningApplication.currentApplication.localizedName;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:button.toolTip];
    [menu addItemWithTitle:MENU_BAR_STRING(@"show", @"Show Vault") action:@selector(show_vault:) keyEquivalent:@""];
    [menu addItemWithTitle:MENU_BAR_STRING(@"lock_all", @"Lock All Databases") action:@selector(lock_all:) keyEquivalent:@""];
    [menu addItemWithTitle:VAULT_UI_STRING(@"MainMenu", @"1200.title", @"Password Generator")
                    action:@selector(show_password_generator:) keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:VAULT_UI_STRING(@"MainMenu", @"129.title", @"Settings…")
                    action:@selector(show_settings:) keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:[NSString stringWithFormat:@"About %@", button.toolTip]
                    action:@selector(show_about:) keyEquivalent:@""].target = NSApp.mp_delegate;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:[NSString stringWithFormat:@"Quit %@", button.toolTip]
                    action:@selector(terminate:) keyEquivalent:@""];
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action != NULL && item.target == nil && item.action != @selector(terminate:)) {
            item.target = self;
        }
    }
    self.item_menu = menu;
}

/*
 * adopt_window: — point a window's Minimize button at minimize_window:
 * while the setting is on, and back at the window's own miniaturize:
 * when it is off.
 *
 * Inputs:
 *   window — the window; one without a Minimize button is left alone
 */
- (void)
adopt_window:(NSWindow *)window
{
    NSButton *button = [window standardWindowButton:NSWindowMiniaturizeButton];
    if (button == nil) {
        return;
    }
    if (self.enabled) {
        button.target = self;
        button.action = @selector(minimize_window:);
    } else if (button.target == self) {
        button.target = window;
        button.action = @selector(miniaturize:);
    }
}

/*
 * window_changed: — a window became key or is closing. A window that
 * became key is on screen (no longer hidden) and may be new, so its
 * Minimize button is adopted. Whether Vault belongs in the Dock is decided
 * once the change has settled: a closing window is still visible while
 * its will-close notification is posted.
 *
 * Inputs:
 *   note — the window notification; its object is the window
 */
- (void)
window_changed:(NSNotification *)note
{
    NSWindow *window = note.object;
    if ([note.name isEqualToString:NSWindowDidBecomeKeyNotification]) {
        [self.hidden_windows removeObject:window];
        [self adopt_window:window];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [self update_activation_policy];
    });
}

/*
 * update_activation_policy — with the setting on, Vault is an accessory
 * app (no Dock icon, not in ⌘Tab) while it has no open window, and a
 * regular one with a Dock icon and its menu bar while it has; off, it is
 * always regular. Becoming regular can leave another app in front, so
 * Vault activates at that moment.
 */
- (void)
update_activation_policy
{
    BOOL open = !self.enabled;
    for (NSWindow *window in NSApp.windows) {
        if (open) {
            break;
        }
        open = is_open_window(window);
    }
    NSApplicationActivationPolicy want = open ? NSApplicationActivationPolicyRegular
                                              : NSApplicationActivationPolicyAccessory;
    if (NSApp.activationPolicy == want) {
        return;
    }
    [NSApp setActivationPolicy:want];
    if (open && self.enabled) {
        [NSApp activate];
    }
}

/*
 * target_window_for: — the window a Minimize is about.
 *
 * Inputs:
 *   sender — a window's Minimize button, or a menu item
 *
 * Output: the button's window, else the main window, else the key
 *         window; nil when there is none.
 */
- (nullable NSWindow *)
target_window_for:(nullable id)sender
{
    if ([sender isKindOfClass:NSButton.class]) {
        return ((NSButton *)sender).window;
    }
    return NSApp.mainWindow ?: NSApp.keyWindow;
}

- (void)
minimize_window:(nullable id)sender
{
    NSWindow *window = [self target_window_for:sender];
    if (window == nil) {
        NSBeep();
        return;
    }
    if (!self.enabled) {
        [window performMiniaturize:sender];
        return;
    }
    if (window.attachedSheet != nil) {
        NSBeep();
        return;
    }
    [self hide_window:window];
    [self update_activation_policy];
}

- (BOOL)
hide_closing_window:(NSWindow *)window
{
    MPDocument *document = window.windowController.document;
    if (!self.enabled || ![NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeyKeepUnlockedOnClose] ||
        document.encrypted || document.fileURL == nil || window.attachedSheet != nil) {
        return NO;
    }
    [self hide_window:window];
    [self update_activation_policy];
    return YES;
}

/*
 * hide_window: — take a window off screen into the menu bar, to come
 * back with show_hidden_windows.
 *
 * Inputs:
 *   window — the window
 */
- (void)
hide_window:(NSWindow *)window
{
    [self.hidden_windows addObject:window];
    self.last_hidden = window;
    [window orderOut:nil];
}

- (void)
show_hidden_windows
{
    NSWindow *front = self.last_hidden;
    for (NSWindow *window in self.hidden_windows.allObjects) {
        if (window != front) {
            [window orderFront:nil];
        }
    }
    [front makeKeyAndOrderFront:nil];
    [self.hidden_windows removeAllObjects];
    self.last_hidden = nil;
}

- (void)
show_vault:(nullable id)sender
{
    [NSApp unhide:sender];
    [self show_hidden_windows];
    [self update_activation_policy];
    [NSApp activate];
    /* macOS may turn the activation down, which would leave the windows
     * behind another app's: raise each one regardless, back to front so
     * they keep their order.                                            */
    BOOL has_open = NO;
    for (NSWindow *window in NSApp.orderedWindows.reverseObjectEnumerator) {
        if (window.visible && is_open_window(window)) {
            [window orderFrontRegardless];
            has_open = YES;
        }
    }
    for (NSWindow *window in NSApp.windows) {
        if (!has_open && window.miniaturized) {
            [window deminiaturize:sender];
            has_open = YES;
        }
    }
    if (!has_open) {
        [NSApp.mp_delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:NO];
    }
}

/*
 * item_clicked: — the chest: a right or ⌃ click opens its menu. A left
 * click hides Vault's open windows into the menu bar when any is on
 * screen in this Space, whether or not Vault is the app in front, and
 * otherwise brings Vault to the front.
 *
 * Inputs:
 *   sender — the item's button
 */
- (void)
item_clicked:(id)sender
{
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        /* The item shows its menu itself when it has one: lend it the
         * menu for this click, so a plain click still reaches here.       */
        self.status_item.menu = self.item_menu;
        [self.status_item.button performClick:nil];
        self.status_item.menu = nil;
        return;
    }
    NSMutableArray<NSWindow *> *on_screen = [NSMutableArray array];
    BOOL showing = NO;
    for (NSWindow *window in NSApp.orderedWindows) {
        if (window.visible && is_open_window(window) && window.attachedSheet == nil) {
            [on_screen addObject:window];
            showing = showing || window.onActiveSpace;
        }
    }
    if (NSApp.hidden || !showing) {
        [self show_vault:sender];
        return;
    }
    /* orderedWindows is front to back: hide back to front, so the front
     * one is the last hidden and comes back in front.                    */
    for (NSWindow *window in on_screen.reverseObjectEnumerator) {
        [self hide_window:window];
    }
    [self update_activation_policy];
}

/*
 * lock_all: — the menu's Lock All Databases.
 *
 * Inputs:
 *   sender — the item (unused)
 */
- (void)
lock_all:(id)sender
{
    [NSApp.mp_delegate lockAllDocuments];
}

/*
 * show_password_generator: — the menu's Password Generator: Vault comes
 * forward with the generator's window.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
show_password_generator:(id)sender
{
    [NSApp activate];
    [NSApp.mp_delegate showPasswordCreator:sender];
}

/*
 * show_settings: — the menu's Settings: Vault comes forward with its
 * Settings window.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
show_settings:(id)sender
{
    [NSApp activate];
    [NSApp.mp_delegate showPreferences:sender];
}

/*
 * validateMenuItem: — Minimize is on while there is a window to minimize
 * (one with a Minimize button and, with the setting on, no sheet open).
 *
 * Inputs:
 *   item — the item
 *
 * Output: whether the item is enabled.
 */
- (BOOL)
validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(minimize_window:)) {
        NSWindow *window = [self target_window_for:item];
        return (window.styleMask & NSWindowStyleMaskMiniaturizable) &&
               !(self.enabled && window.attachedSheet != nil);
    }
    return YES;
}

@end
