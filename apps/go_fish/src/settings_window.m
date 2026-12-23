/* settings_window.m — Settings. */

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "backend.h"
#import "hotkeys.h"
#import "overrides.h"
#import "prefs.h"
#import "settings_window.h"
#import "shared_ui.h"

gf_settings_window_controller *g_settings_controller = nil;

@implementation gf_settings_window_controller

/* ---- Helpers ---- */

- (void)
sync_override_ui_enabled
{
    BOOL on = (self.override_enable_check.state == NSControlStateValueOn);
    self.override_scroll_view.alphaValue = on ? 1.0 : 0.4;
    self.override_remove_btn.enabled     = on && (self.override_table.selectedRow >= 0);
    self.override_table.enabled          = on;
}

- (void)
save_override_rules
{
    [[NSUserDefaults standardUserDefaults]
        setObject:[self.override_data copy] forKey:@"OverrideRules"];
    gf_reload_override_rules();
}

/* ---- Construction and the public entry point ---- */

/*
 * init — the Settings window, the apps' one (shared_settings.h), with its
 * three sections: General, Behavior and Overrides.  Its controls are set
 * from the preferences each time it is shown (show_settings:).
 *
 * Output: the controller.
 */
- (instancetype)
init
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"general" label:@"General" symbol:@"gearshape"
                                                  colour:NSColor.systemBlueColor rows:[self general_rows]],
        [[shared_settings_section alloc] init_with_ident:@"behavior" label:@"Behavior" symbol:@"square.grid.2x2"
                                                  colour:NSColor.systemGreenColor rows:[self behavior_rows]],
        [[shared_settings_section alloc] init_with_ident:@"overrides" label:@"Overrides" symbol:@"character.cursor.ibeam"
                                                  colour:NSColor.systemPurpleColor rows:[self override_rows]],
    ]];
    return self;
}

- (void)
show_settings:(id)sender
{
    self.boot_check.state = gf_is_login_item_installed()
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.windowless_check.state = atomic_load(&g_show_windowless_apps)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.minimized_last_check.state = atomic_load(&g_minimized_last)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.tile_check.state = atomic_load(&g_show_tile_button)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.focus_check.state = atomic_load(&g_show_focus_button)
        ? NSControlStateValueOn : NSControlStateValueOff;
    [self.hotkey_popup selectItemAtIndex:gf_hotkey_modifier_index()];
    int cd = atomic_load(&g_quick_switch_delay_ms);
    [self.delay_popup selectItemAtIndex:(cd == 75) ? 0 : (cd == 150) ? 2 : 1];

    BOOL ov_on = atomic_load(&g_overrides_enabled) ? YES : NO;
    self.override_enable_check.state =
        ov_on ? NSControlStateValueOn : NSControlStateValueOff;
    NSArray *saved = [[NSUserDefaults standardUserDefaults]
        arrayForKey:@"OverrideRules"] ?: @[];
    self.override_data = [NSMutableArray arrayWithCapacity:saved.count];
    for (NSDictionary *d in saved)
        [self.override_data addObject:[d mutableCopy]];
    [self.override_table reloadData];
    [self sync_override_ui_enabled];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

/* ---- Sections ---- */

/*
 * popup_row — a label and a pop-up menu side by side.
 *
 * Inputs:
 *   label   — the text at the left
 *   options — the menu's items
 *   target  — the receiver of the menu's action
 *   action  — sent when an item is chosen
 *   popup   — set to the menu
 *
 * Output: the row.
 */
static NSView *
popup_row(NSString *label, NSArray<NSString *> *options, id target, SEL action, NSPopUpButton **popup)
{
    NSPopUpButton *menu = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [menu addItemsWithTitles:options];
    menu.target = target;
    menu.action = action;
    *popup = menu;
    NSStackView *row = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:label], menu]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    return row;
}

/*
 * general_rows — the General section: Start at boot.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
general_rows
{
    self.boot_check = [NSButton checkboxWithTitle:@"Start at boot" target:self action:@selector(toggle_boot:)];
    return @[self.boot_check,
             shared_ui_note(@"Adds go_fish to the Login Items in System Settings; it takes effect at the next login.",
                            shared_settings_text_w())];
}

/*
 * behavior_rows — the Behavior section: what the grid shows, the hotkey
 * and the quick-switch delay.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
behavior_rows
{
    self.windowless_check = [NSButton checkboxWithTitle:@"Show apps without windows"
                                                 target:self action:@selector(toggle_windowless:)];
    self.minimized_last_check = [NSButton checkboxWithTitle:@"Show minimized windows last in the grid"
                                                     target:self action:@selector(toggle_minimized_last:)];
    self.focus_check = [NSButton checkboxWithTitle:@"Show cascade button in grid"
                                            target:self action:@selector(toggle_focus_button:)];
    self.tile_check = [NSButton checkboxWithTitle:@"Show tile button in grid"
                                           target:self action:@selector(toggle_tile_button:)];
    NSPopUpButton *hotkey = nil;
    NSPopUpButton *delay  = nil;
    NSView *hotkey_row = popup_row(@"Hotkey:", @[@"Cmd+Tab (default)", @"Ctrl+Tab"],
                                   self, @selector(change_hotkey:), &hotkey);
    NSView *delay_row  = popup_row(@"Quick switch delay:", @[@"75 ms", @"100 ms (default)", @"150 ms"],
                                   self, @selector(change_delay:), &delay);
    self.hotkey_popup = hotkey;
    self.delay_popup  = delay;
    return @[self.windowless_check, self.minimized_last_check, self.focus_check, self.tile_check,
             hotkey_row, delay_row];
}

/*
 * override_rows — the Overrides section: the switch, the rules' table
 * (which takes the height the window is given), and the + and − buttons
 * under it.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
override_rows
{
    self.override_enable_check = [NSButton checkboxWithTitle:@"Enable window title overrides"
                                                      target:self action:@selector(toggle_overrides_enabled:)];

    NSTableView *tv = [[SharedTable alloc] initWithFrame:NSZeroRect];
    tv.usesAlternatingRowBackgroundColors = YES;
    tv.rowHeight  = 20;
    tv.dataSource = self;
    tv.delegate   = self;
    tv.doubleAction = @selector(table_double_clicked:);
    tv.target       = self;
    /* Last column auto-fills remaining width so the vertical scrollbar never clips columns. */
    tv.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;

    CGFloat col_widths[] = {160, 90, 140, 0};
    NSString *col_ids[]    = {@"matchString", @"matchType", @"displayName", @"iconPath"};
    NSString *col_titles[] = {@"Match String", @"Match Type", @"New Process Name", @"New Icon (double-click)"};
    col_widths[3] = MAX(40, shared_settings_text_w() - col_widths[0] - col_widths[1] - col_widths[2] - 3);

    for (int c = 0; c < 4; c++) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:col_ids[c]];
        col.title        = col_titles[c];
        col.width        = col_widths[c];
        col.minWidth     = 40;
        col.resizingMask = NSTableColumnUserResizingMask;
        if (c == 1) {
            NSPopUpButtonCell *pc = [[NSPopUpButtonCell alloc]
                initTextCell:@"" pullsDown:NO];
            [pc addItemWithTitle:@"Substring"];
            [pc addItemWithTitle:@"Exact"];
            pc.controlSize = NSControlSizeSmall;
            pc.font        = [NSFont systemFontOfSize:
                [NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
            pc.bordered  = NO;
            col.dataCell = pc;
        } else {
            NSTextFieldCell *tc = [[NSTextFieldCell alloc] initTextCell:@""];
            tc.editable   = (c != 3);
            tc.selectable = (c != 3);
            tc.font       = [NSFont systemFontOfSize:
                [NSFont systemFontSizeForControlSize:NSControlSizeSmall]];
            tc.lineBreakMode = NSLineBreakByTruncatingTail;
            col.dataCell     = tc;
        }
        [tv addTableColumn:col];
    }

    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    sv.hasVerticalScroller = YES;
    sv.autohidesScrollers  = YES;
    sv.borderType          = NSBezelBorder;
    sv.documentView        = tv;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [sv.heightAnchor constraintGreaterThanOrEqualToConstant:shared_look_settings_table_h].active = YES;
    [sv setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression + 1
                   forOrientation:NSLayoutConstraintOrientationVertical];
    self.override_scroll_view = sv;
    self.override_table       = tv;

    NSButton *add_btn = [NSButton buttonWithTitle:@"+" target:self action:@selector(add_override_rule:)];
    add_btn.bezelStyle = NSBezelStyleSmallSquare;
    self.override_remove_btn = [NSButton buttonWithTitle:@"\u2212" target:self action:@selector(remove_override_rule:)];
    self.override_remove_btn.bezelStyle = NSBezelStyleSmallSquare;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[add_btn, self.override_remove_btn]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.spacing     = 4;

    return @[self.override_enable_check, sv, buttons];
}

/* ---- NSTableViewDataSource ---- */

- (NSInteger)
numberOfRowsInTableView:(NSTableView *)tv
{
    return (NSInteger)self.override_data.count;
}

- (id)
tableView:(NSTableView *)tv
    objectValueForTableColumn:(NSTableColumn *)col
                          row:(NSInteger)row
{
    NSMutableDictionary *rule = self.override_data[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"])
        return [rule[@"matchType"] isEqualToString:@"exact"] ? @1 : @0;
    if ([ident isEqualToString:@"iconPath"]) {
        NSString *path = rule[@"iconPath"] ?: @"";
        return path.length > 0 ? path.lastPathComponent : @"";
    }
    return rule[ident] ?: @"";
}

- (void)
tableView:(NSTableView *)tv
   setObjectValue:(id)obj
   forTableColumn:(NSTableColumn *)col
              row:(NSInteger)row
{
    if (row < 0 || row >= (NSInteger)self.override_data.count) return;
    NSMutableDictionary *rule = self.override_data[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"]) {
        rule[@"matchType"] = ([obj integerValue] == 1) ? @"exact" : @"substring";
    } else if (![ident isEqualToString:@"iconPath"]) {
        rule[ident] = obj ?: @"";
    }
    [self save_override_rules];
}

/* ---- NSTableViewDelegate ---- */

- (BOOL)
tableView:(NSTableView *)tv shouldEditTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
    if ([col.identifier isEqualToString:@"iconPath"]) return NO;
    if ([col.identifier isEqualToString:@"matchType"]) return YES;
    /* Text columns only edit when explicitly triggered from double-click. */
    if (self.allow_next_edit) { self.allow_next_edit = NO; return YES; }
    return NO;
}

- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    BOOL on  = (self.override_enable_check.state == NSControlStateValueOn);
    BOOL sel = (self.override_table.selectedRow >= 0);
    self.override_remove_btn.enabled = on && sel;
}

/* ---- Override CRUD ---- */

- (void)
toggle_overrides_enabled:(NSButton *)sender
{
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&g_overrides_enabled, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"OverridesEnabled"];
    gf_reload_override_rules();
    [self sync_override_ui_enabled];
}

- (void)
add_override_rule:(id)sender
{
    [self.override_data addObject:[@{
        @"matchString": @"",
        @"matchType":   @"substring",
        @"displayName": @"",
        @"iconPath":    @""
    } mutableCopy]];
    [self.override_table reloadData];
    NSInteger new_row = (NSInteger)self.override_data.count - 1;
    [self.override_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)new_row]
                     byExtendingSelection:NO];
    [self.override_table scrollRowToVisible:new_row];
    [self save_override_rules];
    [self sync_override_ui_enabled];
}

- (void)
remove_override_rule:(id)sender
{
    NSInteger row = self.override_table.selectedRow;
    if (row < 0 || row >= (NSInteger)self.override_data.count) return;
    [self.override_data removeObjectAtIndex:(NSUInteger)row];
    [self.override_table reloadData];
    [self save_override_rules];
    [self sync_override_ui_enabled];
}

- (void)
table_double_clicked:(NSTableView *)tv
{
    NSInteger col = tv.clickedColumn;
    NSInteger row = tv.clickedRow;
    if (col < 0 || row < 0) return;
    if (self.override_enable_check.state != NSControlStateValueOn) return;
    NSString *ident = [tv.tableColumns[col] identifier];
    if ([ident isEqualToString:@"iconPath"]) {
        [self set_override_icon:tv];
    } else if (![ident isEqualToString:@"matchType"]) {
        /* Text column — open the cell editor. */
        self.allow_next_edit = YES;
        [tv editColumn:col row:row withEvent:nil select:YES];
    }
    /* matchType: popup cell handles its own click tracking; no action needed here. */
}

- (void)
set_override_icon:(id)sender
{
    NSInteger row = self.override_table.selectedRow;
    if (row < 0 || row >= (NSInteger)self.override_data.count) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.title = @"Choose Icon";
    panel.allowedFileTypes = @[@"icns", @"ico", @"png"];
    panel.allowsMultipleSelection = NO;
    panel.canChooseDirectories    = NO;
    [panel beginSheetModalForWindow:self.window
                  completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSString *path = panel.URL.path;
        if (!path) return;
        self.override_data[(NSUInteger)row][@"iconPath"] = path;
        [self.override_table reloadData];
        [self save_override_rules];
    }];
}

/* ---- Existing settings actions ---- */

- (void)
toggle_boot:(NSButton *)sender
{
    BOOL on = (sender.state == NSControlStateValueOn);
    int rc = on ? gf_install_login_item() : gf_uninstall_login_item();
    if (rc != 0) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = on ? @"Couldn't add go_fish to Login Items."
                           : @"Couldn't remove go_fish from Login Items.";
        a.informativeText = @"See the go_fish stderr log for details.";
        [a runModal];
    }
    sender.state = gf_is_login_item_installed()
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)
toggle_windowless:(NSButton *)sender
{
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&g_show_windowless_apps, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowWindowlessApps"];
}

- (void)
toggle_minimized_last:(NSButton *)sender
{
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&g_minimized_last, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"MinimizedLast"];
}

- (void)
toggle_focus_button:(NSButton *)sender
{
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&g_show_focus_button, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowFocusButton"];
}

/*
 * toggle_tile_button: — show or hide the grid's ⊞ button, and remember the choice.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
toggle_tile_button:(NSButton *)sender
{
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&g_show_tile_button, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowTileButton"];
}

- (void)
change_hotkey:(NSPopUpButton *)sender
{
    int choice = (int)sender.indexOfSelectedItem;
    atomic_store(&g_hotkey_modifier, choice);
    [[NSUserDefaults standardUserDefaults] setInteger:choice forKey:@"HotkeyModifier"];
    gf_register_switch_hotkeys();
}

- (void)
change_delay:(NSPopUpButton *)sender
{
    int vals[] = {75, 100, 150};
    int ms = vals[(int)sender.indexOfSelectedItem];
    atomic_store(&g_quick_switch_delay_ms, ms);
    [[NSUserDefaults standardUserDefaults] setInteger:ms forKey:@"QuickSwitchDelayMs"];
}

@end
