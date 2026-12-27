/*
 * menu_bar_item.m — Shepherd in the menu bar.
 */
#import "menu_bar_item.h"

#import "app_prefs.h"
#import "day_tokens.h"
#import "shared_commands.h"
#import "shared_ui.h"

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
    NSNumber *_tokens;              /* used today; nil before they are counted  */
    const instance_sign *_sign;     /* NULL before the instances have been read   */
}

/*
 * init_with_window: — see menu_bar_item.h.
 */
- (instancetype)
init_with_window:(NSWindow *)window
{
    self = [super init_with_window:window commands:@[ @"show-window", @"settings", shared_command_rule, @"about" ]];
    if (self == nil) {
        return nil;
    }
    self.button.font = [NSFont monospacedDigitSystemFontOfSize:[NSFont menuBarFontOfSize:0].pointSize
                                                        weight:NSFontWeightRegular];
    self.button.imagePosition = NSImageTrailing;
    [self show];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(show) name:menu_bar_changed
                                             object:nil];
    return self;
}

/* ── What it shows ──────────────────────────────────────────────────────── */

/*
 * show — put it all in the menu bar: the sign, then the tokens or the icon,
 * as Settings says.
 */
- (void)
show
{
    NSMutableArray<NSString *> *title = [NSMutableArray array], *tip = [NSMutableArray array];
    BOOL icon = app_prefs_menu_bar_icon();

    if (_sign != NULL) {
        [title addObject:_sign->sign];
        [tip addObject:_sign->tip];
    }
    if (!icon) {
        [title addObject:_tokens != nil ? token_text(_tokens.longLongValue) : @"…"];
    }
    if (!icon && _tokens != nil) {
        [tip addObject:[NSString stringWithFormat:@"Claude Code has used %@ tokens today",
                                                  token_exact_text(_tokens.longLongValue)]];
    }
    self.button.image = icon ? shared_ui_app_icon(@"app_icon.icns", look_menu_bar_icon) : nil;
    self.button.title = [title componentsJoinedByString:@" "];
    self.button.toolTip = [tip componentsJoinedByString:@"\n"];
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
 * show_tokens: — see menu_bar_item.h.
 */
- (void)
show_tokens:(int64_t)tokens
{
    if (_tokens == nil || _tokens.longLongValue != tokens) {
        _tokens = @(tokens);
        [self show];
    }
}

@end
