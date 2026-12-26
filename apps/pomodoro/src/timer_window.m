/*
 * timer_window.m — see timer_window.h.
 */
#import "timer_window.h"

#import "tomato_view.h"
#import "shared_commands.h"
#import "shared_ui.h"

static const CGFloat tomato_w = 100.0, tomato_h = 98.0;
static const CGFloat time_font = 64.0, start_font = 16.0;
static const CGFloat start_w = 160.0, start_h = 34.0;
static const CGFloat margin_x = 40.0, margin_top = 18.0, margin_bottom = 22.0;

@interface timer_window () <NSToolbarDelegate>
@end

/* timer_window_start_title — see timer_window.h. */
NSString *
timer_window_start_title(pomodoro_timer *timer)
{
    return timer.state.running ? @"Pause" : @"Start";
}

@implementation timer_window {
    pomodoro_timer *_timer;
    tomato_view *_tomato;
    NSTextField *_time;
    NSTextField *_completed;
    NSButton *_start;
}

/* init_with_timer: — see timer_window.h. */
- (instancetype)
init_with_timer:(pomodoro_timer *)timer
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSZeroRect
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _timer = timer;

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"pomodoro"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = toolbar;
    window.releasedWhenClosed = NO;

    NSStackView *content = [self build_content];

    window.contentView = content;
    [self refresh];
    [window setContentSize:content.fittingSize];
    [window center];
    window.frameAutosaveName = @"timer_window";
    return self;
}

/*
 * build_content — the window's column.
 *
 * Output:
 *   the view.
 */
- (NSStackView *)
build_content
{
    __weak pomodoro_timer *timer = _timer;

    _tomato = [[tomato_view alloc] initWithFrame:NSMakeRect(0, 0, tomato_w, tomato_h)];
    _tomato.seconds_left = ^{
        return timer.seconds_left;
    };
    _time = [NSTextField labelWithString:@""];
    _time.font = [NSFont monospacedDigitSystemFontOfSize:time_font weight:NSFontWeightLight];
    _completed = [NSTextField labelWithString:@""];
    _completed.font = [NSFont systemFontOfSize:shared_look_ui_font];
    _completed.textColor = NSColor.secondaryLabelColor;

    /* Sent up to the app delegate, which runs the command it is named for. */
    _start = [NSButton buttonWithTitle:@"" target:nil action:@selector(run_app_command:)];
    _start.identifier = @"toggle";
    _start.bezelStyle = NSBezelStyleFlexiblePush;
    _start.font = [NSFont systemFontOfSize:start_font weight:NSFontWeightSemibold];
    _start.keyEquivalent = @"\r";

    NSStackView *column = [NSStackView stackViewWithViews:@[ _tomato, _time, _completed, _start ]];

    column.orientation = NSUserInterfaceLayoutOrientationVertical;
    column.alignment = NSLayoutAttributeCenterX;
    column.edgeInsets = NSEdgeInsetsMake(margin_top, margin_x, margin_bottom, margin_x);
    column.spacing = 2;
    [column setCustomSpacing:16 afterView:_completed];
    [NSLayoutConstraint activateConstraints:@[
        [_tomato.widthAnchor constraintEqualToConstant:tomato_w],
        [_tomato.heightAnchor constraintEqualToConstant:tomato_h],
        [_start.widthAnchor constraintEqualToConstant:start_w],
        [_start.heightAnchor constraintEqualToConstant:start_h],
    ]];
    return column;
}

/* refresh — see timer_window.h. */
- (void)
refresh
{
    struct pomodoro_state state = _timer.state;
    char left[8];

    pomodoro_state_format(&state, left, sizeof left);
    self.window.title = @(pomodoro_phase_name(state.phase));
    _time.stringValue = @(left);
    _completed.stringValue = [NSString stringWithFormat:@"Completed pomodoros: %d", state.completed_pomodoros];
    _start.title = timer_window_start_title(_timer);
    _tomato.turning = state.running;
    [self.window.toolbar validateVisibleItems];
}

/* ── The toolbar ────────────────────────────────────────────────────────── */

/*
 * toolbarDefaultItemIdentifiers: — Reset at the left, the options at the right.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers, the commands' own.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"reset", NSToolbarFlexibleSpaceItemIdentifier, @"do-not-disturb", @"ticking" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's button.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the command's identifier
 *   inserted — whether it goes in the toolbar
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    return shared_command_toolbar_item(ident);
}

@end
