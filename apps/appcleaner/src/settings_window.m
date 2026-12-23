/*
 * settings_window.m — AppCleaner's Settings.
 */
#import "settings_window.h"

#import "app_prefs.h"
#import "shared_look.h"
#import "shared_ui.h"

#include "scan.h"

/* The match levels, as the command's --sensitivity numbers them. */
static const struct {
    int level;
    NSString * __unsafe_unretained title;
    NSString * __unsafe_unretained note;
} levels[] = {
    { SCAN_SENSITIVITY_STRICT, @"Strict", @"Exact names only." },
    { SCAN_SENSITIVITY_ENHANCED, @"Enhanced", @"Also names that contain the app's. Those start unticked." },
    { SCAN_SENSITIVITY_DEEP, @"Deep", @"Also the company's name and its signing team ID. Slower; those start unticked too." },
};

@implementation settings_window {
    NSMutableArray<NSButton *> *_level_buttons;  /* tag = the level */
    NSButton *_claude_box;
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
 * init — build the window and its two sections.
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
    _claude_box = [NSButton checkboxWithTitle:@"Have Claude Code review what a scan finds"
                                       target:self action:@selector(claude_toggled:)];
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"matching" label:@"Matching" symbol:@"magnifyingglass"
                                                  colour:NSColor.systemBlueColor rows:[self matching_rows]],
        [[shared_settings_section alloc]
            init_with_ident:@"orphans" label:@"Orphans" symbol:@"doc.questionmark"
                     colour:NSColor.systemOrangeColor
                       rows:@[ _claude_box,
                               shared_ui_note(@"Claude says which app each group of files came from and whether "
                                               "removing it is safe, and drops the groups still in use. The paths "
                                               "found are sent to Claude, never what is in the files. It takes a few "
                                               "minutes, and needs Claude Code installed and signed in.",
                                              shared_settings_text_w()) ]],
    ]];
    [self section_shown:self.shown_section];
    return self;
}

/*
 * matching_rows — a radio button per level, its explanation under it.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
matching_rows
{
    NSMutableArray<NSView *> *rows = [NSMutableArray array];

    [rows addObject:[NSTextField labelWithString:@"A file belongs to an app when its name matches:"]];
    _level_buttons = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(levels) / sizeof(levels[0]); i++) {
        NSButton *button = [NSButton radioButtonWithTitle:levels[i].title target:self
                                                   action:@selector(level_chosen:)];
        NSStackView *note = [NSStackView stackViewWithViews:@[
            shared_ui_note(levels[i].note, shared_settings_text_w() - shared_look_settings_indent) ]];

        button.tag = levels[i].level;
        note.edgeInsets = NSEdgeInsetsMake(0, shared_look_settings_indent, 0, 0);
        [_level_buttons addObject:button];
        [rows addObjectsFromArray:@[ button, note ]];
    }
    return rows;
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
    int level = app_prefs_sensitivity();

    for (NSButton *button in _level_buttons) {
        button.state = button.tag == level ? NSControlStateValueOn : NSControlStateValueOff;
    }
    _claude_box.state = [NSUserDefaults.standardUserDefaults boolForKey:pref_ask_claude] ? NSControlStateValueOn
                                                                                          : NSControlStateValueOff;
}

/*
 * level_chosen: — a match level.
 *
 * Inputs:
 *   sender — its radio button
 */
- (void)
level_chosen:(NSButton *)sender
{
    [NSUserDefaults.standardUserDefaults setInteger:sender.tag forKey:pref_sensitivity];
    [self section_shown:self.shown_section];
}

/*
 * claude_toggled: — the review, on or off.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
claude_toggled:(NSButton *)sender
{
    [NSUserDefaults.standardUserDefaults setBool:sender.state == NSControlStateValueOn forKey:pref_ask_claude];
}

@end
