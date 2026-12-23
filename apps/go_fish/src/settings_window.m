// settings_window.m — Settings.

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "backend.h"
#import "hotkeys.h"
#import "overrides.h"
#import "prefs.h"
#import "settings_window.h"
#import "shared_ui.h"

GFSettingsWindowController *gSettingsController = nil;

@implementation GFSettingsWindowController

// ---- Helpers ----

- (void)syncOverrideUIEnabled {
    BOOL on = (self.overrideEnableCheck.state == NSControlStateValueOn);
    self.overrideScrollView.alphaValue = on ? 1.0 : 0.4;
    self.overrideRemoveBtn.enabled     = on && (self.overrideTable.selectedRow >= 0);
    self.overrideTable.enabled         = on;
}

- (void)saveOverrideRules {
    [[NSUserDefaults standardUserDefaults]
        setObject:[self.overrideData copy] forKey:@"OverrideRules"];
    gf_reloadOverrideRules();
}

// ---- Construction and the public entry point ----

/*
 * init — the Settings window, the apps' one (shared_settings.h), with its
 * three sections: General, Behavior and Overrides.  Its controls are set
 * from the preferences each time it is shown (showSettings:).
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

- (void)showSettings:(id)sender {
    self.bootCheck.state = gf_isLoginItemInstalled()
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.windowlessCheck.state = atomic_load(&gShowWindowlessApps)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.minimizedLastCheck.state = atomic_load(&gMinimizedLast)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.tileCheck.state = atomic_load(&gShowTileButton)
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.focusCheck.state = atomic_load(&gShowFocusButton)
        ? NSControlStateValueOn : NSControlStateValueOff;
    [self.hotkeyPopup selectItemAtIndex:gf_hotkey_modifier_index()];
    int cd = atomic_load(&gQuickSwitchDelayMs);
    [self.delayPopup selectItemAtIndex:(cd == 75) ? 0 : (cd == 150) ? 2 : 1];

    BOOL ovOn = atomic_load(&gOverridesEnabled) ? YES : NO;
    self.overrideEnableCheck.state =
        ovOn ? NSControlStateValueOn : NSControlStateValueOff;
    NSArray *saved = [[NSUserDefaults standardUserDefaults]
        arrayForKey:@"OverrideRules"] ?: @[];
    self.overrideData = [NSMutableArray arrayWithCapacity:saved.count];
    for (NSDictionary *d in saved)
        [self.overrideData addObject:[d mutableCopy]];
    [self.overrideTable reloadData];
    [self syncOverrideUIEnabled];

    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

// ---- Sections ----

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
    self.bootCheck = [NSButton checkboxWithTitle:@"Start at boot" target:self action:@selector(toggleBoot:)];
    return @[self.bootCheck,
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
    self.windowlessCheck = [NSButton checkboxWithTitle:@"Show apps without windows"
                                                target:self action:@selector(toggleWindowless:)];
    self.minimizedLastCheck = [NSButton checkboxWithTitle:@"Show minimized windows last in the grid"
                                                   target:self action:@selector(toggleMinimizedLast:)];
    self.focusCheck = [NSButton checkboxWithTitle:@"Show cascade button in grid"
                                           target:self action:@selector(toggleFocusButton:)];
    self.tileCheck = [NSButton checkboxWithTitle:@"Show tile button in grid"
                                          target:self action:@selector(toggleTileButton:)];
    NSPopUpButton *hotkey = nil;
    NSPopUpButton *delay  = nil;
    NSView *hotkey_row = popup_row(@"Hotkey:", @[@"Cmd+Tab (default)", @"Ctrl+Tab"],
                                   self, @selector(changeHotkey:), &hotkey);
    NSView *delay_row  = popup_row(@"Quick switch delay:", @[@"75 ms", @"100 ms (default)", @"150 ms"],
                                   self, @selector(changeDelay:), &delay);
    self.hotkeyPopup = hotkey;
    self.delayPopup  = delay;
    return @[self.windowlessCheck, self.minimizedLastCheck, self.focusCheck, self.tileCheck,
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
    self.overrideEnableCheck = [NSButton checkboxWithTitle:@"Enable window title overrides"
                                                    target:self action:@selector(toggleOverridesEnabled:)];

    NSTableView *tv = [[SharedTable alloc] initWithFrame:NSZeroRect];
    tv.usesAlternatingRowBackgroundColors = YES;
    tv.rowHeight  = 20;
    tv.dataSource = self;
    tv.delegate   = self;
    tv.doubleAction = @selector(tableDoubleClicked:);
    tv.target       = self;
    // Last column auto-fills remaining width so the vertical scrollbar never clips columns.
    tv.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;

    CGFloat colWidths[] = {160, 90, 140, 0};
    NSString *colIDs[]    = {@"matchString", @"matchType", @"displayName", @"iconPath"};
    NSString *colTitles[] = {@"Match String", @"Match Type", @"New Process Name", @"New Icon (double-click)"};
    colWidths[3] = MAX(40, shared_settings_text_w() - colWidths[0] - colWidths[1] - colWidths[2] - 3);

    for (int c = 0; c < 4; c++) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:colIDs[c]];
        col.title        = colTitles[c];
        col.width        = colWidths[c];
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
            pc.bordered    = NO;
            col.dataCell   = pc;
        } else {
            NSTextFieldCell *tc = [[NSTextFieldCell alloc] initTextCell:@""];
            tc.editable      = (c != 3);
            tc.selectable    = (c != 3);
            tc.font          = [NSFont systemFontOfSize:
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
    self.overrideScrollView = sv;
    self.overrideTable      = tv;

    NSButton *addBtn = [NSButton buttonWithTitle:@"+" target:self action:@selector(addOverrideRule:)];
    addBtn.bezelStyle = NSBezelStyleSmallSquare;
    self.overrideRemoveBtn = [NSButton buttonWithTitle:@"\u2212" target:self action:@selector(removeOverrideRule:)];
    self.overrideRemoveBtn.bezelStyle = NSBezelStyleSmallSquare;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[addBtn, self.overrideRemoveBtn]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.spacing     = 4;

    return @[self.overrideEnableCheck, sv, buttons];
}

// ---- NSTableViewDataSource ----

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv {
    return (NSInteger)self.overrideData.count;
}

- (id)tableView:(NSTableView *)tv
    objectValueForTableColumn:(NSTableColumn *)col
                          row:(NSInteger)row {
    NSMutableDictionary *rule = self.overrideData[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"])
        return [rule[@"matchType"] isEqualToString:@"exact"] ? @1 : @0;
    if ([ident isEqualToString:@"iconPath"]) {
        NSString *path = rule[@"iconPath"] ?: @"";
        return path.length > 0 ? path.lastPathComponent : @"";
    }
    return rule[ident] ?: @"";
}

- (void)tableView:(NSTableView *)tv
   setObjectValue:(id)obj
   forTableColumn:(NSTableColumn *)col
              row:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
    NSMutableDictionary *rule = self.overrideData[(NSUInteger)row];
    NSString *ident = col.identifier;
    if ([ident isEqualToString:@"matchType"]) {
        rule[@"matchType"] = ([obj integerValue] == 1) ? @"exact" : @"substring";
    } else if (![ident isEqualToString:@"iconPath"]) {
        rule[ident] = obj ?: @"";
    }
    [self saveOverrideRules];
}

// ---- NSTableViewDelegate ----

- (BOOL)tableView:(NSTableView *)tv shouldEditTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    if ([col.identifier isEqualToString:@"iconPath"]) return NO;
    if ([col.identifier isEqualToString:@"matchType"]) return YES;
    // Text columns only edit when explicitly triggered from double-click.
    if (self.allowNextEdit) { self.allowNextEdit = NO; return YES; }
    return NO;
}

- (void)tableViewSelectionDidChange:(NSNotification *)note {
    BOOL on  = (self.overrideEnableCheck.state == NSControlStateValueOn);
    BOOL sel = (self.overrideTable.selectedRow >= 0);
    self.overrideRemoveBtn.enabled = on && sel;
}

// ---- Override CRUD ----

- (void)toggleOverridesEnabled:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gOverridesEnabled, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"OverridesEnabled"];
    gf_reloadOverrideRules();
    [self syncOverrideUIEnabled];
}

- (void)addOverrideRule:(id)sender {
    [self.overrideData addObject:[@{
        @"matchString": @"",
        @"matchType":   @"substring",
        @"displayName": @"",
        @"iconPath":    @""
    } mutableCopy]];
    [self.overrideTable reloadData];
    NSInteger newRow = (NSInteger)self.overrideData.count - 1;
    [self.overrideTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)newRow]
                    byExtendingSelection:NO];
    [self.overrideTable scrollRowToVisible:newRow];
    [self saveOverrideRules];
    [self syncOverrideUIEnabled];
}

- (void)removeOverrideRule:(id)sender {
    NSInteger row = self.overrideTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
    [self.overrideData removeObjectAtIndex:(NSUInteger)row];
    [self.overrideTable reloadData];
    [self saveOverrideRules];
    [self syncOverrideUIEnabled];
}

- (void)tableDoubleClicked:(NSTableView *)tv {
    NSInteger col = tv.clickedColumn;
    NSInteger row = tv.clickedRow;
    if (col < 0 || row < 0) return;
    if (self.overrideEnableCheck.state != NSControlStateValueOn) return;
    NSString *ident = [tv.tableColumns[col] identifier];
    if ([ident isEqualToString:@"iconPath"]) {
        [self setOverrideIcon:tv];
    } else if (![ident isEqualToString:@"matchType"]) {
        // Text column — open the cell editor.
        self.allowNextEdit = YES;
        [tv editColumn:col row:row withEvent:nil select:YES];
    }
    // matchType: popup cell handles its own click tracking; no action needed here.
}

- (void)setOverrideIcon:(id)sender {
    NSInteger row = self.overrideTable.selectedRow;
    if (row < 0 || row >= (NSInteger)self.overrideData.count) return;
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
        self.overrideData[(NSUInteger)row][@"iconPath"] = path;
        [self.overrideTable reloadData];
        [self saveOverrideRules];
    }];
}

// ---- Existing settings actions ----

- (void)toggleBoot:(NSButton *)sender {
    BOOL on = (sender.state == NSControlStateValueOn);
    int rc = on ? gf_installLoginItem() : gf_uninstallLoginItem();
    if (rc != 0) {
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = on ? @"Couldn't add go_fish to Login Items."
                           : @"Couldn't remove go_fish from Login Items.";
        a.informativeText = @"See the go_fish stderr log for details.";
        [a runModal];
    }
    sender.state = gf_isLoginItemInstalled()
        ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)toggleWindowless:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowWindowlessApps, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowWindowlessApps"];
}

- (void)toggleMinimizedLast:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gMinimizedLast, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"MinimizedLast"];
}

- (void)toggleFocusButton:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowFocusButton, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowFocusButton"];
}

/*
 * toggleTileButton: — show or hide the grid's ⊞ button, and remember the choice.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)toggleTileButton:(NSButton *)sender {
    int next = (sender.state == NSControlStateValueOn) ? 1 : 0;
    atomic_store(&gShowTileButton, next);
    [[NSUserDefaults standardUserDefaults] setBool:(next ? YES : NO)
                                            forKey:@"ShowTileButton"];
}

- (void)changeHotkey:(NSPopUpButton *)sender {
    int choice = (int)sender.indexOfSelectedItem;
    atomic_store(&gHotkeyModifier, choice);
    [[NSUserDefaults standardUserDefaults] setInteger:choice forKey:@"HotkeyModifier"];
    gf_register_switch_hotkeys();
}

- (void)changeDelay:(NSPopUpButton *)sender {
    int vals[] = {75, 100, 150};
    int ms = vals[(int)sender.indexOfSelectedItem];
    atomic_store(&gQuickSwitchDelayMs, ms);
    [[NSUserDefaults standardUserDefaults] setInteger:ms forKey:@"QuickSwitchDelayMs"];
}

@end
