/*
 * timer_window.m — see timer_window.h.
 */
#import "timer_window.h"

#import "shared_menu_bar.h"
#import "tomato_view.h"
#import "shared_commands.h"
#import "shared_ui.h"

static const CGFloat tomato_w = 100.0, tomato_h = 98.0;
static const CGFloat time_font = 64.0, start_font = 16.0;
static const CGFloat window_w = 240.0, task_w = 200.0;
static const CGFloat start_w = 160.0, start_h = 34.0;
static const CGFloat margin_top = 18.0, margin_bottom = 22.0;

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
    task_book *_tasks;
    tomato_view *_tomato;
    NSTextField *_time;
    NSTextField *_completed;
    NSPopUpButton *_task;
    NSButton *_start;
}

/* init_with_timer:tasks: — see timer_window.h. */
- (instancetype)
init_with_timer:(pomodoro_timer *)timer tasks:(task_book *)tasks
{
    NSWindow *window = [[shared_menu_bar_window alloc]
        initWithContentRect:NSZeroRect
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _timer = timer;
    _tasks = tasks;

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
    [self refresh_tasks];
    [window center];
    window.frameAutosaveName = @"timer_window";
    [self fit];                     /* the frame kept may be of a window with the menu, or without */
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

    _task = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _task.target = self;
    _task.action = @selector(task_chosen:);
    _task.toolTip = @"The task that finished pomodoros are logged on. Tasks shows its total.";
    _task.accessibilityLabel = @"Task";
    ((NSPopUpButtonCell *)_task.cell).lineBreakMode = NSLineBreakByTruncatingTail;

    /* Sent up to the app delegate, which runs the command it is named for. */
    _start = [NSButton buttonWithTitle:@"" target:nil action:@selector(run_app_command:)];
    _start.identifier = @"toggle";
    _start.bezelStyle = NSBezelStyleFlexiblePush;
    _start.font = [NSFont systemFontOfSize:start_font weight:NSFontWeightSemibold];
    _start.keyEquivalent = @"\r";

    NSStackView *column = [NSStackView stackViewWithViews:@[ _tomato, _time, _completed, _task, _start ]];

    column.orientation = NSUserInterfaceLayoutOrientationVertical;
    column.alignment = NSLayoutAttributeCenterX;
    column.edgeInsets = NSEdgeInsetsMake(margin_top, 0, margin_bottom, 0);
    column.spacing = 2;
    [column setCustomSpacing:12 afterView:_completed];
    [column setCustomSpacing:14 afterView:_task];
    [NSLayoutConstraint activateConstraints:@[
        [column.widthAnchor constraintEqualToConstant:window_w],
        [_tomato.widthAnchor constraintEqualToConstant:tomato_w],
        [_tomato.heightAnchor constraintEqualToConstant:tomato_h],
        [_task.widthAnchor constraintEqualToConstant:task_w],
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
    _tomato.turning = state.running && self.window.visible;
    [self.window.toolbar validateVisibleItems];
}

/* ── The task ───────────────────────────────────────────────────────────── */

/*
 * fit — give the window its content's size, its title bar where it is.
 */
- (void)
fit
{
    NSRect frame = [self.window frameRectForContentRect:(NSRect){ NSZeroPoint, self.window.contentView.fittingSize }];
    NSRect now = self.window.frame;

    frame.origin = NSMakePoint(NSMinX(now), NSMaxY(now) - NSHeight(frame));
    [self.window setFrame:frame display:YES];
}

/* refresh_tasks — see timer_window.h. */
- (void)
refresh_tasks
{
    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *chosen = [menu addItemWithTitle:@"No Task" action:nil keyEquivalent:@""];
    NSString *section = nil;

    for (open_task *task in _tasks.tasks) {
        NSString *under = task.in_progress ? @"In Progress" : @"New";

        if (![under isEqualToString:section]) {
            section = under;
            [menu addItem:[NSMenuItem sectionHeaderWithTitle:section]];
        }

        NSMenuItem *item = [menu addItemWithTitle:task.title action:nil keyEquivalent:@""];

        item.tag = (NSInteger)task.ident;
        chosen = task.ident == _tasks.chosen ? item : chosen;
    }
    _task.menu = menu;
    [_task selectItem:chosen];
    _task.hidden = _tasks.tasks == nil;
    [self fit];
}

/*
 * task_chosen: — another task, or none, is worked on.
 *
 * Inputs:
 *   sender — the menu
 */
- (void)
task_chosen:(NSPopUpButton *)sender
{
    _tasks.chosen = sender.selectedItem.tag;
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
