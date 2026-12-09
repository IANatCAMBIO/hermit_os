/*
 * cookies_pane.m — see cookies_pane.h.
 */

#import "cookies_pane.h"
#import "look.h"
#import "shared_tool_panel.h"

/* The table's columns.                                                     */
static NSString *const col_domain  = @"domain";
static NSString *const col_name    = @"name";
static NSString *const col_value   = @"value";
static NSString *const col_expires = @"expires";

/* How long a burst of cookie changes is let settle before the list is
 * reread: a page can set dozens as it loads.                               */
static const NSTimeInterval reread_delay = 0.5;

/*
 * bare_domain — a cookie's domain without the leading dot that marks one
 * for its subdomains too.
 *
 * Inputs:
 *   cookie — the cookie
 *
 * Output:
 *   the domain.
 */
static NSString *
bare_domain(NSHTTPCookie *cookie)
{
    return [cookie.domain hasPrefix:@"."] ? [cookie.domain substringFromIndex:1] : cookie.domain;
}

/*
 * expiry_text — when a cookie ends, as the list says it.
 *
 * Inputs:
 *   cookie — the cookie
 *
 * Output:
 *   a date, or "When the browser quits" for a session cookie.
 */
static NSString *
expiry_text(NSHTTPCookie *cookie)
{
    return cookie.sessionOnly || cookie.expiresDate == nil
           ? @"When the browser quits"
           : shared_ui_format_date((int64_t)cookie.expiresDate.timeIntervalSince1970, shared_ui_date_list);
}

@interface browser_cookies_pane ()
@property (nonatomic, strong) WKHTTPCookieStore *store;
@property (nonatomic, strong) NSSearchField *search;
@property (nonatomic, strong) NSTextField   *count_label;
@property (nonatomic, strong) SharedTable   *table;
@property (nonatomic, strong) NSButton      *remove_button;
@property (nonatomic, strong) NSButton      *remove_shown_button;
@property (nonatomic, strong) NSArray<NSHTTPCookie *> *all;     /* every cookie, sorted */
@property (nonatomic, strong) NSArray<NSHTTPCookie *> *shown;   /* those the search matches */
@end

@implementation browser_cookies_pane

/*
 * init — see cookies_pane.h.
 */
- (instancetype)
init
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store  = WKWebsiteDataStore.defaultDataStore.httpCookieStore;
    _search = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    _search.placeholderString = @"Search sites, names and values";
    _search.delegate = self;
    _search.translatesAutoresizingMaskIntoConstraints = NO;
    [_search.widthAnchor constraintEqualToConstant:browser_look_settings_field_w].active = YES;
    _count_label = [NSTextField labelWithString:@""];
    _count_label.textColor = NSColor.secondaryLabelColor;
    _count_label.translatesAutoresizingMaskIntoConstraints = NO;
    _table = browser_settings_table(self, NO, @[col_domain, @"Website", col_name, @"Name",
                                                col_value, @"Value", col_expires, @"Expires"]);
    _table.allowsMultipleSelection = YES;
    [_table tableColumnWithIdentifier:col_domain].width  = 150;
    [_table tableColumnWithIdentifier:col_name].width    = 100;
    [_table tableColumnWithIdentifier:col_value].width   = 130;
    [_table tableColumnWithIdentifier:col_expires].width = 110;
    _remove_button       = browser_small_button(@"Remove", self, @selector(remove_selected:));
    _remove_shown_button = browser_small_button(@"Remove All Shown", self, @selector(remove_shown:));
    _all   = @[];
    _shown = @[];
    [_store addObserver:self];
    return self;
}

/*
 * dealloc — stop watching the store.
 */
- (void)
dealloc
{
    [_store removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

/*
 * rows — see cookies_pane.h.
 */
- (NSArray<NSView *> *)
rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    NSStackView *search_row = [NSStackView stackViewWithViews:@[self.search, self.count_label]];
    search_row.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[self.remove_button, self.remove_shown_button]];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        shared_ui_note(@"The cookies sites have stored in this browser. Double-click one to see it in full. "
                       @"A private window’s cookies are its own and are not listed.", content_w),
        search_row,
        self.table.enclosingScrollView,
        buttons,
    ];
}

/*
 * refresh — see cookies_pane.h.
 */
- (void)
refresh
{
    if (self.table.window == nil) {
        return;
    }
    __weak browser_cookies_pane *weak_self = self;
    [self.store getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
        weak_self.all = [cookies sortedArrayUsingComparator:^NSComparisonResult(NSHTTPCookie *a, NSHTTPCookie *b) {
            NSComparisonResult by_domain = [bare_domain(a) caseInsensitiveCompare:bare_domain(b)];
            return by_domain != NSOrderedSame ? by_domain : [a.name compare:b.name];
        }];
        [weak_self apply_search];
    }];
}

/*
 * apply_search — the cookies the search matches (site, name or value,
 * case ignored; all of them for an empty search), into the table.
 */
- (void)
apply_search
{
    NSString *wanted = [self.search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSArray<NSHTTPCookie *> *selected = [self.shown objectsAtIndexes:
        [self.table.selectedRowIndexes indexesPassingTest:^BOOL(NSUInteger i, BOOL *stop) { return i < self.shown.count; }]];
    if (wanted.length == 0) {
        self.shown = self.all;
    } else {
        NSMutableArray<NSHTTPCookie *> *hits = [NSMutableArray array];
        for (NSHTTPCookie *cookie in self.all) {
            if ([cookie.domain localizedCaseInsensitiveContainsString:wanted]
                || [cookie.name localizedCaseInsensitiveContainsString:wanted]
                || [cookie.value localizedCaseInsensitiveContainsString:wanted]) {
                [hits addObject:cookie];
            }
        }
        self.shown = hits;
    }
    [self.table reloadData];
    NSMutableIndexSet *keep = [NSMutableIndexSet indexSet];
    for (NSHTTPCookie *cookie in selected) {
        NSUInteger i = [self.shown indexOfObject:cookie];
        if (i != NSNotFound) {
            [keep addIndex:i];
        }
    }
    [self.table selectRowIndexes:keep byExtendingSelection:NO];
    NSUInteger sites = [NSSet setWithArray:[self.shown valueForKeyPath:@"domain"]].count;
    self.count_label.stringValue = [NSString stringWithFormat:@"%lu cookie%@, %lu site%@",
                                    (unsigned long)self.shown.count, self.shown.count == 1 ? @"" : @"s",
                                    (unsigned long)sites, sites == 1 ? @"" : @"s"];
    self.remove_button.enabled       = self.table.selectedRowIndexes.count > 0;
    self.remove_shown_button.enabled = self.shown.count > 0;
}

/*
 * cookiesDidChangeInCookieStore: — the store changed: reread once the
 * burst settles.
 *
 * Inputs:
 *   store — the store (unused)
 */
- (void)
cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)store
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refresh) object:nil];
    [self performSelector:@selector(refresh) withObject:nil afterDelay:reread_delay];
}

/*
 * controlTextDidChange: — the search changed: filter as it is typed.
 *
 * Inputs:
 *   note — unused
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    [self apply_search];
}

/* ── Table ──────────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — the cookies the search matches.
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
 * tableView:viewForTableColumn:row: — a cookie's site, name, value or
 * expiry; the value's cell shows the whole value as its tooltip.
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
    NSTableCellView *cell   = browser_settings_text_cell(table, self);
    NSHTTPCookie    *cookie = (NSUInteger)row < self.shown.count ? self.shown[(NSUInteger)row] : nil;
    NSString *ident = column.identifier;
    NSString *text  = [ident isEqualToString:col_domain] ? bare_domain(cookie)
                    : [ident isEqualToString:col_name]   ? cookie.name
                    : [ident isEqualToString:col_value]  ? cookie.value
                    :                                      expiry_text(cookie);
    cell.textField.stringValue = text ?: @"";
    cell.toolTip = [ident isEqualToString:col_value] ? cookie.value : nil;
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

/*
 * row_activated: — a double-click: the cookie in full, its value
 * selectable, with Copy Value and Remove.
 *
 * Inputs:
 *   sender — the table
 */
- (void)
row_activated:(id)sender
{
    NSInteger row = self.table.clickedRow;
    if (row < 0 || (NSUInteger)row >= self.shown.count) {
        return;
    }
    NSHTTPCookie *cookie = self.shown[(NSUInteger)row];
    NSString *details = [NSString stringWithFormat:
        @"%@\n\nSite: %@\nPath: %@\nExpires: %@\nSecure: %@ · HTTP only: %@ · SameSite: %@",
        cookie.value, cookie.domain, cookie.path, expiry_text(cookie),
        cookie.secure ? @"yes" : @"no", cookie.HTTPOnly ? @"yes" : @"no", cookie.sameSitePolicy ?: @"none"];
    __weak browser_cookies_pane *weak_self = self;
    [SharedToolPanel show_message:cookie.name message:details symbol:@"list.bullet.rectangle"
                          buttons:@[@"Done", @"Copy Value", @"Remove"] destructive:2 over:self.table.window
                          handler:^(NSInteger index) {
        if (index == 1) {
            [NSPasteboard.generalPasteboard clearContents];
            [NSPasteboard.generalPasteboard setString:cookie.value forType:NSPasteboardTypeString];
        } else if (index == 2) {
            [weak_self remove:@[cookie]];
        }
    }];
}

/* ── Removing ───────────────────────────────────────────────────────────── */

/*
 * remove: — delete cookies from the store; the list follows when the
 * store says it changed.
 *
 * Inputs:
 *   cookies — the cookies
 */
- (void)
remove:(NSArray<NSHTTPCookie *> *)cookies
{
    for (NSHTTPCookie *cookie in cookies) {
        [self.store deleteCookie:cookie completionHandler:nil];
    }
}

/*
 * remove_selected: — Remove: the selected cookies.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
remove_selected:(id)sender
{
    [self remove:[self.shown objectsAtIndexes:self.table.selectedRowIndexes]];
    [self.table deselectAll:nil];
}

/*
 * remove_shown: — Remove All Shown, after asking: every cookie the search
 * matches (every cookie for an empty search).
 *
 * Inputs:
 *   sender — the button
 */
- (void)
remove_shown:(id)sender
{
    NSArray<NSHTTPCookie *> *doomed = self.shown;
    if (doomed.count == 0) {
        return;
    }
    __weak browser_cookies_pane *weak_self = self;
    shared_ui_confirm(self.table.window,
                      [NSString stringWithFormat:@"Remove %lu cookie%@?", (unsigned long)doomed.count, doomed.count == 1 ? @"" : @"s"],
                      @"Sites that relied on them will sign you out or forget your choices.", @"Remove", YES, ^(BOOL confirmed) {
        if (confirmed) {
            [weak_self remove:doomed];
        }
    });
}

@end
