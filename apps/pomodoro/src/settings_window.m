/*
 * settings_window.m — see settings_window.h.
 */
#import "settings_window.h"

#import "app_prefs.h"
#import "shared_ui.h"

@implementation settings_window {
    NSButton *_do_not_disturb;
    NSButton *_ticking;
    NSButton *_tasks;
}

/*
 * init — build the window and its section.
 *
 * Output:
 *   the controller.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _do_not_disturb = [NSButton checkboxWithTitle:@"Turn on Do Not Disturb" target:self
                                           action:@selector(do_not_disturb_clicked:)];
    _ticking = [NSButton checkboxWithTitle:@"Play a ticking sound" target:self action:@selector(ticking_clicked:)];
    _tasks = [NSButton checkboxWithTitle:@"Choose a task to work on" target:self action:@selector(tasks_clicked:)];
    [self install_sections:@[
        [[shared_settings_section alloc]
            init_with_ident:@"general" label:@"General" symbol:@"gearshape" colour:NSColor.systemGrayColor
                       rows:@[ shared_ui_heading(@"While a pomodoro is running"), _do_not_disturb,
                               shared_ui_note(@"Control Center opens for about a second each time, because macOS gives "
                                               "apps no other way to do it. This needs the Accessibility permission. "
                                               "If Do Not Disturb was on already, it is left on.",
                                              shared_settings_text_w()),
                               _ticking, shared_ui_note(@"Breaks are silent.", shared_settings_text_w()),
                               shared_ui_heading(@"Tasks"), _tasks,
                               shared_ui_note(@"A menu above Start lists the open tasks of the Tasks app, and finished "
                                               "pomodoros are logged on the one chosen. Without it, none are logged.",
                                              shared_settings_text_w()) ]],
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(show_prefs) name:app_prefs_changed
                                             object:nil];
    [self show_prefs];
    return self;
}

/*
 * show_prefs — tick the boxes as the options are, whoever set them.
 */
- (void)
show_prefs
{
    _do_not_disturb.state = app_prefs_do_not_disturb() ? NSControlStateValueOn : NSControlStateValueOff;
    _ticking.state = app_prefs_ticking() ? NSControlStateValueOn : NSControlStateValueOff;
    _tasks.state = app_prefs_tasks() ? NSControlStateValueOn : NSControlStateValueOff;
}

/*
 * do_not_disturb_clicked: — its box.
 *
 * Inputs:
 *   sender — the box
 */
- (void)
do_not_disturb_clicked:(NSButton *)sender
{
    app_prefs_set_do_not_disturb(sender.state == NSControlStateValueOn);
}

/*
 * ticking_clicked: — its box.
 *
 * Inputs:
 *   sender — the box
 */
- (void)
ticking_clicked:(NSButton *)sender
{
    app_prefs_set_ticking(sender.state == NSControlStateValueOn);
}

/*
 * tasks_clicked: — its box.
 *
 * Inputs:
 *   sender — the box
 */
- (void)
tasks_clicked:(NSButton *)sender
{
    app_prefs_set_tasks(sender.state == NSControlStateValueOn);
}

@end
