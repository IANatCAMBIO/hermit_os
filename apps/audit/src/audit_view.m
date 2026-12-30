/*
 * audit_view.m — the security audit in the window.
 */
#import "audit_view.h"

#import "shared_progress.h"
#import "shared_ui.h"

#include "look.h"

@implementation audit_view {
    NSTextView *_text;
    NSButton *_fix, *_except;
    shared_progress *_asking;           /* while Claude is asked */
}

/*
 * init_with_audit: — see audit_view.h.
 */
- (instancetype)
init_with_audit:(security_audit *)audit
{
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 0, look_window_w, look_window_h)];
    NSView *under = [[NSView alloc] initWithFrame:NSZeroRect];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSStackView *buttons;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    _audit = audit;
    _pane = [[audit_pane alloc] init];
    _view = split;
    _text = scroll.documentView;
    _text.editable = NO;
    _text.textContainerInset = NSMakeSize(look_detail_inset, look_detail_inset);
    scroll.drawsBackground = NO;
    _text.drawsBackground = NO;
    _fix = [NSButton buttonWithTitle:@"" target:self action:@selector(fix)];
    _except = [NSButton buttonWithTitle:@"" target:self action:@selector(except)];
    /* A hidden one leaves no gap. */
    buttons = [NSStackView stackViewWithViews:@[ _fix, _except ]];
    buttons.orientation = NSUserInterfaceLayoutOrientationVertical;
    buttons.spacing = look_detail_inset;
    for (NSView *view in @[ scroll, buttons ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [under addSubview:view];
    }
    shared_ui_use_ui_font(under);
    split.vertical = NO;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    [split addArrangedSubview:_pane.view];
    [split addArrangedSubview:under];
    [split setHoldingPriority:NSLayoutPriorityDefaultLow + 1 forSubviewAtIndex:1];
    [NSLayoutConstraint activateConstraints:@[
        [under.heightAnchor constraintGreaterThanOrEqualToConstant:look_issue_min_h],
        [_pane.view.heightAnchor constraintGreaterThanOrEqualToConstant:look_issue_min_h],
        [scroll.topAnchor constraintEqualToAnchor:under.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:under.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:under.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:buttons.leadingAnchor constant:-look_detail_inset],
        [buttons.topAnchor constraintEqualToAnchor:under.topAnchor constant:look_ask_inset],
        [buttons.trailingAnchor constraintEqualToAnchor:under.trailingAnchor constant:-look_ask_inset],
        [buttons.widthAnchor constraintEqualToConstant:look_issue_button_w],
        [_fix.widthAnchor constraintEqualToAnchor:buttons.widthAnchor],
        [_except.widthAnchor constraintEqualToAnchor:buttons.widthAnchor],
    ]];
    /* The lower half keeps its height as the window grows. */
    [split layoutSubtreeIfNeeded];
    [split setPosition:look_window_h - look_issue_h ofDividerAtIndex:0];
    return self;
}

/* ── Showing ────────────────────────────────────────────────────────────── */

/*
 * show — see audit_view.h.
 */
- (void)
show
{
    [_audit refresh];
    [_pane show_rows:_audit.issues];
    [self show_selected];
}

/*
 * parts — all about an issue: headings and what is under them.
 *
 * Inputs:
 *   entry — the issue
 *
 * Output: pairs of texts.
 */
static NSArray<NSArray<NSString *> *> *
parts(issue *entry)
{
    NSMutableArray<NSArray<NSString *> *> *all = [NSMutableArray array];
    static NSString *const unasked = @"Claude raised this but did not say more. Ask it again.";

    [all addObject:@[ @"What was found", entry.found ]];
    if (entry.carried) {
        [all addObject:@[ @"Not looked at this time",
                          @"The last audit could not look at this, so it stays as an earlier one found it." ]];
    }
    if (entry.since_baseline != nil) {
        [all addObject:@[ @"Changed since the baseline", entry.since_baseline ]];
    }
    if (entry.advice != nil) {
        [all addObject:@[ @"Claude’s view", entry.advice ]];
    }
    [all addObject:@[ @"Why it could be a problem", entry.why ?: unasked ]];
    [all addObject:@[ @"How to fix it", entry.fix ?: unasked ]];
    if (entry.cure != nil) {
        [all addObject:@[ [NSString stringWithFormat:@"What “%@” does", entry.cure.button],
                          entry.cure.kind == remedy_steps
                              ? [NSString stringWithFormat:@"%@\nThe command: %@", entry.cure.effect, entry.cure.subject]
                              : entry.cure.effect ]];
    }
    if (entry.excepted_at != nil) {
        [all addObject:@[ @"Exception", [@"Made by you on " stringByAppendingString:
            [NSDateFormatter localizedStringFromDate:entry.excepted_at dateStyle:NSDateFormatterMediumStyle
                                           timeStyle:NSDateFormatterShortStyle]] ]];
    }
    return all;
}

/*
 * styled — a line of text for the lower half.
 *
 * Inputs:
 *   text  — the line, without its end
 *   font  — its font
 *   above — the room over it
 *
 * Output: the line.
 */
static NSAttributedString *
styled(NSString *text, NSFont *font, CGFloat above)
{
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];

    style.paragraphSpacingBefore = above;
    return [[NSAttributedString alloc] initWithString:[text stringByAppendingString:@"\n"] attributes:@{
        NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.labelColor,
        NSParagraphStyleAttributeName : style,
    }];
}

/*
 * show_selected — see audit_view.h.
 */
- (void)
show_selected
{
    NSArray<issue *> *selected = _pane.selected;
    issue *entry = selected.count == 1 ? selected.firstObject : nil;
    NSFont *plain = [NSFont systemFontOfSize:shared_look_ui_font], *bold = [NSFont boldSystemFontOfSize:shared_look_ui_font];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    BOOL excepted = NO, some = [self can_except:&excepted];

    if (entry == nil) {
        [text appendAttributedString:styled(_audit.issues.count == 0 ? @"" : selected.count == 0
            ? @"Select a finding to read why it could be a problem and how to fix it."
            : shared_list_count_text(selected.count, @"finding"), plain, 0)];
    } else {
        [text appendAttributedString:styled([NSString stringWithFormat:@"%@ (%@)", entry.title,
            issue_severity_text(entry.severity).lowercaseString], [NSFont boldSystemFontOfSize:look_issue_title_font], 0)];
        for (NSArray<NSString *> *part in parts(entry)) {
            [text appendAttributedString:styled(part[0], bold, look_detail_inset)];
            [text appendAttributedString:styled(part[1], plain, 0)];
        }
    }
    /* Reading goes on where it was when the same is shown again. */
    if (![_text.textStorage isEqualToAttributedString:text]) {
        [_text.textStorage setAttributedString:text];
        [_text scrollPoint:NSZeroPoint];
    }
    _fix.hidden = entry.cure == nil;
    _fix.title = entry.cure.button ?: @"";
    _fix.enabled = [self can_fix];
    _except.hidden = !some;
    _except.title = excepted ? @"Remove Exception" : @"Make Exception";
}

/*
 * summary — see audit_view.h.
 */
- (NSString *)
summary
{
    NSUInteger excepted = _audit.issues.count - _audit.open_count;
    NSString *text;

    if (_audit.busy) {
        return @"Looking through this Mac…";
    }
    if (_audit.ran_at == nil) {
        return @"No audit was done since Audit was opened";
    }
    text = [shared_list_count_text(_audit.open_count, @"finding") stringByAppendingString:@" open"];
    return excepted == 0 ? text : [text stringByAppendingFormat:@", %@", shared_list_count_text(excepted, @"exception")];
}

/*
 * selected_text — see audit_view.h.
 */
- (NSString *)
selected_text
{
    NSMutableArray<NSString *> *texts = [NSMutableArray array];

    for (issue *entry in _pane.selected) {
        NSMutableString *text = [NSMutableString stringWithFormat:@"%@ (%@)", entry.title,
                                                                  issue_severity_text(entry.severity).lowercaseString];

        for (NSArray<NSString *> *part in parts(entry)) {
            [text appendFormat:@"\n\n%@\n%@", part[0], part[1]];
        }
        [texts addObject:text];
    }
    return [texts componentsJoinedByString:@"\n\n\n"];
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * tell:title: — say that something went wrong, if it did.
 *
 * Inputs:
 *   problem — what; nil for nothing
 *   title   — in short
 */
- (void)
tell:(NSString *)problem title:(NSString *)title
{
    if (problem != nil) {
        shared_ui_notice(self.view.window, title, problem, nil);
    }
}

/*
 * run — see audit_view.h.
 */
- (void)
run
{
    [_audit run:^(NSString *problem) {
        [self tell:problem title:@"Not everything could be looked at"];
    }];
}

/*
 * can_ask — see audit_view.h.
 */
- (BOOL)
can_ask
{
    return _asking == nil && !_audit.busy && _audit.ran_at != nil;
}

/*
 * ask — see audit_view.h.
 */
- (void)
ask
{
    if (![self can_ask]) {
        return;
    }
    shared_ui_confirm(self.view.window, @"Have Claude look at this audit?",
                      @"Audit asks Claude Code, with your own account, what each open finding means on this Mac, and to look "
                       "for more in the rest of the baseline. It takes about a minute.\n\nSent to Claude: what the "
                       "findings say, which includes lines of the hosts file, the sudo rules and the scheduled jobs; the "
                       "names of accounts and sign-in keys; and names, signers and permissions of the rest. What looks like a "
                       "password is hidden, but look through the scheduled jobs first if yours may hold one. Not sent: your "
                       "user name, the keys, and other files’ contents.\n\nThe answer is advice and can be "
                       "wrong. Claude changes nothing.",
                      @"Ask Claude", NO, ^(BOOL confirmed) {
        if (confirmed && [self can_ask]) {
            [self ask_claude];
        }
    });
}

/*
 * ask_claude — ask, with a panel that can stop it.
 */
- (void)
ask_claude
{
    shared_progress *asking = [[shared_progress alloc] init_with_headline:@"Claude is looking at the audit"
                                                                   symbol:@"sparkles"];

    _asking = asking;
    [asking show_over:self.view.window];
    [asking report:@"Reading what was found…" fraction:-1];
    [_audit ask:^BOOL{ return asking.cancelled; } progress:^(double part) {
        [asking report:part < 1 ? @"Reading what was found…" : @"Explaining what it added…" fraction:part < 1 ? part : -1];
    } done:^(NSString *problem) {
        BOOL stopped = asking.cancelled;

        [asking close];
        self->_asking = nil;
        self->_audit.changed();
        [self tell:stopped ? nil : problem title:@"Claude did not look at everything"];
    }];
}

/*
 * can_fix — see audit_view.h.
 */
- (BOOL)
can_fix
{
    NSArray<issue *> *selected = _pane.selected;

    return !_audit.busy && selected.count == 1 && selected.firstObject.cure != nil;
}

/*
 * fix — see audit_view.h.
 */
- (void)
fix
{
    issue *entry = _pane.selected.firstObject;
    remedy *cure = entry.cure;

    if (![self can_fix]) {
        return;
    }
    if (cure.kind == remedy_steps) {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:cure.subject forType:NSPasteboardTypeString];
        shared_ui_notice(self.view.window, @"The command was copied",
                         [NSString stringWithFormat:@"%@\n\n%@", cure.subject, cure.effect], nil);
        return;
    }
    if (cure.kind == remedy_open) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:cure.subject]];
        return;
    }
    shared_ui_confirm(self.view.window, [NSString stringWithFormat:@"%@?", cure.button],
                      [NSString stringWithFormat:@"%@\n\n%@", entry.title, cure.effect], cure.button, NO, ^(BOOL confirmed) {
        if (confirmed) {
            [self->_audit cure:entry done:^(NSString *problem) {
                [self tell:problem title:@"It is not fixed"];
            }];
        }
    });
}

/*
 * can_except — see audit_view.h.
 */
- (BOOL)
can_except:(BOOL *)excepted
{
    NSArray<issue *> *selected = _pane.selected;

    *excepted = selected.count > 0;
    for (issue *entry in selected) {
        *excepted = *excepted && entry.excepted_at != nil;
    }
    return selected.count > 0;
}

/*
 * except — see audit_view.h.
 */
- (void)
except
{
    BOOL excepted = NO;

    if ([self can_except:&excepted]) {
        [_audit except:_pane.selected on:!excepted done:^(NSString *problem) {
            [self tell:problem title:@"The exception was not saved"];
        }];
    }
}

@end
