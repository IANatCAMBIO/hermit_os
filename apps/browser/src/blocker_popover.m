/*
 * blocker_popover — see blocker_popover.h.
 */

#import "blocker_popover.h"

#import "adblock.h"
#import "browser_window.h"
#import "look.h"
#import "shared_ui.h"

NSNotificationName const browser_page_report_changed = @"browser_page_report_changed";

@interface browser_page_report ()
@property (nonatomic, strong) NSMutableSet<NSString *> *item_set;
@property (nonatomic, strong) NSMutableSet<NSString *> *host_set;    /* the blocked items' hosts */
@property (nonatomic, strong) NSArray<NSString *> *sorted_items;     /* item_set in order, built when asked */
@property (nonatomic, strong) NSArray<NSString *> *sorted;           /* host_set in order, built when asked */
@property (nonatomic, assign) BOOL post_pending;                     /* changed_soon has a notice on its way */
@end

@implementation browser_page_report

/*
 * init — an empty report.
 *
 * Output:
 *   the report.
 */
- (instancetype)
init
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _item_set = [NSMutableSet set];
    _host_set = [NSMutableSet set];
    return self;
}

/*
 * items — see blocker_popover.h.
 */
- (NSArray<NSString *> *)
items
{
    if (self.sorted_items == nil) {
        self.sorted_items = [self.item_set.allObjects sortedArrayUsingSelector:@selector(compare:)];
    }
    return self.sorted_items;
}

/*
 * blocked — see blocker_popover.h.
 */
- (NSUInteger)
blocked
{
    return self.item_set.count;
}

/*
 * hosts — see blocker_popover.h.
 */
- (NSArray<NSString *> *)
hosts
{
    if (self.sorted == nil) {
        self.sorted = [self.host_set.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    }
    return self.sorted;
}

/*
 * changed — tell the popover and the tab.
 */
- (void)
changed
{
    [NSNotificationCenter.defaultCenter postNotificationName:browser_page_report_changed object:self];
}

/*
 * changed_soon — tell them browser_look_blocker_report_s from now, once
 * for every block in between: an ad-heavy page has hundreds blocked while
 * it loads, and each notice revalidates the toolbar (and rebuilds the
 * popover's list while it is open).
 */
- (void)
changed_soon
{
    if (self.post_pending) {
        return;
    }
    self.post_pending = YES;
    __weak browser_page_report *weak_self = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(browser_look_blocker_report_s * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        browser_page_report *report = weak_self;
        report.post_pending = NO;
        [report changed];
    });
}

/*
 * reset — see blocker_popover.h.
 */
- (void)
reset
{
    [self.item_set removeAllObjects];
    [self.host_set removeAllObjects];
    self.sorted_items = nil;
    self.sorted       = nil;
    [self changed];
}

/*
 * add_blocked: — see blocker_popover.h.
 */
- (void)
add_blocked:(NSURL *)url
{
    NSString *item = browser_adblock_item(url);
    if (item.length == 0 || [self.item_set containsObject:item]) {
        return;
    }
    [self.item_set addObject:item];
    self.sorted_items = nil;
    NSString *host = url.host.lowercaseString;
    if (host.length > 0 && ![self.host_set containsObject:host]) {
        [self.host_set addObject:host];
        self.sorted = nil;
    }
    [self changed_soon];
}

@end

/*
 * wrapping_label — a label that wraps at whatever width layout gives it
 * (the list's, narrower while a scroller is shown beside it): its
 * preferredMaxLayoutWidth follows its width, so its height is always the
 * wrapped text's.
 */
@interface wrapping_label : NSTextField
@end

@implementation wrapping_label

/*
 * setFrameSize: — a new width wraps the text anew.
 *
 * Inputs:
 *   size — the new size
 */
- (void)
setFrameSize:(NSSize)size
{
    [super setFrameSize:size];
    if (size.width > 0.0 && size.width != self.preferredMaxLayoutWidth) {
        self.preferredMaxLayoutWidth = size.width;
        [self invalidateIntrinsicContentSize];
    }
}

@end

@interface browser_blocker_popover ()
@property (nonatomic, weak)   browser_window *tab;
@property (nonatomic, strong) NSTextField *site_label;      /* Block ads on <host>, at the top        */
@property (nonatomic, strong) NSSwitch *site_switch;        /* at the label's right                   */
@property (nonatomic, strong) NSTextField *blocked_label;   /* "12 items blocked from 3 domains"      */
@property (nonatomic, strong) NSScrollView *items_scroll;   /* a checkbox per item, scrolling past browser_look_blocker_list_h */
@property (nonatomic, strong) NSStackView *items_stack;
@property (nonatomic, strong) NSLayoutConstraint *items_height;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSView *> *item_views; /* the list's headers and rows, by what they show */
@property (nonatomic, strong) NSArray<NSString *> *row_items;   /* the rows' items; a checkbox's tag indexes it */
@property (nonatomic, strong) NSMutableSet<NSString *> *toggled; /* items toggled while open: their rows stay */
@property (nonatomic, copy)   NSString *toggled_site;            /* the site they were toggled on           */
@property (nonatomic, strong) NSTextField *busy_note;       /* while an allow recompiles the lists    */
@property (nonatomic, strong) NSProgressIndicator *busy_bar; /* under it: how far the recompile has got */
@property (nonatomic, strong) NSButton *eraser_button;   /* Eraser: hides the next element clicked */
@property (nonatomic, strong) NSButton *restore_button;  /* Restore Hidden: unhides the site's   */
@property (nonatomic, strong) NSTextField *off_note;        /* shown while the blocker is off         */
@property (nonatomic, strong) NSViewController *controller;
@end

@implementation browser_blocker_popover

/*
 * init_with_tab: — see blocker_popover.h.
 */
- (instancetype)
init_with_tab:(browser_window *)tab
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    self.tab      = tab;
    self.behavior = NSPopoverBehaviorTransient;
    self.toggled  = [NSMutableSet set];

    /* The site's switch: its label on the left, the switch at the far
     * right, the row as wide as the list; a long host truncates. */
    self.site_label = shared_ui_heading(@"");
    self.site_label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.site_label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                              forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.site_switch = [[NSSwitch alloc] initWithFrame:NSZeroRect];
    self.site_switch.controlSize = NSControlSizeSmall;
    self.site_switch.target      = self;
    self.site_switch.action      = @selector(site_toggled:);
    NSStackView *site_row = [NSStackView stackViewWithViews:@[self.site_label, shared_ui_spacer(), self.site_switch]];
    site_row.spacing = shared_look_tool_btn_gap;
    [site_row.widthAnchor constraintEqualToConstant:browser_look_blocker_w].active = YES;
    self.blocked_label = shared_ui_heading(@"");

    /* The rows stack in a flipped document view, so a short list sits at
     * the top of its scroll view and a long one scrolls from its first. */
    self.items_stack = shared_ui_vstack(@[], browser_look_blocker_row_gap);
    SharedFlippedView *document = [[SharedFlippedView alloc] initWithFrame:NSZeroRect];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    [document addSubview:self.items_stack];
    shared_ui_pin_edges(self.items_stack, document);
    self.items_scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.items_scroll.documentView        = document;
    self.items_scroll.drawsBackground     = NO;
    self.items_scroll.borderType          = NSNoBorder;
    self.items_scroll.hasVerticalScroller = YES;
    self.items_scroll.autohidesScrollers  = YES;
    self.items_scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.items_height = [self.items_scroll.heightAnchor constraintEqualToConstant:0.0];
    NSClipView *clip = self.items_scroll.contentView;
    [NSLayoutConstraint activateConstraints:@[
        [self.items_scroll.widthAnchor constraintEqualToConstant:browser_look_blocker_w], self.items_height,
        [document.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [document.trailingAnchor constraintEqualToAnchor:clip.trailingAnchor],
        [document.topAnchor constraintEqualToAnchor:clip.topAnchor],
    ]];

    self.busy_note = shared_ui_note(@"", browser_look_blocker_w);
    self.busy_bar  = [[NSProgressIndicator alloc] initWithFrame:NSZeroRect];
    self.busy_bar.style         = NSProgressIndicatorStyleBar;
    self.busy_bar.controlSize   = NSControlSizeSmall;
    self.busy_bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.busy_bar.widthAnchor constraintEqualToConstant:browser_look_blocker_w].active = YES;
    self.eraser_button = [NSButton buttonWithTitle:@"Eraser" image:shared_ui_symbol(@"eraser", 0.0)
                                            target:self action:@selector(erase_element:)];
    self.eraser_button.imagePosition = NSImageLeading;
    self.eraser_button.toolTip = @"Hide the next element you click on the page, here and on every page of this site";
    self.restore_button = [NSButton buttonWithTitle:@"Restore Hidden" target:self action:@selector(restore_hidden:)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[self.eraser_button, self.restore_button]];
    buttons.spacing = shared_look_tool_btn_gap;
    self.off_note = shared_ui_note(@"The content blocker is switched off in Settings ▸ Content Blocking.", browser_look_blocker_w);

    NSStackView *rows = shared_ui_vstack(@[site_row, self.blocked_label, self.items_scroll,
                                           self.busy_note, self.busy_bar, buttons, self.off_note], browser_look_blocker_gap);
    [rows setCustomSpacing:browser_look_blocker_section_gap afterView:site_row];
    [rows setCustomSpacing:browser_look_blocker_section_gap afterView:self.items_scroll];
    [rows setCustomSpacing:browser_look_blocker_section_gap afterView:self.busy_bar];
    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
    [content addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:shared_look_tool_pad],
        [rows.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-shared_look_tool_pad],
        [rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:shared_look_tool_pad],
        [rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-shared_look_tool_pad],
    ]];
    self.controller      = [[NSViewController alloc] init];
    self.controller.view = content;
    self.contentViewController = self.controller;

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_page_report_changed object:tab.page_report];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_adblock_changed object:nil];
    [self refresh:nil];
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
 * item_parts — an item split for the list: the host it is grouped under
 * and the rest of its address shown under that host.
 *
 * Inputs:
 *   item — the item (browser_adblock_item)
 *   host — receives the host (with any port), or "" when the item has none
 *   rest — receives the path, "/" when the item has none, or the whole
 *          item when it has no host
 */
static void
item_parts(NSString *item, NSString **host, NSString **rest)
{
    NSRange scheme = [item rangeOfString:@"://"];
    if (scheme.location == NSNotFound) {
        *host = @"";
        *rest = item;
        return;
    }
    NSUInteger from  = NSMaxRange(scheme);
    NSRange    slash = [item rangeOfString:@"/" options:0 range:NSMakeRange(from, item.length - from)];
    NSUInteger to    = slash.location != NSNotFound ? slash.location : item.length;
    *host = [item substringWithRange:NSMakeRange(from, to - from)];
    *rest = to < item.length ? [item substringFromIndex:to] : @"/";
}

/*
 * host_header — the bold line over one host's items, at the rows' font
 * size, wrapped at the list's width rather than cut when long.
 *
 * Inputs:
 *   host — the host, or "" for items without one
 *
 * Output:
 *   the label; the caller sets its width to the list's.
 */
static NSTextField *
host_header(NSString *host)
{
    wrapping_label *header = [wrapping_label wrappingLabelWithString:host.length > 0 ? host : @"Other addresses"];
    header.font          = [NSFont boldSystemFontOfSize:shared_look_ui_font];
    header.lineBreakMode = NSLineBreakByCharWrapping;
    header.selectable    = NO;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    return header;
}

/*
 * item_row — one item's row under its host's header: a checkbox, ticked
 * while the item is blocked, unticked once the user allowed it on the
 * site, beside the item's path (marked when allowed) wrapped over as many
 * lines as the list's width needs.  The path is a label beside the
 * checkbox's glyph rather than the checkbox's own title, which macOS 15
 * drawing (UIDesignRequiresCompatibility) neither measures nor wraps
 * reliably; the checkbox carries the path as its accessibility label,
 * and a click on the label toggles it.  The tooltip has the whole address.
 *
 * Inputs:
 *   item    — the item (browser_adblock_item)
 *   shown   — the part of it shown (item_parts)
 *   allowed — the user allowed it on the site
 *   enabled — whether it can be clicked at all
 *   target  — the popover, which receives item_toggled:
 *
 * Output:
 *   the row, the checkbox its first view; the caller sets the row's width
 *   to the list's and the checkbox's tag to its index in row_items.
 */
static NSView *
item_row(NSString *item, NSString *shown, BOOL allowed, BOOL enabled, id target)
{
    /* Untitled: a titled checkbox drawing only its glyph still takes its
     * title's width under macOS 15 drawing, the glyph centred in it. */
    NSButton *check = [NSButton checkboxWithTitle:@"" target:target action:@selector(item_toggled:)];
    check.imagePosition      = NSImageOnly;
    check.accessibilityLabel = shown;
    check.toolTip = item;
    check.state   = allowed ? NSControlStateValueOff : NSControlStateValueOn;
    check.enabled = enabled;
    check.translatesAutoresizingMaskIntoConstraints = NO;
    [check setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSFont *font = [NSFont systemFontOfSize:shared_look_ui_font];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:shown attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: enabled ? NSColor.labelColor : NSColor.disabledControlTextColor }];
    if (allowed) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"  allowed by you" attributes:@{
            NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.secondaryLabelColor }]];
    }
    wrapping_label *label = [wrapping_label wrappingLabelWithString:@""];
    label.attributedStringValue = text;
    label.lineBreakMode = NSLineBreakByCharWrapping;   /* a path has few spaces: fill each line */
    label.selectable    = NO;
    label.toolTip       = item;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical];
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    if (enabled) {
        [label addGestureRecognizer:[[NSClickGestureRecognizer alloc] initWithTarget:check action:@selector(performClick:)]];
    }

    NSView *row = [[NSView alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:check];
    [row addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [check.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        /* Centred on the path's first line: an untitled checkbox has no baseline of its own to line up. */
        [check.centerYAnchor constraintEqualToAnchor:label.topAnchor
                                            constant:[[[NSLayoutManager alloc] init] defaultLineHeightForFont:font] / 2.0],
        [check.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor],
        [check.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor],
        [label.leadingAnchor constraintEqualToAnchor:check.trailingAnchor constant:browser_look_blocker_check_gap],
        [label.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [label.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor],
        [label.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor],
    ]];
    /* Hug the taller of the two. */
    NSLayoutConstraint *hug_top = [label.topAnchor constraintEqualToAnchor:row.topAnchor];
    NSLayoutConstraint *hug_bottom = [label.bottomAnchor constraintEqualToAnchor:row.bottomAnchor];
    hug_top.priority = hug_bottom.priority = NSLayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[hug_top, hug_bottom]];
    return row;
}

/*
 * arrange: — make the item list show these views, in this order; one that
 * is in its place already is not touched.
 *
 * Inputs:
 *   views — the hosts' headers, each followed by its items' rows
 */
- (void)
arrange:(NSArray<NSView *> *)views
{
    NSStackView *stack = self.items_stack;
    NSSet<NSView *> *wanted = [NSSet setWithArray:views];
    for (NSView *view in stack.arrangedSubviews.copy) {
        if (![wanted containsObject:view]) {
            [view removeFromSuperview];
        }
    }
    for (NSUInteger i = 0; i < views.count; i++) {
        NSView *view = views[i];
        BOOL new_here = view.superview != stack;
        if (new_here || stack.arrangedSubviews[i] != view) {
            [stack insertArrangedSubview:view atIndex:(NSInteger)i];
        }
        if (new_here) {
            [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        }
        /* A header is a label, a row is not: the gap goes before a header. */
        BOOL ends_host = i + 1 < views.count && [views[i + 1] isKindOfClass:NSTextField.class];
        [stack setCustomSpacing:ends_host ? browser_look_blocker_section_gap : NSStackViewSpacingUseDefault afterView:view];
    }
}

/*
 * refresh: — show the site's switch, the report (with the items the user
 * allowed on the site) and the buttons as they stand, and size the
 * popover to them: the item list grows with its rows up to
 * browser_look_blocker_list_h, then scrolls.
 *
 * Inputs:
 *   note — the report's or the blocker's notification, or nil at first
 */
- (void)
refresh:(NSNotification *)note
{
    browser_window *tab = self.tab;
    browser_page_report *report = tab.page_report;
    browser_adblock *adblock = tab.context.adblock;
    NSString *site = tab.current_host;
    BOOL on    = adblock.enabled;
    BOOL sited = on && site.length > 0;
    BOOL site_blocks = sited && [adblock blocks_host:site];

    self.site_label.stringValue = site.length > 0 ? [NSString stringWithFormat:@"Block ads on %@", site] : @"Block ads on this site";
    self.site_label.textColor   = sited ? NSColor.labelColor : NSColor.disabledControlTextColor;
    self.site_switch.enabled = sited;
    self.site_switch.state   = site_blocks ? NSControlStateValueOn : NSControlStateValueOff;

    NSUInteger blocked = report.blocked;
    NSUInteger domains = report.hosts.count;
    NSString *count = [NSString stringWithFormat:@"%lu %@ blocked", (unsigned long)blocked, blocked == 1 ? @"item" : @"items"];
    self.blocked_label.stringValue = domains == 0 ? count
        : [NSString stringWithFormat:@"%@ from %lu %@", count, (unsigned long)domains, domains == 1 ? @"domain" : @"domains"];

    NSMutableSet<NSString *> *all = [NSMutableSet setWithArray:report.items];
    [all addObjectsFromArray:[adblock allowed_items_on_site:site]];
    /* An item handed back that this page did not try to load would drop
     * out of the list at once, and a quick second click land on the row
     * that took its place: what was toggled here stays while it is open. */
    if (![site isEqualToString:self.toggled_site]) {
        [self.toggled removeAllObjects];
    }
    [all unionSet:self.toggled];
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *by_host = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *shown = [NSMutableDictionary dictionary];
    for (NSString *item in all) {
        NSString *host = nil, *rest = nil;
        item_parts(item, &host, &rest);
        shown[item] = rest;
        if (by_host[host] == nil) {
            by_host[host] = [NSMutableArray array];
        }
        [by_host[host] addObject:item];
    }
    /* Hosts A to Z, items without one last; each host's items by path. */
    NSArray<NSString *> *hosts = [by_host.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (a.length == 0 || b.length == 0) {
            return a.length == b.length ? NSOrderedSame : a.length == 0 ? NSOrderedDescending : NSOrderedAscending;
        }
        return [a localizedCaseInsensitiveCompare:b];
    }];
    /* A page still loading reports a few times a second: the views already
     * there are used again, and only new or changed ones are made. */
    NSMutableDictionary<NSString *, NSView *> *before = self.item_views;
    self.item_views = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *items = [NSMutableArray arrayWithCapacity:all.count];
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    for (NSString *host in hosts) {
        NSString *header_key = [@"host " stringByAppendingString:host];
        self.item_views[header_key] = before[header_key] ?: host_header(host);
        [views addObject:self.item_views[header_key]];
        NSArray<NSString *> *group = [by_host[host] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [shown[a] compare:shown[b]];
        }];
        for (NSString *item in group) {
            BOOL allowed = [adblock allows_item:item on_site:site];
            NSString *key = [NSString stringWithFormat:@"item %d%d %@", allowed, site_blocks, item];
            NSView   *row = before[key] ?: item_row(item, shown[item], allowed, site_blocks, self);
            ((NSButton *)row.subviews.firstObject).tag = (NSInteger)items.count;
            self.item_views[key] = row;
            [views addObject:row];
            [items addObject:item];
        }
    }
    self.row_items = items;
    [self arrange:views];
    [self.items_stack layoutSubtreeIfNeeded];
    self.items_scroll.hidden   = items.count == 0;
    self.items_height.constant = MIN(self.items_stack.fittingSize.height, browser_look_blocker_list_h);

    NSUInteger hidden = [adblock hidden_on_site:site].count;
    [self show_busy:adblock];
    self.eraser_button.enabled   = sited;
    self.restore_button.enabled  = sited && hidden > 0;
    self.restore_button.title    = hidden > 0 ? [NSString stringWithFormat:@"Restore Hidden (%lu)", (unsigned long)hidden] : @"Restore Hidden";
    self.restore_button.toolTip  = hidden == 1 ? [NSString stringWithFormat:@"Show the element you hid on %@ again", site]
                               : [NSString stringWithFormat:@"Show the %lu elements you hid on %@ again", (unsigned long)hidden, site];
    self.off_note.hidden       = on;

    NSView *content = self.controller.view;
    [content layoutSubtreeIfNeeded];
    self.controller.preferredContentSize = content.fittingSize;
}

/*
 * show_busy: — the busy note and a moving bar while the blocker compiles,
 * the note saying whether it is the merged filter lists (about a minute)
 * or only the user list (quick); both hidden when it is idle.
 *
 * Inputs:
 *   adblock — the blocker
 */
- (void)
show_busy:(browser_adblock *)adblock
{
    BOOL busy = adblock.busy;
    self.busy_note.hidden = !busy;
    self.busy_bar.hidden  = !busy;
    if (!busy) {
        [self.busy_bar stopAnimation:nil];
        return;
    }
    self.busy_note.stringValue = adblock.recompiling
        ? @"Recompiling the filter lists for your choice, about a minute. The page reloads when it is done."
        : @"Applying your choice; the page reloads when it is done.";
    self.busy_bar.indeterminate = YES;
    [self.busy_bar startAnimation:nil];
}

/*
 * site_toggled: — the switch at the top: block or allow ads on the page's
 * site, remembered for the host, and reload the page so the choice shows.
 * The popover stays, following the reloaded page's report.
 *
 * Inputs:
 *   sender — the switch
 */
- (void)
site_toggled:(NSSwitch *)sender
{
    browser_window *tab = self.tab;
    if (tab.current_host.length == 0) {
        return;
    }
    [tab.context.adblock set_host:tab.current_host blocks:sender.state == NSControlStateValueOn];
    [tab.web_view reload];
}

/*
 * item_toggled: — an item's checkbox: unticked allows the item on this
 * site, ticked hands it back to the lists.  The page reloads once the
 * filter lists have recompiled with the change.
 *
 * Inputs:
 *   sender — the checkbox, its tag the item's index in row_items
 */
- (void)
item_toggled:(NSButton *)sender
{
    browser_window *tab = self.tab;
    if (sender.tag < 0 || (NSUInteger)sender.tag >= self.row_items.count || tab.current_host.length == 0) {
        return;
    }
    NSString *item = self.row_items[(NSUInteger)sender.tag];
    if (![tab.current_host isEqualToString:self.toggled_site]) {
        [self.toggled removeAllObjects];
        self.toggled_site = tab.current_host;
    }
    [self.toggled addObject:item];
    [tab reload_when_blocker_ready];
    [tab.context.adblock set_item:item
                          allowed:sender.state == NSControlStateValueOff on_site:tab.current_host];
}

/*
 * erase_element: — Eraser: close, and let the tab's picker take the
 * next click on the page.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
erase_element:(id)sender
{
    browser_window *tab = self.tab;
    [self close];
    [tab start_element_picker];
}

/*
 * restore_hidden: — Restore Hidden: show every element hidden on the site again,
 * reloading the page once the user list has dropped them (the picker hid
 * this page's copies in the page itself).
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
restore_hidden:(id)sender
{
    browser_window *tab = self.tab;
    [tab reload_when_blocker_ready];
    [tab.context.adblock unhide_all_on_site:tab.current_host];
}

@end
