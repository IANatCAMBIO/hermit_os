/*
 * panes.m — the window's lists.
 */
#import "panes.h"

#import "app_prefs.h"
#import "backup.h"
#import "claude_paths.h"
#import "instances.h"
#import "session_history.h"
#import "shared_commands.h"
#import "shared_ui.h"
#import "usage_chart.h"
#import "work_time.h"

#include "look.h"

#define COUNT_OF(table) (sizeof(table) / sizeof((table)[0]))

/* ── Times ──────────────────────────────────────────────────────────────── */

/* The columns of how long a session or a day was worked on (work_time), and
 * the lengths they show; the records have first, last, active and span. */
#define ACTIVE_COLUMN { @"active", @"Time Active", @"active", 90, NO, NO, YES }
#define SPAN_COLUMN { @"span", @"Time Total", @"span", 90, NO, NO, YES }

/*
 * length_text — a length in one of those columns.
 *
 * Inputs:
 *   first  — the record's; 0 if its times are not known
 *   length — the length, in seconds
 *
 * Output: the text.
 */
static NSString *
length_text(int64_t first, int64_t length)
{
    return first > 0 ? time_text(length) : @"—";
}

/*
 * span_tip — the hover text of the time from first to last.
 *
 * Inputs:
 *   first, last — the record's
 *
 * Output: both moments; @"" if they are not known.
 */
static NSString *
span_tip(int64_t first, int64_t last)
{
    return first > 0 ? [NSString stringWithFormat:@"%@ to %@", shared_ui_format_date(first, shared_ui_date_list),
                                                  shared_ui_format_date(last, shared_ui_date_list)]
                     : @"";
}

/* ── Running ────────────────────────────────────────────────────────────── */

static const shared_list_column dashboard_columns[] = {
    { @"state", @"State", @"state", 80, YES, NO, NO },
    { @"name", @"Session", @"name", 120, YES, NO, NO },
    { @"activity", @"Doing", @"activity", 160, YES, YES, NO },
    { @"context", @"Context", @"context_tokens", 60, NO, NO, YES },
    { @"used", @"Used", @"used_tokens", 60, NO, NO, YES },
    { @"model", @"Model", @"model", 60, YES, NO, NO },
    { @"folder", @"Folder", @"folder", 100, YES, NO, NO },
};

@implementation dashboard_pane

/*
 * init — the pane; those that need the user come first.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    return [super init_with_columns:dashboard_columns count:COUNT_OF(dashboard_columns) sorted_by:@"state"
                               menu:@[ @"open", @"copy-id", @"reveal", shared_command_rule, @"quit-instance" ]];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(instance_record *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"state"]) {
        return [@"● " stringByAppendingString:instance_state_text(row.state)];
    }
    if ([ident isEqualToString:@"name"]) {
        return row.name;
    }
    if ([ident isEqualToString:@"activity"]) {
        return row.activity;
    }
    if ([ident isEqualToString:@"context"]) {
        return token_text(row.context_tokens);
    }
    if ([ident isEqualToString:@"used"]) {
        return token_text(row.used_tokens);
    }
    if ([ident isEqualToString:@"model"]) {
        return [row.model hasPrefix:@"claude-"] ? [row.model substringFromIndex:7] : row.model ?: @"";
    }
    return row.folder.stringByAbbreviatingWithTildeInPath;
}

/*
 * tip_for:column: — see shared_list_pane.h.  The token columns say what they count,
 * the name what else is known.
 */
- (NSString *)
tip_for:(instance_record *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"context"]) {
        return [NSString stringWithFormat:@"%lld tokens in the context window as of the last answer",
                                          row.context_tokens];
    }
    if ([ident isEqualToString:@"used"]) {
        return [NSString stringWithFormat:@"This session, without its subagents:\n%lld input\n%lld output\n"
                                           "%lld written to the cache\n%lld read from the cache (not counted here)",
                                          row.input_tokens, row.output_tokens, row.cache_write_tokens,
                                          row.cache_read_tokens];
    }
    if ([ident isEqualToString:@"name"]) {
        return [NSString stringWithFormat:@"%@\nSession %@\nProcess %d, started %@", row.name, row.session_id, row.pid,
                                          shared_ui_format_date(row.started, shared_ui_date_list)];
    }
    return [super tip_for:row column:ident];
}

/*
 * colour_for:column: — see shared_list_pane.h.
 */
- (NSColor *)
colour_for:(instance_record *)row column:(NSString *)ident
{
    if (![ident isEqualToString:@"state"]) {
        return row.state == instance_state_idle && [ident isEqualToString:@"activity"] ? NSColor.secondaryLabelColor
                                                                                       : NSColor.labelColor;
    }
    switch (row.state) {
    case instance_state_waiting:
        return NSColor.systemOrangeColor;
    case instance_state_busy:
        return NSColor.systemGreenColor;
    case instance_state_idle:
        return NSColor.secondaryLabelColor;
    }
    return NSColor.labelColor;
}

/*
 * summary — see panes.h.
 */
- (NSString *)
summary
{
    int64_t tokens = 0;
    NSUInteger busy = 0, waiting = 0;
    NSMutableString *text = [shared_list_count_text(self.all_rows.count, @"instance") mutableCopy];

    for (instance_record *row in self.all_rows) {
        tokens += row.context_tokens;
        busy += row.state == instance_state_busy;
        waiting += row.state == instance_state_waiting;
    }
    if (waiting > 0) {
        [text appendFormat:@", %lu waiting for you", (unsigned long)waiting];
    }
    if (busy > 0) {
        [text appendFormat:@", %lu busy", (unsigned long)busy];
    }
    if (tokens > 0) {
        [text appendFormat:@", %@ tokens in context", token_text(tokens)];
    }
    return text;
}

@end

/* ── Sessions ───────────────────────────────────────────────────────────── */

static const shared_list_column session_columns[] = {
    { @"title", @"Title", @"title", 160, YES, YES, NO },
    { @"folder", @"Folder", @"folder", 120, YES, NO, NO },
    { @"modified", @"Last Active", @"modified", 100, NO, NO, NO },
    ACTIVE_COLUMN,
    SPAN_COLUMN,
    { @"size", @"Size", @"size", 60, NO, NO, YES },
    { @"id", @"Session ID", @"session_id", 100, YES, NO, NO },
};

@implementation sessions_pane

/*
 * init — the pane, the latest session first.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    self = [super init_with_columns:session_columns count:COUNT_OF(session_columns) sorted_by:@"modified"
                               menu:@[ @"open", @"copy-id", @"reveal", shared_command_rule, @"trash" ]];
    if (self != nil) {
        _open_ids = [NSSet set];
    }
    return self;
}

/*
 * setOpen_ids: — see panes.h.
 */
- (void)
setOpen_ids:(NSSet<NSString *> *)ids
{
    if (![ids isEqualToSet:_open_ids]) {
        _open_ids = [ids copy];
        [self reshow];
    }
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(session_record *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"title"]) {
        return [self.open_ids containsObject:row.session_id] ? [@"● " stringByAppendingString:row.title] : row.title;
    }
    if ([ident isEqualToString:@"folder"]) {
        return row.folder.stringByAbbreviatingWithTildeInPath;
    }
    if ([ident isEqualToString:@"modified"]) {
        return shared_ui_format_date(row.modified, shared_ui_date_list);
    }
    if ([ident isEqualToString:@"active"]) {
        return length_text(row.first, row.active);
    }
    if ([ident isEqualToString:@"span"]) {
        return length_text(row.first, row.span);
    }
    if ([ident isEqualToString:@"size"]) {
        return shared_ui_format_bytes(row.size);
    }
    return row.session_id;
}

/*
 * tip_for:column: — see shared_list_pane.h.
 */
- (NSString *)
tip_for:(session_record *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"title"] && [self.open_ids containsObject:row.session_id]) {
        return [row.title stringByAppendingString:@"\nRunning now"];
    }
    if ([ident isEqualToString:@"span"]) {
        return span_tip(row.first, row.last);
    }
    return [super tip_for:row column:ident];
}

/*
 * summary — see panes.h.
 */
- (NSString *)
summary
{
    int64_t active = 0;

    for (session_record *row in self.rows) {
        active += row.active;
    }
    return [NSString stringWithFormat:@"%@, %@ active", shared_list_count_text(self.rows.count, @"session"),
                                      time_text(active)];
}

@end

/* ── Usage ──────────────────────────────────────────────────────────────── */

static const shared_list_column usage_columns[] = {
    { @"day", @"Day", @"date", 160, NO, YES, NO },
    { @"tokens", @"Tokens Used", @"tokens", 120, NO, NO, YES },
    ACTIVE_COLUMN,
    SPAN_COLUMN,
};

/* The numbers of days the graph can show. */
static const NSInteger chart_choices[] = { 7, 28 };

@implementation usage_pane {
    NSView *_view;
    NSPopUpButton *_choice;     /* how many days the graph shows: an item's tag */
    usage_chart *_chart;
}

/*
 * init — the pane, the latest day first: the graph under its title and the
 * choice of its days, and the list under it.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    self = [super init_with_columns:usage_columns count:COUNT_OF(usage_columns) sorted_by:@"day" menu:@[]];
    if (self == nil) {
        return nil;
    }

    NSView *list = [super view];
    NSTextField *title = shared_ui_heading(@"Tokens used per day");

    _view = [[NSView alloc] initWithFrame:NSZeroRect];
    _view.translatesAutoresizingMaskIntoConstraints = NO;
    _chart = [[usage_chart alloc] init];
    _choice = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _choice.target = self;
    _choice.action = @selector(days_chosen:);
    _choice.accessibilityLabel = @"Days in the graph";
    for (size_t i = 0; i < COUNT_OF(chart_choices); i++) {
        [_choice addItemWithTitle:[NSString stringWithFormat:@"Last %ld Days", (long)chart_choices[i]]];
        _choice.lastItem.tag = chart_choices[i];
    }
    /* A number that is no longer a choice leaves the first one selected. */
    [_choice selectItemWithTag:app_prefs_chart_days()];
    for (NSView *view in @[ title, _choice, _chart, list ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [_view addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_choice.topAnchor constraintEqualToAnchor:_view.topAnchor constant:look_chart_inset],
        [title.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor constant:look_chart_inset],
        [title.firstBaselineAnchor constraintEqualToAnchor:_choice.firstBaselineAnchor],
        [_choice.leadingAnchor constraintEqualToAnchor:title.trailingAnchor constant:look_chart_title_gap],
        [_chart.topAnchor constraintEqualToAnchor:_choice.bottomAnchor constant:look_chart_title_gap],
        [_chart.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor constant:look_chart_inset],
        [_chart.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor constant:-look_chart_inset],
        [list.topAnchor constraintEqualToAnchor:_chart.bottomAnchor constant:look_chart_inset],
        [list.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor],
        [list.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor],
        [list.bottomAnchor constraintEqualToAnchor:_view.bottomAnchor],
    ]];
    return self;
}

/*
 * view — see shared_list_pane.h.
 */
- (NSView *)
view
{
    return _view;
}

/*
 * show_chart — draw the days chosen, of all that are known.
 */
- (void)
show_chart
{
    _chart.days = usage_last_days(self.all_rows, NSDate.date, _choice.selectedTag);
}

/*
 * days_chosen: — show that many days, now and from now on.
 *
 * Inputs:
 *   sender — the menu
 */
- (void)
days_chosen:(id)sender
{
    app_prefs_set_chart_days(_choice.selectedTag);
    [self show_chart];
    if (self.days_changed != nil) {
        self.days_changed();
    }
}

/*
 * show_rows: — see shared_list_pane.h.  The graph shows its days whatever is
 * searched for in the list.
 */
- (void)
show_rows:(NSArray<usage_day *> *)rows
{
    [super show_rows:rows];
    [self show_chart];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(usage_day *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"day"]) {
        return shared_ui_format_date((int64_t)row.date.timeIntervalSince1970, @"EEEE, MMM d, yyyy");
    }
    if ([ident isEqualToString:@"tokens"]) {
        return token_exact_text(row.tokens);
    }
    return length_text(row.first, [ident isEqualToString:@"active"] ? row.active : row.span);
}

/*
 * tip_for:column: — see shared_list_pane.h.
 */
- (NSString *)
tip_for:(usage_day *)row column:(NSString *)ident
{
    return [ident isEqualToString:@"span"] ? span_tip(row.first, row.last) : [super tip_for:row column:ident];
}

/*
 * summary — see panes.h.
 */
- (NSString *)
summary
{
    int64_t tokens = 0, active = 0;

    for (usage_day *day in _chart.days) {
        tokens += day.tokens;
        active += day.active;
    }
    return [NSString stringWithFormat:@"%@ tokens and %@ active in the past %ld days, %@ kept",
                                      token_text(tokens), time_text(active), (long)_choice.selectedTag,
                                      shared_list_count_text(self.all_rows.count, @"day")];
}

@end

/* ── Context files ──────────────────────────────────────────────────────── */

static const shared_list_column context_columns[] = {
    { @"name", @"Name", @"name", 140, YES, YES, NO },
    { @"kind", @"Kind", @"kind_text", 80, YES, NO, NO },
    { @"location", @"Project", @"location", 120, YES, NO, NO },
    { @"modified", @"Modified", @"modified", 100, NO, NO, NO },
    { @"size", @"Size", @"size", 60, NO, NO, YES },
};

@implementation context_pane

/*
 * init — the pane, by project.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    self = [super init_with_columns:context_columns count:COUNT_OF(context_columns) sorted_by:@"location"
                               menu:@[ @"open", @"reveal", shared_command_rule, @"trash" ]];
    if (self != nil) {
        _kind = context_kind_count;
        _edited = [NSSet set];
    }
    return self;
}

/*
 * setKind: — see panes.h.
 */
- (void)
setKind:(context_kind)kind
{
    _kind = kind;
    [self reshow];
}

/*
 * setEdited: — see panes.h.
 */
- (void)
setEdited:(NSSet<NSString *> *)edited
{
    if (![edited isEqualToSet:_edited]) {
        _edited = [edited copy];
        [self reshow];
    }
}

/*
 * wants: — see shared_list_pane.h.
 */
- (BOOL)
wants:(context_file *)row
{
    return self.kind == context_kind_count || row.kind == self.kind;
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(context_file *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"name"]) {
        return [self.edited containsObject:row.path] ? [row.name stringByAppendingString:@" — edited"] : row.name;
    }
    if ([ident isEqualToString:@"kind"]) {
        return row.kind_text;
    }
    if ([ident isEqualToString:@"location"]) {
        return row.location;
    }
    if ([ident isEqualToString:@"modified"]) {
        return shared_ui_format_date(row.modified, shared_ui_date_list);
    }
    return shared_ui_format_bytes(row.size);
}

/*
 * tip_for:column: — see shared_list_pane.h.
 */
- (NSString *)
tip_for:(context_file *)row column:(NSString *)ident
{
    return [ident isEqualToString:@"name"] ? row.path.stringByAbbreviatingWithTildeInPath
                                           : [super tip_for:row column:ident];
}

@end

/* ── Backups ────────────────────────────────────────────────────────────── */

static const shared_list_column backup_columns[] = {
    { @"name", @"Archive", @"name", 200, YES, YES, NO },
    { @"modified", @"Made", @"modified", 120, NO, NO, NO },
    { @"size", @"Size", @"size", 80, NO, NO, YES },
};

@implementation backups_pane

/*
 * init — the pane, the latest archive first.
 *
 * Output: the pane.
 */
- (instancetype)
init
{
    return [super init_with_columns:backup_columns count:COUNT_OF(backup_columns) sorted_by:@"modified"
                               menu:@[ @"restore", @"reveal", shared_command_rule, @"trash" ]];
}

/*
 * text_for:column: — see shared_list_pane.h.
 */
- (NSString *)
text_for:(backup_archive *)row column:(NSString *)ident
{
    if ([ident isEqualToString:@"name"]) {
        return row.name;
    }
    return [ident isEqualToString:@"modified"] ? shared_ui_format_date(row.modified, shared_ui_date_list)
                                               : shared_ui_format_bytes(row.size);
}

@end
