/*
 * settings_window.m — Shepherd's Settings.
 */
#import "settings_window.h"

#import "app_prefs.h"
#import "shared_look.h"
#import "shared_ui.h"

@implementation settings_window {
    NSTextField *_dir_label;
    NSArray<NSButton *> *_menu_bar_buttons;     /* the tokens, the icon */
}

/*
 * shared — see settings_window.h.
 */
+ (instancetype)
shared
{
    static settings_window *instance;

    if (instance == nil) {
        instance = [[settings_window alloc] init];
    }
    return instance;
}

/*
 * init — build the window and its section.
 *
 * Output: the controller.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _dir_label = shared_ui_note(@"", shared_settings_text_w());

    NSStackView *buttons = [NSStackView stackViewWithViews:@[
        [NSButton buttonWithTitle:@"Choose…" target:self action:@selector(choose:)],
        [NSButton buttonWithTitle:@"Use Default" target:self action:@selector(use_default:)],
    ]];

    _menu_bar_buttons = @[
        [NSButton radioButtonWithTitle:@"The tokens used today" target:self action:@selector(menu_bar_chosen:)],
        [NSButton radioButtonWithTitle:@"Shepherd’s icon" target:self action:@selector(menu_bar_chosen:)],
    ];

    [self install_sections:@[
        [[shared_settings_section alloc]
            init_with_ident:@"general" label:@"General" symbol:@"gearshape" colour:NSColor.systemGrayColor
                       rows:@[ shared_ui_heading(@"Show in the menu bar"), _menu_bar_buttons[0], _menu_bar_buttons[1],
                               shared_ui_note(@"The tokens are those of every Claude Code session on this Mac since "
                                               "midnight, subagents included: input, output and what was written to "
                                               "the cache. Reading from the cache is not counted.",
                                              shared_settings_text_w()) ]],
        [[shared_settings_section alloc]
            init_with_ident:@"backups" label:@"Backups" symbol:@"archivebox" colour:NSColor.systemBlueColor
                       rows:@[ shared_ui_heading(@"Keep backups in"), _dir_label, buttons,
                               shared_ui_note(@"Archives already made stay where they are. A backup holds your "
                                               "sessions and the sign-ins of your MCP servers, and is not encrypted: "
                                               "do not choose a folder other people can read.",
                                              shared_settings_text_w()) ]],
    ]];
    [self section_shown:self.shown_section];
    return self;
}

/*
 * section_shown: — bring the controls up to date.
 *
 * Inputs:
 *   ident — the section
 */
- (void)
section_shown:(NSString *)ident
{
    shared_ui_select_radio(_menu_bar_buttons, _menu_bar_buttons[app_prefs_menu_bar_icon() ? 1 : 0]);
    _dir_label.stringValue = app_prefs_backup_dir().stringByAbbreviatingWithTildeInPath;
    [self fit];
}

/*
 * menu_bar_chosen: — what the menu bar shows.
 *
 * Inputs:
 *   sender — its radio button
 */
- (void)
menu_bar_chosen:(NSButton *)sender
{
    app_prefs_set_menu_bar_icon(sender == _menu_bar_buttons[1]);
    [self section_shown:self.shown_section];
}

/*
 * use: — keep backups in a folder from now on.
 *
 * Inputs:
 *   dir — the folder, or nil for the default
 */
- (void)
use:(NSString *)dir
{
    app_prefs_set_backup_dir(dir);
    [self section_shown:self.shown_section];
}

/*
 * choose: — Choose….
 *
 * Inputs:
 *   sender — the button
 */
- (void)
choose:(id)sender
{
    shared_ui_pick_path(SharedPickFolder, @"Choose the folder to keep backups in", @"Choose", nil,
                        app_prefs_backup_dir(), nil, ^(NSString *path) {
        if (path != nil) {
            [self use:path];
        }
    });
}

/*
 * use_default: — Use Default.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
use_default:(id)sender
{
    [self use:nil];
}

@end
