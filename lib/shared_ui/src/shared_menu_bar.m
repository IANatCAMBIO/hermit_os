/*
 * shared_menu_bar.m — an app that keeps its main window in the menu bar.
 */
#import "shared_menu_bar.h"

#import "shared_commands.h"
#import "shared_ui.h"

@implementation shared_menu_bar_window

/*
 * miniaturize: — Minimize, from the yellow button or the Window menu.
 *
 * Inputs:
 *   sender — the button or the item
 */
- (void)
miniaturize:(id)sender
{
    [self close];
}

@end

@implementation shared_menu_bar_item {
    NSWindow *(^_window)(void);
    NSStatusItem *_item;
    NSMenu *_menu;                  /* on a right or ⌃ click */
}

/*
 * init_with_window:commands: — see shared_menu_bar.h.
 */
- (instancetype)
init_with_window:(NSWindow *)window commands:(NSArray<NSString *> *)commands
{
    NSString *app_name = shared_ui_app_name();
    NSMenu *menu = [[NSMenu alloc] initWithTitle:app_name];

    shared_command_add_items(menu, commands);
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:[@"Quit " stringByAppendingString:app_name] action:@selector(terminate:)
             keyEquivalent:@"q"];
    return [self init_with_menu:menu window:^{ return window; }];
}

/*
 * init_with_menu:window: — see shared_menu_bar.h.
 */
- (instancetype)
init_with_menu:(NSMenu *)menu window:(NSWindow *(^)(void))window
{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    _window = [window copy];
    _menu = menu;
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.button.target = self;
    _item.button.action = @selector(clicked:);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];

    [center addObserver:self selector:@selector(windows_changed:) name:NSWindowDidBecomeKeyNotification object:nil];
    [center addObserver:self selector:@selector(windows_changed:) name:NSWindowWillCloseNotification object:nil];
    return self;
}

/*
 * dealloc — take the item out of the menu bar.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSStatusBar.systemStatusBar removeStatusItem:_item];
}

/*
 * button — see shared_menu_bar.h.
 */
- (NSStatusBarButton *)
button
{
    return _item.button;
}

/*
 * visible, setVisible: — see shared_menu_bar.h.
 */
- (BOOL)
visible
{
    return _item.visible;
}

- (void)
setVisible:(BOOL)visible
{
    _item.visible = visible;
}

/*
 * show_window — see shared_menu_bar.h.  An app without a Dock icon has no menu
 * bar, so it gets that first.
 */
- (void)
show_window
{
    NSWindow *window = _window();

    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [window makeKeyAndOrderFront:nil];
    [NSApp activate];
    /* macOS may turn the activation down, leaving the window behind. */
    [window orderFrontRegardless];
}

/*
 * clicked: — the item: a right or ⌃ click opens the menu; any other hides
 * the window if it is on screen in this Space, and shows it if not.
 *
 * Inputs:
 *   sender — the item's button
 */
- (void)
clicked:(id)sender
{
    NSEvent *event = NSApp.currentEvent;
    NSWindow *window;

    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl) != 0) {
        /* An item with a menu opens it on every click: lend it for this one. */
        _item.menu = _menu;
        [_item.button performClick:nil];
        _item.menu = nil;
        return;
    }
    window = _window();
    if (window.visible && window.onActiveSpace && !NSApp.hidden) {
        [window close];
    } else {
        [self show_window];
    }
}

/*
 * windows_changed: — a window came forward or is closing: be in the Dock
 * while one is open.  Settled a moment later, as a window that is closing is
 * still visible when it says so.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
windows_changed:(NSNotification *)note
{
    dispatch_async(dispatch_get_main_queue(), ^{
        NSApplicationActivationPolicy policy = NSApplicationActivationPolicyAccessory;

        for (NSWindow *window in NSApp.windows) {
            if (window.visible && window.canBecomeMainWindow && (window.styleMask & NSWindowStyleMaskTitled) != 0) {
                policy = NSApplicationActivationPolicyRegular;
            }
        }
        if (NSApp.activationPolicy != policy) {
            NSApp.activationPolicy = policy;
        }
    });
}

@end
