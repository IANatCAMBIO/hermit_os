/*
 * ui_util.m — see ui_util.h.
 */

#import "ui_util.h"
#import "look.h"

#include "browser_paths.h"
#include "identity.h"

NSNotificationName const browser_store_changed_note = @"browser_store_changed";

/* Where Safari is, for its version (browser_installed_safari_version).     */
static NSString *const safari_path = @"/Applications/Safari.app";

/*
 * browser_installed_safari_version — see ui_util.h.
 */
NSString *
browser_installed_safari_version(void)
{
    NSString *version = [NSBundle bundleWithPath:safari_path].infoDictionary[@"CFBundleShortVersionString"];
    if ([version isKindOfClass:NSString.class] && version.length > 0) {
        return version;
    }
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    return [NSString stringWithFormat:@"%ld.%ld", (long)os.majorVersion, (long)os.minorVersion];
}

/*
 * browser_store_touched — see ui_util.h.
 */
void
browser_store_touched(void)
{
    [NSNotificationCenter.defaultCenter postNotificationName:browser_store_changed_note object:nil];
}

@implementation browser_context

/*
 * init_with_store: — see ui_util.h.
 */
- (instancetype)
init_with_store:(browser_store *)store
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store   = store;
    _adblock = [[browser_adblock alloc] init_with_store:store];
    _plugins = [[browser_plugins alloc] init_with_store:store];
    _autofill = [[browser_autofill alloc] init_with_store:store];
    _vault  = [[browser_vault alloc] init_with_store:store];
    char *dir = browser_data_subdir("favicons");
    _favicons = [[browser_favicons alloc] init_with_directory:browser_string(dir)];
    free(dir);
    _control = [[browser_control alloc] init_with_context:self];
    _safari_version = browser_installed_safari_version();
    return self;
}

/*
 * switch_on:fallback: — read an on/off setting.
 *
 * Inputs:
 *   key      — its BROWSER_SETTING_ name
 *   fallback — what it is while unset
 *
 * Output:
 *   YES when it is on.
 */
- (BOOL)
switch_on:(const char *)key fallback:(BOOL)fallback
{
    char *value = browser_store_setting(self.store, key, fallback ? "1" : "0");
    BOOL on = strcmp(value, "1") == 0;
    free(value);
    return on;
}

/*
 * set_switch:on: — write an on/off setting and tell every window.
 *
 * Inputs:
 *   key — its BROWSER_SETTING_ name
 *   on  — on or off
 */
- (void)
set_switch:(const char *)key on:(BOOL)on
{
    browser_store_set_setting(self.store, key, on ? "1" : "0", NULL);
    browser_store_touched();
}

/*
 * bookmarks_bar_shown — see ui_util.h.
 */
- (BOOL)
bookmarks_bar_shown
{
    return [self switch_on:BROWSER_SETTING_BOOKMARKS_BAR fallback:YES];
}

/*
 * setBookmarks_bar_shown: — see ui_util.h.
 */
- (void)
setBookmarks_bar_shown:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_BOOKMARKS_BAR on:on];
}

/*
 * url_in_title — see ui_util.h.
 */
- (BOOL)
url_in_title
{
    return [self switch_on:BROWSER_SETTING_URL_IN_TITLE fallback:NO];
}

/*
 * setUrl_in_title: — see ui_util.h.
 */
- (void)
setUrl_in_title:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_URL_IN_TITLE on:on];
}

/*
 * back_cache — see ui_util.h.
 */
- (BOOL)
back_cache
{
    return [self switch_on:BROWSER_SETTING_BACK_CACHE fallback:YES];
}

/*
 * setBack_cache: — see ui_util.h.
 */
- (void)
setBack_cache:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_BACK_CACHE on:on];
}

/*
 * connect_early — see ui_util.h.
 */
- (BOOL)
connect_early
{
    return [self switch_on:BROWSER_SETTING_CONNECT_EARLY fallback:NO];
}

/*
 * setConnect_early: — see ui_util.h.
 */
- (void)
setConnect_early:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_CONNECT_EARLY on:on];
}

/*
 * link_prefetch — see ui_util.h.
 */
- (BOOL)
link_prefetch
{
    return [self switch_on:BROWSER_SETTING_LINK_PREFETCH fallback:NO];
}

/*
 * setLink_prefetch: — see ui_util.h.
 */
- (void)
setLink_prefetch:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_LINK_PREFETCH on:on];
}

/*
 * speculation_rules — see ui_util.h.
 */
- (BOOL)
speculation_rules
{
    return [self switch_on:BROWSER_SETTING_SPECULATION fallback:NO];
}

/*
 * setSpeculation_rules: — see ui_util.h.
 */
- (void)
setSpeculation_rules:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_SPECULATION on:on];
}

/*
 * redirect_guard — see ui_util.h.
 */
- (BOOL)
redirect_guard
{
    return [self switch_on:BROWSER_SETTING_REDIRECTS fallback:YES];
}

/*
 * setRedirect_guard: — see ui_util.h.
 */
- (void)
setRedirect_guard:(BOOL)on
{
    [self set_switch:BROWSER_SETTING_REDIRECTS on:on];
}

/*
 * redirect_sites — see ui_util.h.
 */
- (NSDictionary<NSString *, NSNumber *> *)
redirect_sites
{
    char *value = browser_store_setting(self.store, BROWSER_SETTING_REDIRECT_SITES, "");
    NSMutableDictionary<NSString *, NSNumber *> *sites = [NSMutableDictionary dictionary];
    for (NSString *entry in [browser_string(value) componentsSeparatedByString:@","]) {
        if (entry.length > 1) {
            sites[[entry substringFromIndex:1]] = @([entry hasPrefix:@"+"]);
        }
    }
    free(value);
    return sites;
}

/*
 * setRedirect_sites: — see ui_util.h.
 */
- (void)
setRedirect_sites:(NSDictionary<NSString *, NSNumber *> *)sites
{
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    for (NSString *host in [sites.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [entries addObject:[sites[host].boolValue ? @"+" : @"-" stringByAppendingString:host]];
    }
    browser_store_set_setting(self.store, BROWSER_SETTING_REDIRECT_SITES,
                              entries.count > 0 ? [entries componentsJoinedByString:@","].UTF8String : NULL, NULL);
    browser_store_touched();
}

/*
 * toolbar_buttons — see ui_util.h.  Identifiers the table no longer has
 * are dropped.
 */
- (NSArray<NSString *> *)
toolbar_buttons
{
    char *value = browser_store_setting(self.store, BROWSER_SETTING_TOOLBAR, NULL);
    NSSet<NSString *> *chosen = value != NULL ? [NSSet setWithArray:[browser_string(value) componentsSeparatedByString:@","]] : nil;
    free(value);
    size_t count = 0;
    const browser_toolbar_button *buttons = browser_toolbar_buttons(&count);
    NSMutableArray<NSString *> *shown = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        if (chosen != nil ? [chosen containsObject:buttons[i].ident] : buttons[i].shown_by_default) {
            [shown addObject:buttons[i].ident];
        }
    }
    return shown;
}

/*
 * setToolbar_buttons: — see ui_util.h.
 */
- (void)
setToolbar_buttons:(NSArray<NSString *> *)idents
{
    browser_store_set_setting(self.store, BROWSER_SETTING_TOOLBAR,
                              idents != nil ? [idents componentsJoinedByString:@","].UTF8String : NULL, NULL);
    browser_store_touched();
}

@end

/* The toolbar's optional buttons (browser_toolbar_button).                  */
static const browser_toolbar_button toolbar_buttons[] = {
    { @"back",              @"Back",            YES },
    { @"forward",           @"Forward",         YES },
    { @"reload",            @"Reload",          YES },
    { @"content-blocker",   @"Content Blocker", YES },
    { @"reader-mode",       @"Reader",          NO  },
    { @"show-downloads",    @"Downloads",       YES },
    { @"show-library",      @"Library",         YES },
    { @"sort-tabs",         @"Sort Tabs",       NO  },
    { @"show-automation",   @"Automation",      YES },
};

const size_t browser_toolbar_leading_count = 3;

/* browser_toolbar_buttons — see ui_util.h.                                  */
const browser_toolbar_button *
browser_toolbar_buttons(size_t *count)
{
    *count = sizeof toolbar_buttons / sizeof *toolbar_buttons;
    return toolbar_buttons;
}

/* browser_string — see ui_util.h.                                           */
NSString *
browser_string(const char *text)
{
    if (text == NULL) {
        return @"";
    }
    return [NSString stringWithUTF8String:text]
        ?: [NSString stringWithCString:text encoding:NSISOLatin1StringEncoding]
        ?: @"";
}

/* browser_html_escape — see ui_util.h.                                      */
NSString *
browser_html_escape(NSString *text)
{
    return [[[text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"]
             stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"]
            stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
}

/* browser_form — see ui_util.h.                                             */
NSGridView *
browser_form(NSArray<NSString *> *labels, NSArray<NSView *> *controls)
{
    NSMutableArray<NSArray<NSView *> *> *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < labels.count && i < controls.count; i++) {
        NSTextField *label = [NSTextField labelWithString:labels[i]];
        label.font = [NSFont systemFontOfSize:shared_look_ui_font];
        [rows addObject:@[label, controls[i]]];
    }
    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    grid.rowSpacing    = shared_look_settings_row_gap;
    grid.columnSpacing = shared_look_settings_row_gap;
    grid.rowAlignment  = NSGridRowAlignmentFirstBaseline;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    return grid;
}

/* browser_in_new_tab — see ui_util.h.                                       */
BOOL
browser_in_new_tab(void)
{
    return (NSEvent.modifierFlags & NSEventModifierFlagCommand) != 0;
}

/* browser_http_status — see ui_util.h.                                      */
NSInteger
browser_http_status(NSURLResponse *response)
{
    return [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 200;
}

/* browser_table — see ui_util.h.                                            */
SharedTable *
browser_table(id<NSTableViewDataSource, NSTableViewDelegate> owner)
{
    SharedTable *table = [[SharedTable alloc] initWithFrame:NSZeroRect];
    table.dataSource   = owner;
    table.delegate     = owner;
    table.rowSizeStyle = NSTableViewRowSizeStyleDefault;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView        = table;
    scroll.hasVerticalScroller = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    return table;
}

NSString *const browser_settings_col_on = @"on";

/* browser_settings_table — see ui_util.h.                                   */
SharedTable *
browser_settings_table(id<NSTableViewDataSource, NSTableViewDelegate> owner, BOOL checkboxes, NSArray<NSString *> *columns)
{
    SharedTable *table = browser_table(owner);
    table.usesAlternatingRowBackgroundColors = YES;
    table.allowsColumnReordering = NO;
    table.target = owner;
    if ([owner respondsToSelector:@selector(row_activated:)]) {
        table.doubleAction = @selector(row_activated:);
    }
    if (checkboxes) {
        NSTableColumn *on = [[NSTableColumn alloc] initWithIdentifier:browser_settings_col_on];
        on.title        = @"";
        on.width        = shared_look_check_col_w;
        on.resizingMask = NSTableColumnNoResizing;
        [table addTableColumn:on];
    }
    for (NSUInteger i = 0; i + 1 < columns.count; i += 2) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:columns[i]];
        column.title        = columns[i + 1];
        column.width        = 120;
        column.minWidth     = 50;
        column.resizingMask = i == 0 ? NSTableColumnAutoresizingMask : NSTableColumnUserResizingMask;
        [table addTableColumn:column];
    }
    NSScrollView *scroll = table.enclosingScrollView;
    scroll.borderType = NSBezelBorder;
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:shared_look_settings_table_h].active = YES;
    [scroll setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression + 1 forOrientation:NSLayoutConstraintOrientationVertical];
    return table;
}

/* browser_settings_text_cell — see ui_util.h.                               */
NSTableCellView *
browser_settings_text_cell(NSTableView *table, id owner)
{
    NSTableCellView *cell = [table makeViewWithIdentifier:@"text" owner:owner];
    if (cell != nil) {
        return cell;
    }
    cell = [[NSTableCellView alloc] initWithFrame:NSZeroRect];
    cell.identifier = @"text";
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont systemFontOfSize:shared_look_ui_font];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:label];
    cell.textField = label;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:shared_look_cell_pad_h],
        [label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-shared_look_cell_pad_h],
        [label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    return cell;
}

/* browser_small_button — see ui_util.h.                                     */
NSButton *
browser_small_button(NSString *title, id target, SEL action)
{
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    return button;
}

/* browser_app_icon — see ui_util.h.                                         */
NSImage *
browser_app_icon(CGFloat size)
{
    return shared_ui_app_icon(@BROWSER_APP_ICON, size);
}

/* browser_popup_button — see ui_util.h.                                     */
NSPopUpButton *
browser_popup_button(NSArray<NSString *> *titles, id target, SEL action)
{
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [popup addItemsWithTitles:titles];
    popup.target      = target;
    popup.action      = action;
    popup.font        = [NSFont systemFontOfSize:shared_look_ui_font];
    popup.controlSize = NSControlSizeSmall;
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    return popup;
}

/* browser_text_field — see ui_util.h.                                       */
NSTextField *
browser_text_field(NSString *value, NSString *placeholder, CGFloat width)
{
    NSTextField *field = [NSTextField textFieldWithString:value ?: @""];
    field.placeholderString = placeholder;
    field.font              = [NSFont systemFontOfSize:shared_look_ui_font];
    field.controlSize       = NSControlSizeSmall;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field.widthAnchor constraintEqualToConstant:width].active = YES;
    return field;
}

/* browser_show_error — see ui_util.h.                                       */
void
browser_show_error(NSWindow *window, NSString *title, char *err)
{
    shared_ui_notice(window, title, err != NULL ? browser_string(err) : nil, nil);
    free(err);
}
