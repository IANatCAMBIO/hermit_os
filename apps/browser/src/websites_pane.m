/*
 * websites_pane.m — see websites_pane.h.
 */

#import "websites_pane.h"
#import "look.h"
#import "shared_settings.h"

/* The table's columns.                                                     */
static NSString *const col_site    = @"site";
static NSString *const col_setting = @"setting";

/* What a kind of choice is kept as.                                        */
typedef enum {
    kind_permission,   /* a permission column: ask, allow, deny            */
    kind_zoom,         /* the zoom column: a percentage                     */
    kind_blocker,      /* the block_ads column: ads allowed or not          */
} kind_type;

/* The kinds, in the menu's order.                                          */
static const struct {
    NSString          *label;
    kind_type          type;
    browser_permission permission;   /* for kind_permission                 */
} kinds[] = {
    { @"Camera",          kind_permission, BROWSER_PERMISSION_CAMERA     },
    { @"Microphone",      kind_permission, BROWSER_PERMISSION_MICROPHONE },
    { @"Screen Sharing",  kind_permission, BROWSER_PERMISSION_SCREEN     },
    { @"Pop-up Windows",  kind_permission, BROWSER_PERMISSION_POPUPS     },
    { @"Page Zoom",       kind_zoom,       0                             },
    { @"Content Blocker", kind_blocker,    0                             },
};
#define KIND_COUNT (sizeof kinds / sizeof kinds[0])

/*
 * choice_values — the values a permission can be set to, in its menus'
 * order: a pop-up window cannot wait for an answer, so pop-ups are allowed
 * or blocked; the others may also ask.
 *
 * Inputs:
 *   p — the permission
 *
 * Output:
 *   SHARED_DB_SITE_ values.
 */
static NSArray<NSNumber *> *
choice_values(browser_permission p)
{
    return p == BROWSER_PERMISSION_POPUPS ? @[@(SHARED_DB_SITE_ALLOW), @(SHARED_DB_SITE_DENY)]
                                          : @[@(SHARED_DB_SITE_ASK), @(SHARED_DB_SITE_ALLOW), @(SHARED_DB_SITE_DENY)];
}

/*
 * choice_title — a permission value as its menus name it.
 *
 * Inputs:
 *   p     — the permission (pop-ups say Block for deny)
 *   value — SHARED_DB_SITE_ASK, _ALLOW or _DENY
 *
 * Output:
 *   the title.
 */
static NSString *
choice_title(browser_permission p, int value)
{
    return value == SHARED_DB_SITE_ASK   ? @"Ask"
         : value == SHARED_DB_SITE_ALLOW ? @"Allow"
         : p == BROWSER_PERMISSION_POPUPS ? @"Block" : @"Deny";
}

/*
 * fill_choices — set a pop-up's items to a permission's choices, the
 * value's selected.
 *
 * Inputs:
 *   popup — the pop-up
 *   p     — the permission
 *   value — the value to select
 */
static void
fill_choices(NSPopUpButton *popup, browser_permission p, int value)
{
    [popup removeAllItems];
    for (NSNumber *v in choice_values(p)) {
        [popup addItemWithTitle:choice_title(p, v.intValue)];
        popup.lastItem.tag = v.intValue;
    }
    [popup selectItemWithTag:value];
}

@interface browser_websites_pane ()
@property (nonatomic, strong) browser_context *context;
@property (nonatomic, strong) NSPopUpButton *kind_popup;
@property (nonatomic, strong) SharedTable   *table;
@property (nonatomic, strong) NSButton      *remove_button;
@property (nonatomic, strong) NSButton      *remove_all_button;
@property (nonatomic, strong) NSPopUpButton *default_popup;
@property (nonatomic, strong) NSTextField   *default_label;
@property (nonatomic, assign) browser_site_list sites;          /* every row of browser_site */
@property (nonatomic, strong) NSArray<NSNumber *> *shown;       /* indexes into sites with a choice of the chosen kind */
@end

@implementation browser_websites_pane

/*
 * init_with_context: — see websites_pane.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _context = context;
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    for (size_t i = 0; i < KIND_COUNT; i++) {
        [labels addObject:kinds[i].label];
    }
    _kind_popup        = browser_popup_button(labels, self, @selector(kind_changed:));
    _table             = browser_settings_table(self, NO, @[col_site, @"Website", col_setting, @"Setting"]);
    _table.allowsMultipleSelection = YES;
    [_table tableColumnWithIdentifier:col_setting].width = 140;
    _remove_button     = browser_small_button(@"Remove", self, @selector(remove_sites:));
    _remove_all_button = browser_small_button(@"Remove All", self, @selector(remove_all_sites:));
    _default_popup     = browser_popup_button(@[], self, @selector(default_changed:));
    _default_label     = [NSTextField labelWithString:@"When visiting other websites:"];
    _default_label.translatesAutoresizingMaskIntoConstraints = NO;
    _shown = @[];
    return self;
}

/*
 * dealloc — free the site list.
 */
- (void)
dealloc
{
    browser_site_list sites = _sites;
    browser_site_list_free(&sites);
}

/*
 * rows — see websites_pane.h.
 */
- (NSArray<NSView *> *)
rows
{
    CGFloat content_w = shared_settings_text_w();
    NSTextField *kind_label = [NSTextField labelWithString:@"Show:"];
    kind_label.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *kind_row = [NSStackView stackViewWithViews:@[kind_label, self.kind_popup]];
    kind_row.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[self.remove_button, self.remove_all_button]];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *default_row = [NSStackView stackViewWithViews:@[self.default_label, self.default_popup]];
    default_row.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        shared_ui_note(@"What each site may use. A site is listed once you answer its request with “Remember” ticked, "
                       @"zoom its pages, or allow its ads from the toolbar’s shield. Remove puts a site back on the default.",
                       content_w),
        kind_row,
        self.table.enclosingScrollView,
        buttons,
        default_row,
    ];
}

/*
 * kind — the chosen kind's index into kinds.
 */
- (size_t)
kind
{
    NSInteger i = self.kind_popup.indexOfSelectedItem;
    return i >= 0 && (size_t)i < KIND_COUNT ? (size_t)i : 0;
}

/*
 * has_choice:kind: — does a site have a choice of its own of a kind?
 *
 * Inputs:
 *   site — the row
 *   k    — the kind's index
 *
 * Output:
 *   YES when it differs from the default.
 */
static BOOL
has_choice(const browser_site *site, size_t k)
{
    switch (kinds[k].type) {
    case kind_permission: return site->permissions[kinds[k].permission] != SHARED_DB_SITE_DEFAULT;
    case kind_zoom:       return site->zoom != 100;
    case kind_blocker:    return site->block_ads == 0;
    }
    return NO;
}

/*
 * shown_hosts — the site of each table row.
 *
 * Output:
 *   the hosts, in the table's order.
 */
- (NSArray<NSString *> *)
shown_hosts
{
    NSMutableArray<NSString *> *hosts = [NSMutableArray array];
    for (NSUInteger row = 0; row < self.shown.count; row++) {
        const browser_site *site = [self site_at:(NSInteger)row];
        [hosts addObject:site != NULL ? browser_string(site->host) : @""];
    }
    return hosts;
}

/*
 * refresh — see websites_pane.h.
 */
- (void)
refresh
{
    NSArray<NSString *> *before = [self shown_hosts];
    browser_site_list sites = self.sites;
    browser_site_list_free(&sites);
    browser_store_sites(self.context.store, &sites, NULL);
    self.sites = sites;
    size_t k = [self kind];
    NSMutableArray<NSNumber *> *shown = [NSMutableArray array];
    for (size_t i = 0; i < sites.count; i++) {
        if (has_choice(&sites.items[i], k)) {
            [shown addObject:@(i)];
        }
    }
    self.shown = shown;
    shared_ui_reload_keeping_selection(self.table, before, [self shown_hosts]);
    BOOL permission = kinds[k].type == kind_permission;
    if (permission) {
        fill_choices(self.default_popup, kinds[k].permission,
                     browser_store_permission_default(self.context.store, kinds[k].permission));
    } else {
        [self.default_popup removeAllItems];
        [self.default_popup addItemWithTitle:kinds[k].type == kind_zoom ? @"100%" : @"Block ads (Content Blocking)"];
    }
    self.default_popup.enabled = permission;
    self.default_label.textColor = permission ? NSColor.labelColor : NSColor.disabledControlTextColor;
    self.remove_all_button.enabled = shown.count > 0;
    self.remove_button.enabled     = self.table.selectedRowIndexes.count > 0;
}

/*
 * site_at: — the row a table row shows.
 *
 * Inputs:
 *   row — the table row
 *
 * Output:
 *   the site, or NULL past the end.
 */
- (const browser_site *)
site_at:(NSInteger)row
{
    if (row < 0 || (NSUInteger)row >= self.shown.count) {
        return NULL;
    }
    size_t i = self.shown[(NSUInteger)row].unsignedIntegerValue;
    return i < self.sites.count ? &self.sites.items[i] : NULL;
}

/* ── Table ──────────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — the sites with a choice of the chosen kind.
 *
 * Inputs:
 *   table — the table (unused)
 *
 * Output:
 *   the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    return (NSInteger)self.shown.count;
}

/*
 * tableView:viewForTableColumn:row: — the site's name, and its choice: a
 * menu for a permission, text for a zoom or an ad allowance.
 *
 * Inputs:
 *   table  — the table
 *   column — the column
 *   row    — the row
 *
 * Output:
 *   the cell view.
 */
- (NSView *)
tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    const browser_site *site = [self site_at:row];
    size_t k = [self kind];
    if (site != NULL && [column.identifier isEqualToString:col_setting] && kinds[k].type == kind_permission) {
        NSPopUpButton *popup = [table makeViewWithIdentifier:col_setting owner:self];
        if (popup == nil) {
            popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
            popup.identifier  = col_setting;
            popup.controlSize = NSControlSizeSmall;
            popup.font        = [NSFont systemFontOfSize:shared_look_ui_font];
            popup.bordered    = NO;
            popup.target      = self;
            popup.action      = @selector(site_choice_changed:);
        }
        fill_choices(popup, kinds[k].permission, site->permissions[kinds[k].permission]);
        popup.tag = row;
        return popup;
    }
    NSTableCellView *cell = browser_settings_text_cell(table, self);
    NSString *text = @"";
    if (site != NULL && [column.identifier isEqualToString:col_site]) {
        text = browser_string(site->host);
    } else if (site != NULL) {
        text = kinds[k].type == kind_zoom ? [NSString stringWithFormat:@"%d%%", site->zoom] : @"Ads allowed";
    }
    cell.textField.stringValue = text;
    return cell;
}

/*
 * tableViewSelectionDidChange: — Remove follows the selection.
 *
 * Inputs:
 *   note — unused
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    self.remove_button.enabled = self.table.selectedRowIndexes.count > 0;
}

/*
 * tableView:shouldEditTableColumn:row: — no edits in place.
 */
- (BOOL)
tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return NO;
}

/* ── Actions ────────────────────────────────────────────────────────────── */

/*
 * kind_changed: — another kind was chosen: its sites and default.
 *
 * Inputs:
 *   sender — the menu
 */
- (void)
kind_changed:(id)sender
{
    [self.table deselectAll:nil];
    [self refresh];
}

/*
 * site_choice_changed: — a site's menu: store its new choice.
 *
 * Inputs:
 *   sender — the menu, its tag the row
 */
- (void)
site_choice_changed:(NSPopUpButton *)sender
{
    const browser_site *site = [self site_at:sender.tag];
    size_t k = [self kind];
    if (site == NULL || kinds[k].type != kind_permission) {
        return;
    }
    browser_store_site_set_permission(self.context.store, site->host, kinds[k].permission,
                                      (int)sender.selectedItem.tag, NULL);
    browser_store_touched();
}

/*
 * forget:kind: — put a site back on the default for a kind.
 *
 * Inputs:
 *   host — the site
 *   k    — the kind's index
 */
- (void)
forget:(NSString *)host kind:(size_t)k
{
    switch (kinds[k].type) {
    case kind_permission:
        browser_store_site_set_permission(self.context.store, host.UTF8String, kinds[k].permission,
                                          SHARED_DB_SITE_DEFAULT, NULL);
        break;
    case kind_zoom:
        browser_store_site_set_zoom(self.context.store, host.UTF8String, 100, NULL);
        break;
    case kind_blocker:
        [self.context.adblock set_host:host blocks:YES];
        break;
    }
}

/*
 * forget_rows: — put the sites at some table rows back on the default.
 *
 * Inputs:
 *   rows — the rows
 */
- (void)
forget_rows:(NSIndexSet *)rows
{
    size_t k = [self kind];
    NSMutableArray<NSString *> *hosts = [NSMutableArray array];
    [rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        const browser_site *site = [self site_at:(NSInteger)row];
        if (site != NULL) {
            [hosts addObject:browser_string(site->host)];
        }
    }];
    for (NSString *host in hosts) {
        [self forget:host kind:k];
    }
    [self.table deselectAll:nil];
    browser_store_touched();
}

/*
 * remove_sites: — Remove: the selected sites go back on the default.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
remove_sites:(id)sender
{
    [self forget_rows:self.table.selectedRowIndexes];
}

/*
 * remove_all_sites: — Remove All, after asking.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
remove_all_sites:(id)sender
{
    size_t k = [self kind];
    __weak browser_websites_pane *weak_self = self;
    shared_ui_confirm(self.table.window,
                      [NSString stringWithFormat:@"Remove every site’s %@ setting?", kinds[k].label.lowercaseString],
                      @"Each site then gets the default.", @"Remove All", YES, ^(BOOL confirmed) {
        if (confirmed) {
            [weak_self forget_rows:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, weak_self.shown.count)]];
        }
    });
}

/*
 * default_changed: — what every other site gets.
 *
 * Inputs:
 *   sender — the menu
 */
- (void)
default_changed:(NSPopUpButton *)sender
{
    size_t k = [self kind];
    if (kinds[k].type != kind_permission) {
        return;
    }
    browser_store_set_permission_default(self.context.store, kinds[k].permission, (int)sender.selectedItem.tag, NULL);
    browser_store_touched();
}

@end
