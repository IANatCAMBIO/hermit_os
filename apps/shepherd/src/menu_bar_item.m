/*
 * menu_bar_item.m — Shepherd in the menu bar.
 */
#import "menu_bar_item.h"

#import "app_prefs.h"
#import "day_tokens.h"
#import "list_pane.h"
#import "shared_commands.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

/* What the menu bar says of the running sessions, and in words. */
typedef struct {
    NSString * __unsafe_unretained sign;
    NSString * __unsafe_unretained tip;
} instance_sign;

/* By state, the one that matters most first, as instance_state has them.
 * The last is also for when nothing runs. */
static const instance_sign signs[] = {
    [instance_state_waiting] = { @"⚠️", @"A session is waiting for you" },
    [instance_state_busy]    = { @"🟢", @"Claude Code is working" },
    [instance_state_idle]    = { @"🔴", @"No session is working" },
};

@implementation menu_bar_item {
    NSWindow *_window;
    NSStatusItem *_item;
    NSMenu *_menu;                  /* on a right or ⌃ click                      */
    NSTimer *_timer;                /* counts the tokens; nil while the icon shows */
    dispatch_queue_t _counter;      /* serial: _tokens is on it                   */
    day_tokens *_tokens;
    BOOL _counting;
    NSString *_tokens_text;         /* nil while the icon shows                   */
    NSString *_tokens_tip;          /* the exact number; nil before it is known   */
    const instance_sign *_sign;     /* NULL before the instances have been read   */
}

/*
 * init_with_window: — see menu_bar_item.h.
 */
- (instancetype)
init_with_window:(NSWindow *)window
{
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSStatusBarButton *button;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    _window = window;
    _tokens = [[day_tokens alloc] init];
    _counter = dispatch_queue_create("io.camb.hermit.shepherd.tokens",
                                     dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                             QOS_CLASS_UTILITY, 0));
    _menu = [[NSMenu alloc] initWithTitle:@SHEPHERD_APP_NAME];
    shared_command_add_items(_menu, @[ @"show-window", @"settings", shared_command_rule, @"about",
                                       shared_command_rule ]);
    [_menu addItemWithTitle:@"Quit " @SHEPHERD_APP_NAME action:@selector(terminate:) keyEquivalent:@"q"];

    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    button = _item.button;
    button.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont menuBarFontOfSize:0].pointSize
                                                   weight:NSFontWeightRegular];
    button.imagePosition = NSImageTrailing;
    button.target = self;
    button.action = @selector(clicked:);
    [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    [self show_choice];

    [center addObserver:self selector:@selector(show_choice) name:menu_bar_changed object:nil];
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
    [_timer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSStatusBar.systemStatusBar removeStatusItem:_item];
}

/* ── What it shows ──────────────────────────────────────────────────────── */

/*
 * show_choice — do as Settings says: count the tokens now and then, or show
 * the icon.
 */
- (void)
show_choice
{
    __weak menu_bar_item *weak_self = self;

    [_timer invalidate];
    _timer = nil;
    _tokens_text = nil;
    _tokens_tip = nil;
    if (!app_prefs_menu_bar_icon()) {
        _tokens_text = @"…";
        _timer = [NSTimer timerWithTimeInterval:look_tokens_s repeats:YES block:^(NSTimer *timer) {
            [weak_self count];
        }];
        _timer.tolerance = look_tokens_s / 5;
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
        [self count];
    }
    [self show];
}

/*
 * show — put it all in the menu bar: the sign, then the tokens or the icon.
 */
- (void)
show
{
    NSMutableArray<NSString *> *title = [NSMutableArray array], *tip = [NSMutableArray array];

    if (_sign != NULL) {
        [title addObject:_sign->sign];
        [tip addObject:_sign->tip];
    }
    if (_tokens_text != nil) {
        [title addObject:_tokens_text];
    }
    if (_tokens_tip != nil) {
        [tip addObject:_tokens_tip];
    }
    _item.button.image = _timer == nil ? shared_ui_app_icon(@"app_icon.icns", look_menu_bar_icon) : nil;
    _item.button.title = [title componentsJoinedByString:@" "];
    _item.button.toolTip = [tip componentsJoinedByString:@"\n"];
}

/*
 * show_instances: — see menu_bar_item.h.  One that waits for the user counts
 * for more than one that is busy.
 */
- (void)
show_instances:(NSArray<instance_record *> *)instances
{
    const instance_sign *sign = &signs[instance_state_idle];

    for (instance_record *instance in instances) {
        if (&signs[instance.state] < sign) {
            sign = &signs[instance.state];
        }
    }
    if (sign != _sign) {
        _sign = sign;
        [self show];
    }
}

/*
 * count — count today's tokens and show them, unless that is being done.
 */
- (void)
count
{
    if (_counting) {
        return;
    }
    _counting = YES;
    dispatch_async(_counter, ^{
        int64_t tokens = [self->_tokens count_on:NSDate.date];

        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *exact = [NSNumberFormatter localizedStringFromNumber:@(tokens)
                                                               numberStyle:NSNumberFormatterDecimalStyle];

            self->_counting = NO;
            if (self->_timer == nil) {
                return;             /* the icon was chosen meanwhile */
            }
            self->_tokens_text = list_token_text(tokens);
            self->_tokens_tip = [NSString stringWithFormat:@"Claude Code has used %@ tokens today", exact];
            [self show];
        });
    });
}

/* ── The window ─────────────────────────────────────────────────────────── */

/*
 * show_window — see menu_bar_item.h.  An app without a Dock icon has no menu
 * bar, so it gets that first.
 */
- (void)
show_window
{
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
    /* macOS may turn the activation down, leaving the window behind. */
    [_window orderFrontRegardless];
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

    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl) != 0) {
        /* An item with a menu opens it on every click: lend it for this one. */
        _item.menu = _menu;
        [_item.button performClick:nil];
        _item.menu = nil;
    } else if (_window.visible && _window.onActiveSpace && !NSApp.hidden) {
        [_window close];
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
