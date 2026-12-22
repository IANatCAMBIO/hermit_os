/*
 * settings_window.m — the Settings window (⌘,).
 *
 * Specification: the GTK build's src/settings_window.c.  The apps' one
 * Settings window (shared_settings.h), with the GTK window's groups as its
 * sections: Appearance, Editor, Apple Calendar and Apple Notes.  The
 * database's health and its backups are
 * Hermit OS Database Manager's (hermit_db.app), not a section here.
 *
 * Every control writes through at once — on_app_config_set, then
 * on_app_prefs_load so OnApp (the one reader of a preference) follows,
 * then the setting's live-apply hook — so there is no OK or Apply.
 *
 * GTK-only settings are not carried: touch assistance (GTK's selection
 * handles), the native menu bar (AppKit always has it) and the SVG loader
 * warning.
 */

#import "settings_window.h"

#import "apple_notes.h"
#import "shared_settings.h"
#include "identity.h"

#import "editor_window.h"
#import "shared_hotkey.h"
#import "library_planner.h"
#import "library_sidebar.h"
#import "library_window.h"
#import "look.h"
#import "ui_util.h"

#include "app_core.h"
#include "commands.h"
#include "config.h"

/* ── The on/off settings ────────────────────────────────────────────────── */

/* What changes on screen when a setting flips. */
typedef enum {
    apply_notes,                     /* the library's rows                  */
    apply_sidebar_fit,               /* the sidebar's width                 */
    apply_editors,                   /* every open editor                   */
    apply_status_path,               /* the library and editor status bars  */
    apply_hotkey,                    /* the system-wide New Note shortcut   */
    apply_apple_notes,               /* the copy into Apple Notes           */
    apply_none,                      /* read when it is used                */
} apply_t;

/* One checkbox: its label, its ini key and what it changes. */
typedef struct {
    const char *label;
    const char *key;
    apply_t     apply;
} bool_setting_t;

static const bool_setting_t appearance_settings[] = {
    { "Show note counts next to views and tags",      "sidebar_counts",      apply_notes       },
    { "Fit the sidebar width to the rows on show",    "sidebar_fit_content", apply_sidebar_fit },
    { "Bold titles in comfortable list density",      "bold_list_titles",    apply_notes       },
    { "Show completed action items",                  "show_done_actions",   apply_notes       },
    { "Show database path prefix in status bar",      "statusbar_db_path",   apply_status_path },
};

static const bool_setting_t editor_settings[] = {
    { "Show copy button on code blocks",                              "code_copy_button",       apply_editors },
    { "Show line numbers in code blocks",                             "code_line_numbers",      apply_editors },
    { "First line is Title formatted",                                "first_line_title",       apply_editors },
    { "Compact toolbar (group paragraph styles and lists into menus)", "compact_editor_toolbar", apply_editors },
    { "Show note id in the editor status bar",                        "statusbar_note_id",      apply_editors },
    { "Always put dropped files on the last line of the note",        "drop_files_last_line",   apply_none    },
    { "New Note (\u2303\u2325\u2318N) works from any app",             "new_note_hotkey",        apply_hotkey  },
};

static const bool_setting_t apple_notes_setting =
    { "Push Notes data into Apple Notes", ON_APPLE_NOTES_KEY, apply_apple_notes };

/*
 * setting_on — a checkbox setting's current value, read from OnApp (its
 * one reader, which knows each key's default).
 *
 * Inputs:
 *   app — the application context
 *   key — the ini key
 *
 * Output: the value.
 */
static BOOL
setting_on(const OnApp *app, const char *key)
{
    static const struct { const char *key; size_t off; } fields[] = {
        { "sidebar_counts",         offsetof(OnApp, sidebar_counts)         },
        { "sidebar_fit_content",    offsetof(OnApp, sidebar_fit_content)    },
        { "bold_list_titles",       offsetof(OnApp, bold_list_titles)       },
        { "show_done_actions",      offsetof(OnApp, show_done_actions)      },
        { "statusbar_db_path",      offsetof(OnApp, statusbar_db_path)      },
        { "code_copy_button",       offsetof(OnApp, code_copy_buttons)      },
        { "code_line_numbers",      offsetof(OnApp, code_line_numbers)      },
        { "first_line_title",       offsetof(OnApp, first_line_title)       },
        { "compact_editor_toolbar", offsetof(OnApp, compact_editor_toolbar) },
        { "statusbar_note_id",      offsetof(OnApp, statusbar_note_id)      },
        { "drop_files_last_line",   offsetof(OnApp, drop_files_last_line)   },
        { "new_note_hotkey",        offsetof(OnApp, new_note_hotkey)        },
        { ON_APPLE_NOTES_KEY,       offsetof(OnApp, apple_notes)            },
    };
    for (size_t i = 0; i < sizeof fields / sizeof *fields; i++)
        if (strcmp(fields[i].key, key) == 0) return *(const gboolean *)((const char *)app + fields[i].off);
    return NO;
}

/* ── Small builders ─────────────────────────────────────────────────────── */

/*
 * small_button — a small push button (the Apple Notes section's buttons
 * sit under the lines they act on, so they are quiet).
 *
 * Inputs:
 *   title  — its title
 *   target — the receiver
 *   action — the selector
 *
 * Output: the button.
 */
static NSButton *
small_button(NSString *title, id target, SEL action)
{
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    return button;
}

/*
 * row — views side by side.
 *
 * Inputs:
 *   views — the views
 *
 * Output: the stack.
 */
static NSStackView *
row(NSArray<NSView *> *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    stack.spacing     = 6;
    return stack;
}

/* ── The window ─────────────────────────────────────────────────────────── */

@interface NotesSettingsWindow : shared_settings_window <NSTextFieldDelegate>
@property (nonatomic, weak)   NotesLibrary *lib;
@property (nonatomic, strong) NSTextField  *viewer;
@property (nonatomic, strong) SharedCalendarSection *calendar; /* shared with Tasks' Settings */
@property (nonatomic, strong) NSTextField  *apple_status;  /* the Apple Notes line   */
@end

/* The open Settings window, or nil. */
static NotesSettingsWindow *settings_window;

@implementation NotesSettingsWindow

/*
 * init_with_lib: — build the window and its four sections.  The window is
 * released when it closes (windowWillClose:).
 *
 * Inputs:
 *   lib — the library
 *
 * Output: the controller.
 */
- (instancetype)
init_with_lib:(NotesLibrary *)lib
{
    if (!(self = [super init])) return nil;
    _lib = lib;
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"appearance" label:@"Appearance" symbol:@"paintbrush"
                                                  colour:NSColor.systemBlueColor rows:[self appearance_rows]],
        [[shared_settings_section alloc] init_with_ident:@"editor" label:@"Editor" symbol:@"square.and.pencil"
                                                  colour:NSColor.systemOrangeColor rows:[self editor_rows]],
        [[shared_settings_section alloc] init_with_ident:@"calendar" label:@"Apple Calendar" symbol:@"calendar"
                                                  colour:NSColor.systemRedColor rows:[self calendar_rows]],
        [[shared_settings_section alloc] init_with_ident:@"apple-notes" label:@"Apple Notes" symbol:@"note.text"
                                                  colour:NSColor.systemYellowColor rows:[self apple_notes_rows]],
    ]];
    return self;
}

/* ── Sections ─────────────────────────────────────────────────────────── */

/*
 * check_for: — a checkbox for one on/off setting, ticked from OnApp.
 *
 * Inputs:
 *   s — the setting
 *
 * Output: the checkbox (its identifier is the ini key).
 */
- (NSButton *)
check_for:(const bool_setting_t *)s
{
    NSButton *check = [NSButton checkboxWithTitle:@(s->label) target:self action:@selector(bool_toggled:)];
    check.identifier = @(s->key);
    check.tag        = s->apply;
    check.state      = setting_on(self.lib.app, s->key) ? NSControlStateValueOn : NSControlStateValueOff;
    return check;
}

/*
 * appearance_rows — List density and the appearance checkboxes.
 *
 * Output: the section's rows.
 */
- (NSArray<NSView *> *)
appearance_rows
{
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    NSPopUpButton *density = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [density addItemsWithTitles:@[@"Compact", @"Comfortable"]];
    [density selectItemAtIndex:self.lib.app->comfortable_list ? 1 : 0];
    density.identifier = @"density";
    density.target     = self;
    density.action     = @selector(density_changed:);
    [rows addObject:row(@[[NSTextField labelWithString:@"List density:"], density])];
    NSPopUpButton *group = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [group addItemsWithTitles:@[@"None", @"Day", @"Week", @"Month", @"Year"]];
    [group selectItemAtIndex:(NSInteger)self.lib.app->grid_group];
    group.identifier = @"grid-group";
    group.target     = self;
    group.action     = @selector(grid_group_changed:);
    group.toolTip    = @"Group the grid's cards into sections by the date the list is sorted by";
    [rows addObject:row(@[[NSTextField labelWithString:@"Group grid by:"], group])];
    for (size_t i = 0; i < sizeof appearance_settings / sizeof *appearance_settings; i++)
        [rows addObject:[self check_for:&appearance_settings[i]]];
    return rows;
}

/*
 * editor_rows — the editor checkboxes and the image viewer.
 *
 * Output: the section's rows.
 */
- (NSArray<NSView *> *)
editor_rows
{
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    for (size_t i = 0; i < sizeof editor_settings / sizeof *editor_settings; i++)
        [rows addObject:[self check_for:&editor_settings[i]]];

    self.viewer = [NSTextField textFieldWithString:@""];
    self.viewer.identifier        = @"image-viewer";
    self.viewer.placeholderString = @"System default";
    self.viewer.delegate          = self;
    gchar *viewer = on_app_config_get("image_viewer");
    if (viewer) self.viewer.stringValue = @(viewer);
    g_free(viewer);
    [self.viewer.widthAnchor constraintEqualToConstant:200].active = YES;
    NSButton *browse = [NSButton buttonWithTitle:@"Browse…" target:self action:@selector(browse_viewer:)];
    [rows addObject:row(@[[NSTextField labelWithString:@"Image viewer:"], self.viewer, browse])];
    return rows;
}

/*
 * calendar_rows — the Apple Calendar section (shared_calendar.h), the one Tasks'
 * Settings shows too, without the calendar for Tasks' sessions.  A change
 * redraws the library's day planner and fits the window to the section,
 * whose list of calendars comes and goes with the switch.
 *
 * Output: the section's rows.
 */
- (NSArray<NSView *> *)
calendar_rows
{
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    NotesLibrary *lib = self.lib;
    __weak NotesSettingsWindow *ws = self;
    self.calendar = [[SharedCalendarSection alloc]
        init_with_settings:on_calendar_settings(lib) tasks:NO width:shared_settings_text_w()
                   changed:^{
        on_library_window_planner_changed(lib);
        [ws fit];
    }];
    [rows addObject:self.calendar.view];
    return rows;
}

/*
 * apple_notes_rows — the Apple Notes section (apple_notes.h): the switch,
 * the status line the module keeps, Push All Now, and the way to Full Disk
 * Access, which the copy needs.
 *
 * Output: the section's rows.
 */
- (NSArray<NSView *> *)
apple_notes_rows
{
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    [rows addObject:[self check_for:&apple_notes_setting]];
    self.apple_status = shared_ui_note(on_apple_notes_status(), shared_settings_text_w());
    self.apple_status.identifier = @"apple_status";
    [rows addObject:self.apple_status];
    NSButton *push = small_button(@"Push All Now", self, @selector(push_all_apple_notes:));
    push.toolTip = @"Copy every note again, whether or not it changed.";
    NSButton *access = small_button(@"Open Full Disk Access\u2026", self, @selector(open_full_disk_access:));
    access.toolTip = @"Apple Notes keeps its notes in a protected folder: " @ON_APP_NAME
                     @" must be allowed Full Disk Access to write there.";
    [rows addObject:row(@[push, access])];
    [rows addObject:shared_ui_note(@"One way: notes are copied into Apple Notes and kept up to date there; "
                                   @"nothing is read back. Tags become Apple Notes tags.", shared_settings_text_w())];
    __weak NotesSettingsWindow *ws = self;
    on_apple_notes_observe(^{ ws.apple_status.stringValue = on_apple_notes_status(); });
    return rows;
}

/* ── Actions ──────────────────────────────────────────────────────────── */

/*
 * write_setting:value: — persist a setting and reload the preferences.
 *
 * Inputs:
 *   key   — the ini key
 *   value — its value; NULL clears it
 */
- (void)
write_setting:(const char *)key value:(const char *)value
{
    on_app_config_set(key, value);
    on_app_prefs_load(self.lib.app);
}

/*
 * bool_toggled: — a checkbox: write it, then apply it live.  A shortcut
 * another app holds cannot be registered: its box goes back off, the
 * setting with it, and a notice says why.
 *
 * Inputs:
 *   sender — the checkbox (identifier = key, tag = apply_t)
 */
- (void)
bool_toggled:(NSButton *)sender
{
    [self write_setting:sender.identifier.UTF8String value:sender.state == NSControlStateValueOn ? "1" : "0"];
    switch ((apply_t)sender.tag) {
    case apply_notes:       on_library_refresh_all(self.lib); break;
    case apply_sidebar_fit: on_library_sidebar_fit(self.lib); break;
    case apply_editors:     on_editor_settings_changed();     break;
    case apply_status_path:
        on_library_refresh_all(self.lib);
        on_editor_settings_changed();
        break;
    case apply_hotkey:
        if (shared_hotkey_apply()) break;
        sender.state = NSControlStateValueOff;
        [self write_setting:sender.identifier.UTF8String value:"0"];
        shared_ui_notice(self.window, @"The shortcut is in use",
                         @"Another app has already taken \u2303\u2325\u2318N.", nil);
        break;
    case apply_apple_notes:
        on_apple_notes_apply(self.lib.app);
        self.apple_status.stringValue = on_apple_notes_status();
        break;
    case apply_none:        break;
    }
}

/*
 * density_changed: — List density: write it and rebuild the rows.
 *
 * Inputs:
 *   sender — the pop-up
 */
- (void)
density_changed:(NSPopUpButton *)sender
{
    [self write_setting:"list_density_comfortable" value:sender.indexOfSelectedItem == 1 ? "1" : "0"];
    on_library_refresh_all(self.lib);
}

/*
 * grid_group_changed: — Group grid by: write it and rebuild the grid.
 *
 * Inputs:
 *   sender — the pop-up, its items in on_grid_group_t order
 */
- (void)
grid_group_changed:(NSPopUpButton *)sender
{
    static const char *const names[] = { "none", "day", "week", "month", "year" };
    [self write_setting:"grid_group" value:names[sender.indexOfSelectedItem]];
    on_library_refresh_all(self.lib);
}

/*
 * controlTextDidChange: — the image viewer, written as it is typed; empty
 * clears the setting.
 *
 * Inputs:
 *   note — the notification (its object is the field)
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    NSTextField *field = note.object;
    const char  *value = field.stringValue.length ? field.stringValue.UTF8String : NULL;
    if (field == self.viewer) [self write_setting:"image_viewer" value:value];
}

/*
 * browse_viewer: — pick the viewer app; the field takes the path and is
 * written.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
browse_viewer:(id)sender
{
    __weak NotesSettingsWindow *ws = self;
    shared_ui_pick_path(SharedPickOpenFile, @"Choose Image Viewer", @"Select", @[UTTypeApplicationBundle],
                    @"/Applications", nil, ^(NSString *path) {
        if (path == nil || ws == nil) return;
        ws.viewer.stringValue = path;
        [ws write_setting:"image_viewer" value:path.UTF8String];
    });
}

/*
 * push_all_apple_notes: — Push All Now: copy every note again.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
push_all_apple_notes:(id)sender
{
    if (!self.lib.app->apple_notes) {
        shared_ui_notice(self.window, @"Apple Notes is off", @"Turn the copy on first.", nil);
        return;
    }
    on_apple_notes_push_all(self.lib.app);
    self.apple_status.stringValue = on_apple_notes_status();
}

/*
 * open_full_disk_access: — show the Full Disk Access pane of System
 * Settings, where the app is allowed to reach Apple Notes' store.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
open_full_disk_access:(id)sender
{
    NSURL *pane = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"];
    [NSWorkspace.sharedWorkspace openURL:pane];
}

/*
 * windowWillClose: — the window goes.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowWillClose:(NSNotification *)note
{
    [self.calendar shut_down];
    on_apple_notes_observe(nil);
    settings_window = nil;
}

@end

/* ── Command ────────────────────────────────────────────────────────────── */

/*
 * run_preferences — "preferences": open the Settings window, or bring it
 * forward.
 *
 * Inputs:
 *   target — the NotesLibrary
 *   sender — the item (unused)
 */
static void
run_preferences(id target, id sender)
{
    if (settings_window == nil) {
        settings_window = [[NotesSettingsWindow alloc] init_with_lib:target];
    }
    [settings_window showWindow:nil];
    [settings_window.window makeKeyAndOrderFront:nil];
}

/* This module's commands.  Handlers receive the NotesLibrary. */
static const shared_command_handler_t settings_handlers[] = {
    { @"preferences", run_preferences, NULL },
};

/*
 * on_settings_install — see settings_window.h.
 */
void
on_settings_install(NotesLibrary *lib)
{
    on_library_add_commands(settings_handlers, sizeof settings_handlers / sizeof *settings_handlers);
}
