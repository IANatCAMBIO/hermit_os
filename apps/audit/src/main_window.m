/*
 * main_window.m — Audit's window.
 */
#import "main_window.h"

#import "advisor.h"
#import "event_pane.h"
#import "evidence.h"
#import "finding_pane.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_progress.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

@interface main_window () <NSToolbarDelegate, NSSearchFieldDelegate>
@end

@implementation main_window {
    monitor *_monitor;
    finding_pane *_baseline, *_changes;
    BOOL _settled;                  /* which list to begin with */
    event_pane *_events;
    advisor *_advisor;
    shared_progress *_asking;       /* while Claude is asked */
    NSTextField *_detail;           /* under the baseline and the changes: about the selected one */
    NSUInteger _details;            /* evidence that comes too late is dropped */
    NSToolbarItemGroup *_views;
    NSSearchToolbarItem *_search;
    NSTextField *_status;
    NSTextField *_message;
    NSView *_ask;                   /* over the list: what to do, and the buttons */
    NSTextField *_ask_text;
    NSButton *_run, *_advise, *_approve;    /* on it, the first and last for their own lists */
    NSArray<NSLayoutConstraint *> *_list_tops;
    NSTextField *_nothing;          /* in the middle of an empty list */
}

/*
 * init_with_monitor: — see main_window.h.
 */
- (instancetype)
init_with_monitor:(monitor *)watcher
{
    NSWindow *window = [[shared_menu_bar_window alloc]
        initWithContentRect:NSMakeRect(0, 0, look_window_w, look_window_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _monitor = watcher;
    _advisor = [[advisor alloc] init];
    window.title = @AUDIT_APP_NAME;
    window.minSize = NSMakeSize(look_window_min_w, look_window_min_h);
    window.releasedWhenClosed = NO;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.delegate = self;
    [self build_layout];
    [self build_toolbar];
    [window center];
    window.frameAutosaveName = @"main";
    self.view_shown = window_view_baseline;
    return self;
}

/* ── Building ───────────────────────────────────────────────────────────── */

/*
 * build_layout — the lists, one over the other, the bar over them that says
 * what to do, the text on the selected item under them, and the status bar.
 */
- (void)
build_layout
{
    NSView *root = self.window.contentView;
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    NSStackView *buttons;
    __weak main_window *weak_self = self;

    _baseline = [[finding_pane alloc] init_for_changes:NO];
    _changes = [[finding_pane alloc] init_for_changes:YES];
    _events = [[event_pane alloc] init];
    _security = [[audit_view alloc] init_with_audit:[[security_audit alloc] init_with_monitor:_monitor
                                                                                      advisor:_advisor]];
    _security.audit.changed = ^{
        [weak_self show_state];
    };
    _approve = [NSButton buttonWithTitle:[_monitor approve_title] target:self action:@selector(approve_clicked:)];
    _advise = [NSButton buttonWithTitle:@"Ask Claude…" target:self action:@selector(advise)];
    _run = [NSButton buttonWithTitle:@"Run Audit" target:_security action:@selector(run)];
    buttons = [NSStackView stackViewWithViews:@[ _run, _advise, _approve ]];
    _run.toolTip = shared_command_tooltip(@"run-audit");
    _advise.toolTip = shared_command_tooltip(@"advise");
    _approve.toolTip = shared_command_tooltip(@"approve");
    _nothing = shared_ui_note(@"", look_window_min_w / 3);
    _nothing.alignment = NSTextAlignmentCenter;
    _nothing.translatesAutoresizingMaskIntoConstraints = NO;
    rule.boxType = NSBoxSeparator;
    _ask = [[NSView alloc] initWithFrame:NSZeroRect];
    _ask_text = [NSTextField labelWithString:@""];
    _ask_text.lineBreakMode = NSLineBreakByTruncatingTail;
    [_ask_text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *view in @[ _ask_text, buttons ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [_ask addSubview:view];
        [view.centerYAnchor constraintEqualToAnchor:_ask.centerYAnchor].active = YES;
    }
    shared_ui_use_ui_font(_ask);
    _detail = shared_ui_note(@"", 0);
    _detail.selectable = YES;
    _detail.maximumNumberOfLines = 0;
    _detail.translatesAutoresizingMaskIntoConstraints = NO;
    [_detail setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_detail setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationVertical];
    [root addSubview:_detail];
    for (NSView *view in @[ _baseline.view, _changes.view, _security.view, _events.view, _ask, rule, bar ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor].active = YES;
    }
    for (shared_list_pane *pane in @[ _baseline, _changes, _security.pane, _events ]) {
        pane.selection_changed = ^{
            [weak_self show_selected];
        };
    }
    _list_tops = @[ [_baseline.view.topAnchor constraintEqualToAnchor:root.topAnchor],
                    [_changes.view.topAnchor constraintEqualToAnchor:root.topAnchor],
                    [_security.view.topAnchor constraintEqualToAnchor:root.topAnchor],
                    [_events.view.topAnchor constraintEqualToAnchor:root.topAnchor] ];
    [NSLayoutConstraint activateConstraints:_list_tops];
    for (finding_pane *pane in @[ _baseline, _changes ]) {
        pane.activated = ^{
            [weak_self reveal];
        };
        [pane.view.bottomAnchor constraintEqualToAnchor:rule.topAnchor constant:-look_detail_h].active = YES;
    }
    [root addSubview:_nothing];
    _status = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentLeft);
    _message = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentRight);
    [_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [_security.view.bottomAnchor constraintEqualToAnchor:rule.topAnchor],
        [_events.view.bottomAnchor constraintEqualToAnchor:rule.topAnchor],
        [_detail.topAnchor constraintEqualToAnchor:_baseline.view.bottomAnchor constant:look_detail_inset],
        [_detail.bottomAnchor constraintLessThanOrEqualToAnchor:rule.topAnchor constant:-look_detail_inset],
        [_detail.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:look_detail_inset],
        [_detail.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-look_detail_inset],
        [_ask.topAnchor constraintEqualToAnchor:root.topAnchor],
        [_ask.heightAnchor constraintEqualToConstant:look_ask_h],
        [_ask_text.leadingAnchor constraintEqualToAnchor:_ask.leadingAnchor constant:look_ask_inset],
        [buttons.leadingAnchor constraintGreaterThanOrEqualToAnchor:_ask_text.trailingAnchor constant:look_ask_inset],
        [buttons.trailingAnchor constraintEqualToAnchor:_ask.trailingAnchor constant:-look_ask_inset],
        [rule.heightAnchor constraintEqualToConstant:1],
        [bar.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [bar.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [bar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [_status.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:shared_look_status_inset],
        [_message.leadingAnchor constraintGreaterThanOrEqualToAnchor:_status.trailingAnchor
                                                            constant:shared_look_status_inset],
        [_message.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-shared_look_status_inset],
        [_nothing.centerXAnchor constraintEqualToAnchor:_baseline.view.centerXAnchor],
        [_nothing.centerYAnchor constraintEqualToAnchor:_baseline.view.centerYAnchor],
    ]];
}

/*
 * build_toolbar — which list, and the search field.
 */
- (void)
build_toolbar
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"audit"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbarStyle = NSWindowToolbarStyleExpanded;
    self.window.toolbar = toolbar;
}

/*
 * toolbarDefaultItemIdentifiers: — the items, left to right.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"views", NSToolbarFlexibleSpaceItemIdentifier, @"search" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — one item.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — its identifier
 *   inserted — whether it goes in the toolbar
 *
 * Output: the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    if ([ident isEqualToString:@"views"]) {
        _views = [NSToolbarItemGroup groupWithItemIdentifier:ident titles:@[ @"Baseline", @"Changes", @"Activity", @"Findings" ]
                                               selectionMode:NSToolbarItemGroupSelectionModeSelectOne labels:nil
                                                      target:self action:@selector(view_chosen:)];
        _views.selectedIndex = _view_shown;
        return _views;
    }
    _search = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
    _search.searchField.delegate = self;
    _search.searchField.placeholderString = @"Search";
    [_search.searchField.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
    return _search;
}

/* ── Showing ────────────────────────────────────────────────────────────── */

/*
 * view_chosen: — another list was chosen in the toolbar.
 *
 * Inputs:
 *   sender — the group
 */
- (void)
view_chosen:(NSToolbarItemGroup *)sender
{
    self.view_shown = sender.selectedIndex;
}

/*
 * setView_shown: — show another list.
 *
 * Inputs:
 *   view — which
 */
- (void)
setView_shown:(window_view)view
{
    _view_shown = view;
    _views.selectedIndex = view;
    _security.view.hidden = view != window_view_findings;
    _baseline.view.hidden = view != window_view_baseline;
    _changes.view.hidden = view != window_view_changes;
    _events.view.hidden = view != window_view_activity;
    _detail.hidden = [self finding_pane] == nil;
    [self show_state];
}

/*
 * finding_pane — the list of findings shown.
 *
 * Output: the baseline's or the changes'; nil when it is another list.
 */
- (finding_pane *)
finding_pane
{
    return _view_shown == window_view_baseline ? _baseline : _view_shown == window_view_changes ? _changes : nil;
}

/*
 * pane — the list shown.
 *
 * Output: the pane.
 */
- (shared_list_pane *)
pane
{
    return [self finding_pane] ?: _view_shown == window_view_findings ? _security.pane : _events;
}

/*
 * show_state — see main_window.h.
 */
- (void)
show_state
{
    BOOL auditing = _view_shown == window_view_findings;
    NSString *watching = auditing ? @"" : [_monitor watching_text];
    NSDate *when = auditing ? _security.audit.ran_at : _monitor.checked_at;

    if (!_settled && _monitor.checked_at != nil && _monitor.state != monitor_checking) {
        _settled = YES;
        if (_monitor.state == monitor_changed && _view_shown == window_view_baseline) {
            self.view_shown = window_view_changes;
            return;
        }
    }
    [_security show];
    [_events show_rows:_monitor.events];
    _baseline.established = _monitor.approved_at != nil;
    /* What is shown last, for its count of what was flagged. */
    [_advisor fill:_monitor.findings];
    [_advisor fill:[self findings_shown]];
    [_baseline show_rows:_monitor.findings];
    [_changes show_rows:_monitor.findings];
    shared_ui_status_show(_status, auditing ? [_security summary] : [_monitor summary], NO);
    if (watching.length == 0 && when != nil) {
        watching = [(auditing ? @"Audited at " : @"Checked at ") stringByAppendingString:
            [NSDateFormatter localizedStringFromDate:when dateStyle:NSDateFormatterNoStyle
                                           timeStyle:NSDateFormatterShortStyle]];
    }
    shared_ui_status_show(_message, watching, NO);
    [self show_ask];
    [self show_selected];
    [self show_nothing];
}

/*
 * ask_text — what to do with the list shown.
 *
 * Output: the text; empty when there is nothing to do.
 */
- (NSString *)
ask_text
{
    NSString *flagged = _advisor.flagged == 0 ? nil : [NSString stringWithFormat:@"Claude flagged %@. ",
                                                       shared_list_count_text(_advisor.flagged, @"item")];
    NSString *text;

    if (_view_shown == window_view_findings) {
        return _security.audit.ran_at == nil
            ? @"An audit looks for weaknesses of this Mac, and at what changed since the baseline."
            : _security.audit.outdated
            ? @"Something changed on this Mac since the audit. Changes are up to date; run it again for the rest."
            : _security.audit.resolved.count > 0
            ? [@"Resolved since the audit before: " stringByAppendingString:
                  [_security.audit.resolved componentsJoinedByString:@"; "]]
            : @"Fix each finding, or make an exception of it if it is as it should be.";
    }
    if (![_monitor can_approve]) {
        return @"";
    }
    if (_view_shown == window_view_changes) {
        return _monitor.state != monitor_changed ? @""
            : flagged != nil
            ? [flagged stringByAppendingString:@"Look into them before you re-establish the baseline."]
            : @"If you made these changes, re-establish the baseline to accept them. If not, find out what did.";
    }
    if (_view_shown != window_view_baseline) {
        return @"";
    }
    if (_monitor.state == monitor_forged) {
        return @"The System Baseline was altered or removed. Look through the list, then establish it again.";
    }
    if (_monitor.approved_at == nil) {
        return flagged != nil
            ? [flagged stringByAppendingString:@"Look into them, then establish the System Baseline."]
            : @"This would be the System Baseline. Look through it, and establish it if all is as it should be.";
    }
    text = [@"Established on " stringByAppendingString:
        [NSDateFormatter localizedStringFromDate:_monitor.approved_at dateStyle:NSDateFormatterMediumStyle
                                       timeStyle:NSDateFormatterShortStyle]];
    return _monitor.state != monitor_changed ? text
        : [text stringByAppendingFormat:@". Not in it: %@ since.", shared_list_count_text(_monitor.changed_count, @"change")];
}

/*
 * show_ask — say over the list what to do with it, with the buttons for that.
 */
- (void)
show_ask
{
    BOOL auditing = _view_shown == window_view_findings;

    _ask_text.stringValue = [self ask_text];
    _ask_text.toolTip = _ask_text.stringValue;
    _ask.hidden = _ask_text.stringValue.length == 0;
    _run.hidden = !auditing;
    _run.enabled = [self can_run];
    _advise.enabled = [self can_advise];
    _approve.hidden = auditing;
    _approve.title = [_monitor approve_title];
    for (NSLayoutConstraint *top in _list_tops) {
        top.constant = _ask.hidden ? 0 : look_ask_h;
    }
}

/*
 * show_nothing — say in an empty list why it is empty.
 */
- (void)
show_nothing
{
    BOOL searching = [self pane].search.length > 0;

    _nothing.hidden = [self pane].rows.count > 0;
    if (_monitor.state == monitor_no_helper) {
        _nothing.stringValue = @"Audit’s helper is not running.\nAudit ▸ Check Setup… says what is missing.";
    } else if (searching) {
        _nothing.stringValue = @"Nothing matches the search.";
    } else if (_view_shown == window_view_findings) {
        _nothing.stringValue = _security.audit.busy ? @"Looking through this Mac…"
            : _security.audit.ran_at != nil ? @"The audit found nothing."
            : @"Click Run Audit.\nmacOS asks for an administrator’s password, to read what only root can.";
    } else {
        _nothing.stringValue = _view_shown == window_view_activity ? @"Nothing has happened yet."
            : _monitor.state == monitor_unapproved
            ? @"Establish the System Baseline first.\nFrom then on, changes to it are listed here."
            : [_monitor summary];
    }
}

/*
 * controlTextDidChange: — the search has been typed in.
 *
 * Inputs:
 *   note — the notification, from the search field
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    _baseline.search = _search.searchField.stringValue;
    _changes.search = _search.searchField.stringValue;
    _events.search = _search.searchField.stringValue;
    _security.pane.search = _search.searchField.stringValue;
    [self show_nothing];
}

/*
 * windowDidBecomeKey: — the window is in use: have the events for it.
 *
 * Inputs:
 *   note — not used
 */
- (void)
windowDidBecomeKey:(NSNotification *)note
{
    _monitor.keeps_events = YES;
    if (_monitor.state == monitor_no_helper) {
        [_monitor check];
    }
}

/*
 * windowWillClose: — it goes to the menu bar: let go of the events.
 *
 * Inputs:
 *   note — not used
 */
- (void)
windowWillClose:(NSNotification *)note
{
    _monitor.keeps_events = NO;
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * approve_clicked: — the button over the list.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
approve_clicked:(id)sender
{
    [self approve];
}

/*
 * approve — see main_window.h.
 */
- (void)
approve
{
    [_monitor approve:^(NSError *error) {
        if (error == nil) {
            shared_ui_status_show(self->_message, @"Baseline established", YES);
        } else if (error.code != NSUserCancelledError) {
            shared_ui_notice(self.window, @"The baseline was not established", error.localizedDescription, nil);
        }
    }];
}

/*
 * can_run — see main_window.h.
 */
- (BOOL)
can_run
{
    return !_security.audit.busy && _monitor.findings.count > 0;
}

/*
 * can_advise — see main_window.h.
 */
- (BOOL)
can_advise
{
    return _view_shown == window_view_findings ? [_security can_ask]
                                               : _asking == nil && [self findings_shown].count > 0;
}

/*
 * findings_shown — what belongs in the list shown, the search aside.
 *
 * Output: the findings; none when it is another list.
 */
- (NSArray<finding *> *)
findings_shown
{
    finding_pane *pane = [self finding_pane];
    NSMutableArray<finding *> *findings = [NSMutableArray array];

    for (finding *entry in _monitor.findings) {
        if ([pane wants:entry]) {
            [findings addObject:entry];
        }
    }
    return findings;
}

/*
 * advise — see main_window.h.
 */
- (void)
advise
{
    if (![self can_advise]) {
        return;
    }
    if (_view_shown == window_view_findings) {
        [_security ask];
        return;
    }
    shared_ui_confirm(self.window, @"Have Claude look through the list?",
                      @"Audit asks Claude Code, with your own account, what each item is and which deserve a closer "
                       "look. It takes about half a minute.\n\nSent to Claude: the items’ names and places, their "
                       "permissions and signers, and what startup items run. Not sent: what is in the files, and your "
                       "user name.\n\nThe answer is advice and can be wrong. It accepts nothing into the baseline.",
                      @"Ask Claude", NO, ^(BOOL confirmed) {
        if (confirmed && [self can_advise]) {
            [self ask_claude];
        }
    });
}

/*
 * ask_claude — ask, with a panel that can stop it, and show the answer.
 */
- (void)
ask_claude
{
    NSArray<finding *> *findings = [self findings_shown];
    finding_pane *pane = [self finding_pane];
    shared_progress *asking = [[shared_progress alloc] init_with_headline:@"Claude is looking through the list"
                                                                   symbol:@"sparkles"];

    _asking = asking;
    [asking show_over:self.window];
    [asking report:@"Finding out who signed what…" fraction:-1];
    [_advisor ask:findings stop:^BOOL{ return asking.cancelled; } progress:^(NSUInteger judged) {
        [asking report:[NSString stringWithFormat:@"%lu of %lu items", (unsigned long)judged,
                                                  (unsigned long)findings.count]
              fraction:(double)judged / findings.count];
    } done:^(NSString *problem) {
        BOOL stopped = asking.cancelled;

        [asking close];
        self->_asking = nil;
        [pane sort_by_advice];
        [self show_state];
        if (problem != nil && !stopped) {
            shared_ui_notice(self.window, @"Not every item was looked at", problem, nil);
        }
    }];
}

/*
 * detail_text — what there is to say about a finding.
 *
 * Inputs:
 *   entry    — the finding
 *   evidence — evidence_for's; "" before there is any
 *
 * Output: its name in bold, the advice, the evidence, and the value; also the
 *         one in the baseline when that is another.
 */
static NSAttributedString *
detail_text(finding *entry, NSString *evidence)
{
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    NSString *value = audit_plain_text(entry.current ?: @"It is gone.");

    if (entry.approved != nil && ![entry.approved isEqualToString:entry.current]) {
        value = [NSString stringWithFormat:@"Baseline: %@\nNow: %@", audit_plain_text(entry.approved), value];
    }

    for (NSString *line in @[ audit_plain_text(entry.name), entry.advice ?: @"", evidence, value ]) {
        BOOL first = text.length == 0;

        if (line.length > 0) {
            [text appendAttributedString:[[NSAttributedString alloc]
                initWithString:first ? line : [@"\n" stringByAppendingString:line]
                    attributes:@{
                        NSFontAttributeName : first ? [NSFont boldSystemFontOfSize:shared_look_ui_font]
                                                    : [NSFont systemFontOfSize:shared_look_ui_font],
                        NSForegroundColorAttributeName : first || line == entry.advice ? NSColor.labelColor
                                                                                       : NSColor.secondaryLabelColor,
                    }]];
        }
    }
    return text;
}

/*
 * show_detail — say under the list what there is to say about the selected
 * finding.
 */
- (void)
show_detail
{
    NSUInteger number = ++_details;
    finding *entry = [self finding_pane].selected.firstObject;

    if (entry == nil) {
        _detail.stringValue = @"Select an item to read more about it.";
        return;
    }
    _detail.attributedStringValue = detail_text(entry, @"");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL settled;
        NSString *evidence = evidence_for(entry, &settled);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (number == self->_details) {
                self->_detail.attributedStringValue = detail_text(entry, evidence);
            }
        });
    });
}

/*
 * show_selected — another row was selected: show what there is to say.
 */
- (void)
show_selected
{
    if (_view_shown == window_view_findings) {
        [_security show_selected];
    } else {
        [self show_detail];
    }
}

/*
 * selected_files — the files and apps selected.
 *
 * Output: their addresses.
 */
- (NSArray<NSURL *> *)
selected_files
{
    NSMutableArray<NSURL *> *files = [NSMutableArray array];

    if (_view_shown == window_view_activity) {
        return files;
    }
    if (_view_shown == window_view_findings) {
        for (issue *entry in _security.pane.selected) {
            if (entry.path != nil) {
                [files addObject:[NSURL fileURLWithPath:entry.path]];
            }
        }
        return files;
    }
    for (finding *entry in [self finding_pane].selected) {
        if ([entry.name hasPrefix:@"/"] && entry.current != nil) {
            [files addObject:[NSURL fileURLWithPath:audit_plain_text(entry.name)]];
        }
    }
    return files;
}

/*
 * can_reveal — see main_window.h.
 */
- (BOOL)
can_reveal
{
    return [self selected_files].count > 0;
}

/*
 * reveal — see main_window.h.
 */
- (void)
reveal
{
    shared_ui_open_in_files([self selected_files]);
}

/*
 * has_selection — see main_window.h.
 */
- (BOOL)
has_selection
{
    return [self pane].selected.count > 0;
}

/*
 * copy_details — see main_window.h.
 */
- (void)
copy_details
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    if (_view_shown == window_view_findings) {
        [lines addObject:[_security selected_text]];
    }
    for (id row in _view_shown == window_view_findings ? @[] : [self pane].selected) {
        if (_view_shown == window_view_activity) {
            audit_event *event = row;

            [lines addObject:[@[ event.when_text, event.title, event.program, event.detail ]
                                 componentsJoinedByString:@"\t"]];
        } else {
            finding *entry = row;

            [lines addObject:[NSString stringWithFormat:@"%@ %@\n  baseline: %@\n  now:      %@\n  advice:   %@", entry.kind,
                                                        entry.name, entry.approved ?: @"—", entry.current ?: @"—",
                                                        entry.advice ?: @"—"]];
        }
    }
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[lines componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
}

/*
 * search — see main_window.h.
 */
- (void)
search
{
    [_search beginSearchInteraction];
}

@end
