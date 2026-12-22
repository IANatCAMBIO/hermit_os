/*
 * automation_popover.m — see automation_popover.h.
 */

#import "automation_popover.h"

#import "control.h"
#import "look.h"
#import "shared_ui.h"
#import "ui_util.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include "http.h"

/*
 * entry_label — a log row's text: the request in the apps' text size, or
 * its details in the secondary colour; truncated in the middle, so a long
 * path or agent keeps both ends.
 *
 * Inputs:
 *   text      — the words
 *   secondary — YES for the details line
 *
 * Output:
 *   the label.
 */
static NSTextField *
entry_label(NSString *text, BOOL secondary)
{
    NSTextField *label = [NSTextField labelWithString:text];
    label.font          = [NSFont systemFontOfSize:shared_look_ui_font];
    label.textColor     = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    [label.widthAnchor constraintLessThanOrEqualToConstant:browser_look_automation_w].active = YES;
    return label;
}

/*
 * entry_row — one request: what it asked ("GET /tabs/3/outline") over
 * when, who, and the status when it failed, the line red then.
 *
 * Inputs:
 *   entry — the request
 *
 * Output:
 *   the row.
 */
static NSView *
entry_row(browser_control_entry *entry)
{
    static NSDateFormatter *format;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        format = [[NSDateFormatter alloc] init];
        format.dateStyle = NSDateFormatterNoStyle;
        format.timeStyle = NSDateFormatterMediumStyle;
    });
    BOOL failed = entry.status < 200 || entry.status >= 300;
    NSString *detail = [NSString stringWithFormat:@"%@ · %@", [format stringFromDate:entry.time], entry.agent];
    if (failed) {
        detail = [NSString stringWithFormat:@"%@ · %ld %s", detail, (long)entry.status, browser_http_reason((int)entry.status)];
    }
    NSTextField *request = entry_label([NSString stringWithFormat:@"%@ %@", entry.method, entry.path], NO);
    NSTextField *details = entry_label(detail, YES);
    if (failed) {
        details.textColor = NSColor.systemRedColor;
    }
    return shared_ui_vstack(@[request, details], 1.0);
}

@interface browser_automation_popover () <NSPopoverDelegate>
@property (nonatomic, weak)   browser_context *context;
@property (nonatomic, weak)   NSWindow *window;
@property (nonatomic, strong) NSSwitch *socket_switch;      /* the master switch, at the top right      */
@property (nonatomic, strong) NSTextField *socket_note;     /* what the switch's state means            */
@property (nonatomic, strong) NSStackView *rows;            /* the log, newest first                    */
@property (nonatomic, strong) NSStackView *sections;        /* everything, top to bottom: what is measured */
@property (nonatomic, strong) NSLayoutConstraint *rows_height;   /* the scroll view's: up to list_h     */
@property (nonatomic, strong) NSButton *export_link;
@property (nonatomic, strong) NSButton *clear_link;
@property (nonatomic, assign) BOOL refresh_pending;         /* a log refresh is scheduled (log_changed:) */
@end

@implementation browser_automation_popover

/*
 * init_with_context:window: — see automation_popover.h.
 */
- (instancetype)
init_with_context:(browser_context *)context window:(NSWindow *)window
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    self.context  = context;
    self.window   = window;
    self.behavior = NSPopoverBehaviorTransient;
    self.delegate = self;

    /* The master switch: the heading on the left, the switch at the far
     * right, the note under them. */
    NSTextField *heading = shared_ui_heading(@"Allow automation");
    self.socket_switch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.socket_switch.controlSize = NSControlSizeSmall;
    self.socket_switch.target      = self;
    self.socket_switch.action      = @selector(switch_toggled:);
    NSStackView *switch_row = [NSStackView stackViewWithViews:@[heading, shared_ui_spacer(), self.socket_switch]];
    switch_row.spacing = shared_look_tool_btn_gap;
    [switch_row.widthAnchor constraintEqualToConstant:browser_look_automation_w].active = YES;
    self.socket_note = shared_ui_note(@"", browser_look_automation_w);

    /* The log: rows in a flipped document view, so a short list sits at
     * the top and a long one scrolls from its newest. */
    self.rows = shared_ui_vstack(@[], browser_look_automation_row_gap);
    SharedFlippedView *document = [[SharedFlippedView alloc] initWithFrame:NSZeroRect];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    [document addSubview:self.rows];
    shared_ui_pin_edges(self.rows, document);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView        = document;
    scroll.drawsBackground     = NO;
    scroll.borderType          = NSNoBorder;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers  = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.rows_height = [scroll.heightAnchor constraintEqualToConstant:0.0];
    NSClipView *clip = scroll.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.widthAnchor constraintEqualToConstant:browser_look_automation_w], self.rows_height,
        [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [document.topAnchor constraintEqualToAnchor:clip.topAnchor],
    ]];

    /* The footer: Export at the leading edge, Clear at the trailing. */
    self.export_link = shared_ui_link(@"Export Log…", self, @selector(export_log:));
    self.export_link.toolTip = @"Save every automation request of this session to a .log file";
    self.clear_link  = shared_ui_link(@"Clear", self, @selector(clear:));
    self.clear_link.toolTip = @"Empty this list; Export still saves the whole session";
    NSStackView *footer = [NSStackView stackViewWithViews:@[self.export_link, shared_ui_spacer(), self.clear_link]];
    footer.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    [footer.widthAnchor constraintEqualToConstant:browser_look_automation_w].active = YES;

    self.sections = shared_ui_vstack(@[switch_row, self.socket_note, scroll, footer], browser_look_automation_gap);
    [self.sections setCustomSpacing:browser_look_automation_section_gap afterView:self.socket_note];
    [self.sections setCustomSpacing:browser_look_automation_section_gap afterView:scroll];
    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
    [content addSubview:self.sections];
    [NSLayoutConstraint activateConstraints:@[
        [self.sections.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:shared_look_tool_pad],
        [self.sections.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-shared_look_tool_pad],
        [self.sections.topAnchor constraintEqualToAnchor:content.topAnchor constant:shared_look_tool_pad],
        [self.sections.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-shared_look_tool_pad],
    ]];
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = content;
    self.contentViewController = controller;

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(log_changed:)
                                               name:browser_control_log_changed object:context.control];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(store_changed:)
                                               name:browser_store_changed_note object:nil];
    [self refresh_switch];
    [self refresh_log];
    return self;
}

/*
 * dealloc — stop observing.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * popoverDidShow: — nothing focused on opening: the window would ring the
 * switch as though tabbed to.  Tab still reaches it.
 *
 * Inputs:
 *   note — NSPopoverDidShowNotification (unused)
 */
- (void)
popoverDidShow:(NSNotification *)note
{
    [self.contentViewController.view.window makeFirstResponder:nil];
}

/*
 * refresh_switch — the switch and its note from the setting.
 */
- (void)
refresh_switch
{
    BOOL on = self.context.control.enabled;
    self.socket_switch.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    self.socket_note.stringValue = on
        ? @"Programs on this Mac, Claude Code among them, can drive Browser now. Each tab one acts on carries a red banner naming it."
        : @"No program can drive Browser. Switch this on while an agent helps you, and off again when it is done.";
}

/*
 * refresh_log — the list from the log: the newest browser_look_automation_shown
 * rows since the last Clear, newest first, or a note that there are none;
 * the scroll view as tall as the rows up to browser_look_automation_list_h;
 * the footer's links enabled when they have something to act on.  A shown
 * popover takes the new size.
 */
- (void)
refresh_log
{
    self.refresh_pending = NO;
    browser_control *control = self.context.control;
    NSArray<browser_control_entry *> *shown = control.shown_log;
    for (NSView *row in [self.rows.arrangedSubviews copy]) {
        [self.rows removeArrangedSubview:row];
        [row removeFromSuperview];
    }
    NSUInteger first = shown.count > (NSUInteger)browser_look_automation_shown ? shown.count - (NSUInteger)browser_look_automation_shown : 0;
    for (NSUInteger i = shown.count; i > first; i--) {
        [self.rows addArrangedSubview:entry_row(shown[i - 1])];
    }
    if (shown.count == 0) {
        [self.rows addArrangedSubview:shared_ui_note(@"No automation requests to show.", browser_look_automation_w)];
    }
    [self.rows layoutSubtreeIfNeeded];
    self.rows_height.constant = MIN(self.rows.fittingSize.height, browser_look_automation_list_h);
    self.export_link.enabled  = control.session_log.count > 0;
    self.clear_link.enabled   = shown.count > 0;
    /* Measured from the sections, not the content view, whose frame holds
     * it at its present size (so it could grow but never shrink).
     * preferredContentSize sizes the popover as it opens; one already shown
     * keeps its size unless told directly. */
    NSSize fit  = self.sections.fittingSize;
    NSSize size = NSMakeSize(fit.width + 2 * shared_look_tool_pad, fit.height + 2 * shared_look_tool_pad);
    self.contentViewController.preferredContentSize = size;
    if (self.shown) {
        self.contentSize = size;
    }
}

/*
 * log_changed: — a request was logged or the list cleared: refresh the
 * list, at most every browser_look_automation_refresh_s, so an agent's
 * burst of requests rebuilds it a few times, not once each.
 *
 * Inputs:
 *   note — browser_control_log_changed (unused)
 */
- (void)
log_changed:(NSNotification *)note
{
    if (self.refresh_pending) {
        return;
    }
    self.refresh_pending = YES;
    __weak browser_automation_popover *weak_self = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(browser_look_automation_refresh_s * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weak_self refresh_log];
    });
}

/*
 * store_changed: — a setting changed, here or in Settings: the switch
 * follows.
 *
 * Inputs:
 *   note — browser_store_changed_note (unused)
 */
- (void)
store_changed:(NSNotification *)note
{
    [self refresh_switch];
}

/*
 * switch_toggled: — the master switch: open or close the control socket.
 *
 * Inputs:
 *   sender — the switch
 */
- (void)
switch_toggled:(NSSwitch *)sender
{
    self.context.control.enabled = sender.state == NSControlStateValueOn;
    [self refresh_switch];
}

/*
 * clear: — the footer's Clear: empty the list shown; the session log keeps
 * every request for Export.  The popover stays open.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
clear:(id)sender
{
    [self.context.control clear_shown_log];
    [self refresh_log];
}

/*
 * export_log: — the footer's Export Log…: close the popover, ask where to
 * save (a .log file named for the moment), and write the whole session's
 * log there.  A write that fails says why in a notice.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
export_log:(id)sender
{
    NSString *text   = [self.context.control log_text];
    NSWindow *window = self.window;
    [self close];
    NSDateFormatter *stamp = [[NSDateFormatter alloc] init];
    stamp.locale     = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    stamp.dateFormat = @"yyyy-MM-dd-HHmmss";
    NSString *name = [NSString stringWithFormat:@"browser-automation-%@.log", [stamp stringFromDate:[NSDate date]]];
    shared_ui_pick_path(SharedPickSaveFile, @"Export this session's automation log", @"Export",
                        @[UTTypeLog], nil, name, ^(NSString *path) {
        if (path == nil) {
            return;
        }
        NSError *error = nil;
        if (![text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            shared_ui_notice(window, @"Could not export the automation log", error.localizedDescription, nil);
        }
    });
}

@end
