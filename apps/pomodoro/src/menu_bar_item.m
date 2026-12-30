/*
 * menu_bar_item.m — see menu_bar_item.h.
 */
#import "menu_bar_item.h"

#import "shared_commands.h"
#import "shared_ui.h"

static const CGFloat icon_size = 18.0;

@implementation menu_bar_item {
    pomodoro_timer *_timer;
}

/* init_with_window:timer: — see menu_bar_item.h. */
- (instancetype)
init_with_window:(NSWindow *)window timer:(pomodoro_timer *)timer
{
    self = [super init_with_window:window commands:@[ @"toggle", @"reset", shared_command_rule, @"show-window",
                                                      @"settings", @"about" ]];
    if (self == nil) {
        return nil;
    }
    _timer = timer;
    self.visible = NO;
    self.button.image = shared_ui_app_icon(@"app_icon.icns", icon_size);
    self.button.imagePosition = NSImageLeading;
    self.button.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont menuBarFontOfSize:0].pointSize
                                                        weight:NSFontWeightRegular];
    [self refresh];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(window_hidden:)
                                               name:NSWindowWillCloseNotification object:window];
    return self;
}

/* refresh — see menu_bar_item.h. */
- (void)
refresh
{
    struct pomodoro_state state = _timer.state;
    char left[8];

    pomodoro_state_format(&state, left, sizeof left);
    self.button.title = @(left);
    self.button.toolTip = [NSString stringWithFormat:state.running ? @"%s" : @"%s, paused",
                                                     pomodoro_phase_name(state.phase)];
}

/*
 * window_hidden: — the window is minimized: the item takes its place.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
window_hidden:(NSNotification *)note
{
    self.visible = YES;
}

/*
 * show_window — see shared_menu_bar.h.  With the window back, the item goes.
 */
- (void)
show_window
{
    [super show_window];
    self.visible = NO;
}

@end
