/*
 * settings_window.m — Audit's Settings.
 */
#import "settings_window.h"

#import "app_prefs.h"
#import "shared_notice.h"
#import "setup_row.h"
#import "shared_login_item.h"
#import "shared_ui.h"

#include "identity.h"
#include "watch_events.h"

static NSString *const access_pane = @"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles";
static NSString *const notices_pane =
    @"x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" @AUDIT_BUNDLE_ID;

NSString *const settings_section_general = @"general";
NSString *const settings_section_setup = @"setup";

@implementation settings_window {
    monitor *_monitor;
    NSButton *_login;
    NSButton *_notify;
    NSTextField *_summary;
    NSArray<setup_row *> *_steps;
    NSUInteger _looks;          /* an older look's answer is dropped */
}

/*
 * init_with_monitor: — see settings_window.h.
 */
- (instancetype)
init_with_monitor:(monitor *)watcher
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _monitor = watcher;
    [self install_sections:@[ [self general_section], [self setup_section] ]];
    return self;
}

/*
 * general_section — starting at login, and notifications.
 *
 * Output: the section.
 */
- (shared_settings_section *)
general_section
{
    _login = [NSButton checkboxWithTitle:@"Start " @AUDIT_APP_NAME @" at login" target:self
                                  action:@selector(login_toggled:)];
    _notify = [NSButton checkboxWithTitle:@"Notify me of changes and events" target:self
                                   action:@selector(notify_toggled:)];
    return [[shared_settings_section alloc]
        init_with_ident:settings_section_general label:@"General" symbol:@"gearshape.fill" colour:NSColor.systemGrayColor rows:@[
            _login,
            shared_ui_note(@"The helper watches and keeps its log without " @AUDIT_APP_NAME @", but only while "
                            @AUDIT_APP_NAME @" runs, in the menu bar, does anyone tell you.",
                           shared_settings_text_w()),
            _notify,
        ]];
}

/*
 * setup_section — the checklist of what Audit needs.
 *
 * Output: the section.
 */
- (shared_settings_section *)
setup_section
{
    NSMutableArray<setup_row *> *steps = [NSMutableArray array];
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    __weak settings_window *weak_self = self;

    _summary = shared_ui_note(@"Looking…", shared_settings_text_w());
    _summary.textColor = NSColor.labelColor;
    [rows addObject:_summary];
    for (int i = 0; i < setup_step_count; i++) {
        setup_row *row = [[setup_row alloc] init];

        row.clicked = ^(setup_step *step) {
            [weak_self act:step];
        };
        [steps addObject:row];
        [rows addObject:row];
    }
    _steps = steps;
    [rows addObject:[NSButton buttonWithTitle:@"Check Again" target:self action:@selector(check_again:)]];
    return [[shared_settings_section alloc]
        init_with_ident:settings_section_setup label:@"Setup" symbol:@"checklist" colour:NSColor.systemBlueColor
                   rows:rows];
}

/*
 * section_shown: — see shared_settings.h.
 */
- (void)
section_shown:(NSString *)ident
{
    _login.state = shared_login_item_state();
    _notify.state = app_prefs_notify() ? NSControlStateValueOn : NSControlStateValueOff;
    [self show_setup];
}

/*
 * windowDidBecomeKey: — the user may be back from System Settings.
 *
 * Inputs:
 *   note — not used
 */
- (void)
windowDidBecomeKey:(NSNotification *)note
{
    [self look_again];
}

/*
 * look_again — bring the checklist up to date, having the helper try again
 * what it could not do.
 */
- (void)
look_again
{
    if (![_monitor.watching isEqualToString:@WATCH_ON]) {
        [_monitor check];
    }
    [self show_setup];
}

/*
 * show_setup — see settings_window.h.
 */
- (void)
show_setup
{
    NSUInteger look = ++_looks;

    if (![self.shown_section isEqualToString:settings_section_setup]) {
        return;
    }
    setup_look(NSBundle.mainBundle.bundleURL, _monitor, ^(setup_facts *facts) {
        if (look == self->_looks) {
            [self show_steps:setup_steps(facts)];
        }
    });
}

/*
 * show_steps: — see settings_window.h.
 */
- (void)
show_steps:(NSArray<setup_step *> *)steps
{
    _summary.stringValue = setup_summary(steps);
    for (NSUInteger i = 0; i < steps.count; i++) {
        [_steps[i] show:steps[i]];
    }
    [self fit];
}

/*
 * act: — do what a step's button is for.
 *
 * Inputs:
 *   step — the step
 */
- (void)
act:(setup_step *)step
{
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    void (^answered)(void) = ^{
        [self show_setup];
    };
    NSURL *keychain;

    switch (step.action) {
    case setup_action_none:
        break;
    case setup_action_copy:
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:step.command forType:NSPasteboardTypeString];
        break;
    case setup_action_keychain:
        keychain = [workspace URLForApplicationWithBundleIdentifier:@"com.apple.keychainaccess"];
        if (keychain != nil) {
            [workspace openURL:keychain];
        }
        break;
    case setup_action_access:
        [workspace openURL:[NSURL URLWithString:access_pane]];
        break;
    case setup_action_review:
        self.review();
        break;
    case setup_action_ask_notices:
        shared_notice_ask(answered);
        break;
    case setup_action_notices:
        [workspace openURL:[NSURL URLWithString:notices_pane]];
        break;
    case setup_action_general:
        [self show_section:settings_section_general];
        break;
    }
}

/*
 * check_again: — look again.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
check_again:(id)sender
{
    [self look_again];
}

/*
 * login_toggled: — start at login, or no longer.
 *
 * Inputs:
 *   sender — the check box
 */
- (void)
login_toggled:(NSButton *)sender
{
    shared_login_item_toggled(sender);
}

/*
 * notify_toggled: — notify, or no longer.
 *
 * Inputs:
 *   sender — the check box
 */
- (void)
notify_toggled:(NSButton *)sender
{
    app_prefs_set_notify(sender.state == NSControlStateValueOn);
}

@end
