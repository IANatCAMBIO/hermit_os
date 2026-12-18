/*
 * settings_window.m — see settings_window.h.
 */

#import "settings_window.h"
#import "cookies_pane.h"
#import "look.h"
#import "shared_commands.h"
#import "shared_tool_panel.h"
#import "ui_util.h"
#import "websites_pane.h"

#include "identity.h"
#include "url_input.h"
#include "user_agent.h"

/* The tables' columns.                                                      */
static NSString *const col_name    = @"name";
static NSString *const col_status  = @"status";
static NSString *const col_updated = @"updated";

/* The sections, in the row's order: identifier, label, the tile's symbol
 * and colour, and the method that builds the section's rows.               */
typedef struct {
    NSString *ident;
    NSString *label;
    NSString *symbol;
    NSColor *(*colour)(void);
    const char *rows;      /* the selector's name: a SEL is no compile-time constant */
} settings_section;

static NSColor *blue(void)   { return NSColor.systemBlueColor; }
static NSColor *red(void)    { return NSColor.systemRedColor; }
static NSColor *orange(void) { return NSColor.systemOrangeColor; }
static NSColor *green(void)  { return NSColor.systemGreenColor; }
static NSColor *purple(void) { return NSColor.systemPurpleColor; }
static NSColor *brown(void)  { return NSColor.systemBrownColor; }
static NSColor *gray(void)   { return NSColor.systemGrayColor; }

static const settings_section sections[] = {
    { @"general",  @"General",          @"gearshape",              blue,   "general_rows"  },
    { @"toolbar",  @"Toolbar",          @"menubar.rectangle",      gray,   "toolbar_rows"  },
    { @"blocking", @"Content Blocking", @"shield.lefthalf.filled", red,    "blocking_rows" },
    { @"plugins",  @"Plugins",          @"puzzlepiece.extension",  orange, "plugins_rows"  },
    { @"autofill", @"Autofill",         @"person.text.rectangle",  green,  "autofill_rows" },
    { @"websites", @"Websites",         @"globe",                  purple, "websites_rows" },
    { @"cookies",  @"Cookies",          @"list.bullet.rectangle",  brown,  "cookies_rows"  },
};

/*
 * browser_settings_tab — one section in the row under the title: its tile
 * icon over its label, on a rounded highlight when it is the chosen
 * section or the mouse is over it (pressed, darker), as Mail's settings.
 * The spacing is the look's, not a toolbar's.  Every tab is as wide as
 * the others, so the icons are evenly spaced; a label wider than that
 * wraps between its words.
 */
@interface browser_settings_tab : NSView
@property (nonatomic, copy)   NSString *ident;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL pressed;
@property (nonatomic, weak)   id   target;
@property (nonatomic, assign) SEL  action;
@property (nonatomic, strong) NSImageView  *icon;
@property (nonatomic, strong) NSTextField  *label;
@end

@implementation browser_settings_tab

/*
 * init_with_ident:label:image:width: — build the tab.
 *
 * Inputs:
 *   ident — the section's identifier
 *   label — the text under the icon
 *   image — the tile icon
 *   width — the label's width, every tab's (tab_label_width)
 *
 * Output:
 *   the tab, the label's width plus the highlight's padding wide.
 */
- (instancetype)
init_with_ident:(NSString *)ident label:(NSString *)label image:(NSImage *)image width:(CGFloat)width
{
    if ((self = [super initWithFrame:NSZeroRect]) == nil) {
        return nil;
    }
    _ident = [ident copy];
    _icon  = [NSImageView imageViewWithImage:image];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _label = [NSTextField wrappingLabelWithString:label];
    _label.font      = [NSFont systemFontOfSize:NSFont.systemFontSize];
    _label.alignment = NSTextAlignmentCenter;
    _label.preferredMaxLayoutWidth = width;
    _label.translatesAutoresizingMaskIntoConstraints = NO;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_icon];
    [self addSubview:_label];
    [NSLayoutConstraint activateConstraints:@[
        [_icon.topAnchor constraintEqualToAnchor:self.topAnchor constant:browser_look_settings_tab_pad_top],
        [_icon.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_icon.widthAnchor constraintEqualToConstant:browser_look_settings_icon],
        [_icon.heightAnchor constraintEqualToConstant:browser_look_settings_icon],
        [_label.topAnchor constraintEqualToAnchor:_icon.bottomAnchor constant:browser_look_settings_tab_gap],
        [_label.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:browser_look_settings_tab_pad_x],
        [_label.widthAnchor constraintEqualToConstant:width],
        [self.bottomAnchor constraintEqualToAnchor:_label.bottomAnchor constant:browser_look_settings_tab_pad_bottom],
    ]];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    return self;
}

/*
 * setSelected: — the chosen look: the highlight and the accent-coloured
 * label.
 */
- (void)
setSelected:(BOOL)selected
{
    _selected = selected;
    self.label.textColor = selected ? NSColor.controlAccentColor : NSColor.labelColor;
    self.needsDisplay = YES;
}

/*
 * mouseEntered: — the hover look.
 */
- (void)
mouseEntered:(NSEvent *)event
{
    self.hovered = YES;
    self.needsDisplay = YES;
}

/*
 * mouseExited: — back to plain.
 */
- (void)
mouseExited:(NSEvent *)event
{
    self.hovered = NO;
    self.needsDisplay = YES;
}

/*
 * mouseDown: — press, and choose the section when the mouse comes up
 * inside, as a button does.
 */
- (void)
mouseDown:(NSEvent *)event
{
    self.pressed = YES;
    self.needsDisplay = YES;
    NSEvent *up = [self.window nextEventMatchingMask:NSEventMaskLeftMouseUp];
    self.pressed = NO;
    self.needsDisplay = YES;
    if (up != nil && NSPointInRect([self convertPoint:up.locationInWindow fromView:nil], self.bounds)) {
        [NSApp sendAction:self.action to:self.target from:self];
    }
}

/*
 * drawRect: — the highlight: faint for the chosen section, stronger under
 * the mouse, strongest pressed; in the label colour, so it suits light and
 * dark.
 */
- (void)
drawRect:(NSRect)dirty
{
    CGFloat alpha = self.pressed ? 0.16 : self.hovered ? 0.1 : self.selected ? 0.07 : 0;
    if (alpha > 0) {
        [[NSColor.labelColor colorWithAlphaComponent:alpha] set];
        [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:browser_look_settings_tab_r yRadius:browser_look_settings_tab_r] fill];
    }
}

@end

@interface browser_settings_window () <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) browser_context *context;
@property (nonatomic, strong) NSArray<browser_settings_tab *> *tabs;   /* the row under the title */
@property (nonatomic, strong) NSView *header;                /* the row and the line under it, at the top of the content */
@property (nonatomic, strong) NSArray<NSView *> *panes;      /* one per section, built once, shown one at a time */
@property (nonatomic, strong) NSView *pane;                  /* the one in the window */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *pane_heights;   /* a section's content height, as the user last sized it */
@property (nonatomic, strong) SharedTable *toolbar_table;    /* Settings ▸ Toolbar's buttons */
@property (nonatomic, strong) NSTextField *home_field;
@property (nonatomic, strong) NSPopUpButton *engine_popup;
@property (nonatomic, strong) NSTextField *engine_field;    /* the custom search URL, with {query} */
@property (nonatomic, strong) NSButton *url_title_switch;   /* the page's address after its title */
@property (nonatomic, strong) NSButton *back_cache_switch;  /* keep the page left in memory for Back */
@property (nonatomic, strong) NSButton *control_switch;     /* automation over the control socket  */
@property (nonatomic, strong) NSPopUpButton *agent_popup;   /* whom sites see */
@property (nonatomic, strong) NSTextField *agent_field;     /* the custom User-Agent string */
@property (nonatomic, strong) NSButton *adblock_switch;
@property (nonatomic, strong) SharedTable *lists_table;
@property (nonatomic, strong) NSButton *remove_list_button;
@property (nonatomic, strong) SharedTable *plugins_table;
@property (nonatomic, strong) NSTextField *plugins_note;
@property (nonatomic, strong) NSButton *autofill_switch;
@property (nonatomic, strong) NSButton *macpass_switch;     /* sign-in forms from MacPass */
@property (nonatomic, strong) SharedTable *addresses_table;
@property (nonatomic, strong) SharedTable *cards_table;
@property (nonatomic, strong) NSButton *edit_address_button;
@property (nonatomic, strong) NSButton *remove_address_button;
@property (nonatomic, strong) NSButton *edit_card_button;
@property (nonatomic, strong) NSButton *remove_card_button;
@property (nonatomic, assign) browser_address_list addresses;   /* what the tables show, reloaded on change */
@property (nonatomic, assign) browser_card_list cards;
@property (nonatomic, strong) browser_websites_pane *websites;   /* Settings ▸ Websites */
@property (nonatomic, strong) browser_cookies_pane  *cookies;    /* Settings ▸ Cookies  */
@end

@implementation browser_settings_window

/*
 * init_with_context: — see settings_window.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, browser_look_settings_w, 100)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    if ((self = [super initWithWindow:window]) == nil) {
        return nil;
    }
    _context = context;
    _pane_heights = [NSMutableDictionary dictionary];
    window.delegate           = self;
    window.tabbingMode        = NSWindowTabbingModeDisallowed;
    window.releasedWhenClosed = NO;
    [self build_form];
    [self build_section_row];
    [self show_section:sections[0].ident animate:NO];
    [window center];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_adblock_changed object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_plugins_changed object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_autofill_changed object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh:)
                                               name:browser_store_changed_note object:nil];
    [self refresh:nil];
    return self;
}

/*
 * dealloc — stop listening.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    browser_address_list addresses = _addresses;
    browser_card_list    cards     = _cards;
    browser_address_list_free(&addresses);
    browser_card_list_free(&cards);
}

/*
 * tile_icon — a full-colour settings icon: a white SF Symbol on a rounded
 * square of one colour, the look of System Settings' icons.
 *
 * Inputs:
 *   symbol — the SF Symbol's name
 *   colour — the square's colour
 *
 * Output:
 *   the image, browser_look_settings_icon square.
 */
static NSImage *
tile_icon(NSString *symbol, NSColor *colour)
{
    CGFloat size = browser_look_settings_icon;
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:browser_look_settings_icon_pt
                                                                                         weight:NSFontWeightMedium];
    NSImage *glyph = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil] imageWithSymbolConfiguration:config];
    NSSize   glyph_size = glyph.size;
    /* The glyph in white: drawn alone, then filled through its own alpha. */
    NSImage *white = [NSImage imageWithSize:glyph_size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [glyph drawInRect:rect];
        [NSColor.whiteColor set];
        NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
        return YES;
    }];
    return [NSImage imageWithSize:NSMakeSize(size, size) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [colour set];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:browser_look_settings_icon_r yRadius:browser_look_settings_icon_r] fill];
        [white drawInRect:NSMakeRect((size - glyph_size.width) / 2, (size - glyph_size.height) / 2, glyph_size.width, glyph_size.height)];
        return YES;
    }];
}

/*
 * build_form — one pane per section: its rows in a vertical stack with
 * the settings margin around them.  show_section: puts one in the window.
 * The pane is as wide as the window, never narrower than the settings'
 * width; its tables (scroll views) span it, and in a pane with tables they
 * share whatever height the window has beyond the pane's own (the stack
 * fills, and the tables hug loosest: browser_settings_table), equally.
 */
- (void)
build_form
{
    NSMutableArray<NSView *> *panes = [NSMutableArray array];
    for (size_t i = 0; i < sizeof sections / sizeof *sections; i++) {
        SEL selector = sel_registerName(sections[i].rows);
        NSArray<NSView *> *(*rows)(id, SEL) = (NSArray<NSView *> *(*)(id, SEL))[self methodForSelector:selector];
        NSStackView *stack = shared_ui_vstack(rows(self, selector), shared_look_settings_row_gap);
        stack.edgeInsets  = NSEdgeInsetsMake(browser_look_settings_margin, browser_look_settings_margin,
                                             browser_look_settings_margin, browser_look_settings_margin);
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [stack.widthAnchor constraintGreaterThanOrEqualToConstant:browser_look_settings_w].active = YES;
        NSView *first_table = nil;
        for (NSView *row in stack.arrangedSubviews) {
            if (![row isKindOfClass:NSScrollView.class]) {
                continue;
            }
            [row.widthAnchor constraintEqualToAnchor:stack.widthAnchor constant:-2 * browser_look_settings_margin].active = YES;
            if (first_table != nil) {
                [row.heightAnchor constraintEqualToAnchor:first_table.heightAnchor].active = YES;
            }
            first_table = first_table ?: row;
        }
        if (first_table != nil) {
            stack.distribution = NSStackViewDistributionFill;
        }
        shared_ui_use_ui_font(stack);
        [panes addObject:stack];
    }
    self.panes = panes;
}

/*
 * pane_stretches — does a pane have tables to give a taller window to?
 *
 * Inputs:
 *   pane — one of the panes
 *
 * Output:
 *   YES when it does; a pane without keeps its own height.
 */
static BOOL
pane_stretches(NSView *pane)
{
    return ((NSStackView *)pane).distribution == NSStackViewDistributionFill;
}

/*
 * general_rows — the home page, the search engine, the title-bar switch,
 * the Back cache switch, the identity sites see and the automation switch.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
general_rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    self.home_field = browser_text_field(@"", @"https://example.com, or empty for a blank page", browser_look_settings_field_w);
    self.home_field.target = self;
    self.home_field.action = @selector(home_changed:);
    size_t count = 0;
    const browser_search_engine *engines = browser_search_engines(&count);
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        [names addObject:@(engines[i].name)];
    }
    self.engine_popup = browser_popup_button(names, self, @selector(engine_changed:));
    self.engine_field = browser_text_field(@"", @"https://example.com/search?q=" BROWSER_SEARCH_QUERY, browser_look_settings_field_w);
    self.engine_field.target = self;
    self.engine_field.action = @selector(engine_url_changed:);
    self.url_title_switch = [NSButton checkboxWithTitle:@"Show the page’s address after its title in the title bar"
                                                 target:self action:@selector(url_in_title_changed:)];
    self.url_title_switch.translatesAutoresizingMaskIntoConstraints = NO;
    self.back_cache_switch = [NSButton checkboxWithTitle:@"Keep the previous page in memory so Back is instant"
                                                  target:self action:@selector(back_cache_changed:)];
    self.back_cache_switch.translatesAutoresizingMaskIntoConstraints = NO;
    size_t agent_count = 0;
    const browser_user_agent *agents = browser_user_agents(&agent_count);
    NSMutableArray<NSString *> *agent_names = [NSMutableArray array];
    for (size_t i = 0; i < agent_count; i++) {
        /* Safari's entry names the version it sends. */
        [agent_names addObject:strcmp(agents[i].id, BROWSER_USER_AGENT_SAFARI) == 0
                                   ? [NSString stringWithFormat:@"%s %@", agents[i].name, self.context.safari_version]
                                   : @(agents[i].name)];
    }
    self.agent_popup = browser_popup_button(agent_names, self, @selector(agent_changed:));
    self.agent_field = browser_text_field(@"", @"Mozilla/5.0 (Macintosh; …) — sent as typed", browser_look_settings_field_w);
    self.agent_field.target = self;
    self.agent_field.action = @selector(agent_string_changed:);
    self.control_switch = [NSButton checkboxWithTitle:@"Allow automation over the control socket" target:self action:@selector(control_changed:)];
    self.control_switch.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        [self labelled:@"Home page:" control:self.home_field],
        [self labelled:@"Search with:" control:self.engine_popup],
        [self labelled:@"Search URL:" control:self.engine_field],
        shared_ui_note(@"Words typed in the address bar are searched with this engine; an address is opened as it is. "
                       @"Custom opens the URL above with the words in place of " BROWSER_SEARCH_QUERY @".", content_w),
        self.url_title_switch,
        self.back_cache_switch,
        shared_ui_note(@"Each tab then holds the page it left, with its own web content process, until it is pushed out. "
                       @"Off, a tab holds only its current page and Back loads the previous address again.", content_w),
        [self labelled:@"Appear as:" control:self.agent_popup],
        [self labelled:@"User agent:" control:self.agent_field],
        shared_ui_note(@"Some sites turn away a browser they do not know. Appearing as Chrome, Firefox or Edge sends that "
                       @"browser’s User-Agent string instead; Custom sends the string above. Applies to the next page load.", content_w),
        self.control_switch,
        shared_ui_note([NSString stringWithFormat:@"Claude Code and other programs on this Mac can then drive the browser over HTTP on %@, "
                        @"a socket only your user account can open: every tab, page, cookie and history row is reachable while this is on. "
                        @"A tab’s status bar shows what was asked of it.", self.context.control.socket_path], content_w),
    ];
}

/*
 * toolbar_rows — the buttons the toolbar can show, each with a checkbox,
 * and Restore Default.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
toolbar_rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    self.toolbar_table = browser_settings_table(self, YES, @[col_name, @"Button", col_status, @"What it does"]);
    /* The names are short and the descriptions long: the last column takes
     * the slack.  The table is never too short to show every button. */
    NSTableColumn *name_col = [self.toolbar_table tableColumnWithIdentifier:col_name];
    name_col.width        = browser_look_settings_button_col_w;
    name_col.resizingMask = NSTableColumnUserResizingMask;
    [self.toolbar_table tableColumnWithIdentifier:col_status].resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
    size_t count = 0;
    browser_toolbar_buttons(&count);
    CGFloat rows_h = (self.toolbar_table.rowHeight + self.toolbar_table.intercellSpacing.height) * (CGFloat)count
                     + NSHeight(self.toolbar_table.headerView.frame) + 2;   /* the bezel's two 1 pt edges */
    [self.toolbar_table.enclosingScrollView.heightAnchor constraintGreaterThanOrEqualToConstant:rows_h].active = YES;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[
        browser_small_button(@"Restore Default", self, @selector(restore_toolbar:))]];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        shared_ui_note(@"The buttons every window’s toolbar shows, in this order around the address field. "
                       @"The address field and the ⋯ menu are always there, and the ⋯ menu keeps its commands "
                       @"whether or not they have a button of their own.", content_w),
        self.toolbar_table.enclosingScrollView,
        buttons,
    ];
}

/*
 * blocking_rows — the blocker's switch and its filter lists.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
blocking_rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    self.adblock_switch = [NSButton checkboxWithTitle:@"Block ads and trackers" target:self action:@selector(adblock_changed:)];
    self.adblock_switch.translatesAutoresizingMaskIntoConstraints = NO;
    self.lists_table = browser_settings_table(self, YES, @[col_name, @"Filter list", col_status, @"Status", col_updated, @"Updated"]);
    self.remove_list_button = browser_small_button(@"Remove", self, @selector(remove_list:));
    NSStackView *list_buttons = [NSStackView stackViewWithViews:@[
        browser_small_button(@"Add List…", self, @selector(add_list:)), self.remove_list_button,
        browser_small_button(@"Update Now", self, @selector(update_lists:))]];
    list_buttons.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        self.adblock_switch,
        shared_ui_note(@"uBlock Origin’s default filter lists, converted to WebKit content rules and applied "
                       @"in WebKit’s network process before a request is made. Lists refresh every few days. "
                       @"Allow a site’s ads from the toolbar’s shield.", content_w),
        self.lists_table.enclosingScrollView,
        list_buttons,
    ];
}

/*
 * plugins_rows — the plugin table and its buttons.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
plugins_rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    self.plugins_note  = shared_ui_note(@"", content_w);
    self.plugins_table = browser_settings_table(self, YES, @[col_name, @"Plugin", col_status, @"Status", col_updated, @"Version"]);
    NSStackView *plugin_buttons = [NSStackView stackViewWithViews:@[
        browser_small_button(@"Open Plugins Folder", self, @selector(open_plugins_folder:)),
        browser_small_button(@"Reload", self, @selector(reload_plugins:))]];
    plugin_buttons.translatesAutoresizingMaskIntoConstraints = NO;
    return @[self.plugins_note, self.plugins_table.enclosingScrollView, plugin_buttons];
}

/*
 * autofill_rows — the MacPass switch, the autofill switch, the addresses
 * and the cards.
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
autofill_rows
{
    CGFloat content_w = browser_look_settings_w - 2 * browser_look_settings_margin;
    self.autofill_switch = [NSButton checkboxWithTitle:@"Offer to fill forms when a field takes focus" target:self action:@selector(autofill_changed:)];
    self.autofill_switch.translatesAutoresizingMaskIntoConstraints = NO;
    self.macpass_switch = [NSButton checkboxWithTitle:@"Fill sign-in forms and one-time codes from MacPass" target:self action:@selector(macpass_changed:)];
    self.macpass_switch.translatesAutoresizingMaskIntoConstraints = NO;
    self.addresses_table = browser_settings_table(self, NO, @[col_name, @"Address", col_status, @"Email", col_updated, @"Phone"]);
    self.edit_address_button   = browser_small_button(@"Edit…", self, @selector(edit_address:));
    self.remove_address_button = browser_small_button(@"Remove", self, @selector(remove_address:));
    NSStackView *address_buttons = [NSStackView stackViewWithViews:@[
        browser_small_button(@"Add Address…", self, @selector(add_address:)), self.edit_address_button, self.remove_address_button]];
    address_buttons.translatesAutoresizingMaskIntoConstraints = NO;
    self.cards_table = browser_settings_table(self, NO, @[col_name, @"Card", col_status, @"Name on card", col_updated, @"Expires"]);
    self.edit_card_button   = browser_small_button(@"Edit…", self, @selector(edit_card:));
    self.remove_card_button = browser_small_button(@"Remove", self, @selector(remove_card:));
    NSStackView *card_buttons = [NSStackView stackViewWithViews:@[
        browser_small_button(@"Add Card…", self, @selector(add_card:)), self.edit_card_button, self.remove_card_button]];
    card_buttons.translatesAutoresizingMaskIntoConstraints = NO;
    return @[
        self.macpass_switch,
        shared_ui_note(@"Needs MacPass with Browser’s plugin, and an unlocked database. Entries whose URL is the site, or a domain it is under, are offered "
                       @"under a sign-in or code field, and by Edit ▸ Fill from MacPass. Off, Browser never contacts MacPass.", content_w),
        self.autofill_switch,
        shared_ui_note(@"Edit ▸ Fill Address and Fill Payment Card fill the form around the focused field at any time. "
                       @"Addresses are kept in the shared Hermit OS database; a card’s number is kept in your macOS "
                       @"Keychain, only its last four digits and expiry in the database.", content_w),
        self.addresses_table.enclosingScrollView,
        address_buttons,
        self.cards_table.enclosingScrollView,
        card_buttons,
    ];
}

/*
 * websites_rows — each site's permissions, zoom and ad allowance
 * (websites_pane.h).
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
websites_rows
{
    self.websites = [[browser_websites_pane alloc] init_with_context:self.context];
    return [self.websites rows];
}

/*
 * cookies_rows — every stored cookie (cookies_pane.h).
 *
 * Output:
 *   the rows.
 */
- (NSArray<NSView *> *)
cookies_rows
{
    self.cookies = [[browser_cookies_pane alloc] init];
    return [self.cookies rows];
}

/* ── The row of sections ────────────────────────────────────────────────── */

/*
 * section_index — which section an identifier names.
 *
 * Inputs:
 *   ident — the identifier
 *
 * Output:
 *   its index, or NSNotFound.
 */
static NSUInteger
section_index(NSString *ident)
{
    for (size_t i = 0; i < sizeof sections / sizeof *sections; i++) {
        if ([sections[i].ident isEqualToString:ident]) {
            return i;
        }
    }
    return NSNotFound;
}

/*
 * tab_label_width — every tab's label width: its widest word, so a label
 * wraps only between words, and never narrower than the tile.  Measured
 * as a label (with its own inset), in the tabs' font.
 *
 * Output:
 *   the width in points.
 */
static CGFloat
tab_label_width(void)
{
    CGFloat width = browser_look_settings_icon;
    for (size_t i = 0; i < sizeof sections / sizeof *sections; i++) {
        for (NSString *word in [sections[i].label componentsSeparatedByString:@" "]) {
            NSTextField *probe = [NSTextField labelWithString:word];
            probe.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
            width = MAX(width, ceil(probe.fittingSize.width));
        }
    }
    return width;
}

/*
 * build_section_row — the tabs, centred in a row under the title with a
 * separator beneath, as Mail's settings row is.  NSToolbar's preference
 * style lays its items out from a 32 pt image box with the label
 * overlapping it and a 5 pt highlight, which no API changes, and a
 * title-bar accessory is capped at 36 pt (measured); so the row is the
 * top of the content view, laid out from the look's own metrics.
 */
- (void)
build_section_row
{
    NSMutableArray<browser_settings_tab *> *tabs = [NSMutableArray array];
    CGFloat label_w = tab_label_width();
    for (size_t i = 0; i < sizeof sections / sizeof *sections; i++) {
        browser_settings_tab *tab = [[browser_settings_tab alloc] init_with_ident:sections[i].ident label:sections[i].label
                                                                            image:tile_icon(sections[i].symbol, sections[i].colour())
                                                                            width:label_w];
        tab.target = self;
        tab.action = @selector(section_chosen:);
        [tabs addObject:tab];
    }
    self.tabs = tabs;
    NSStackView *row = [NSStackView stackViewWithViews:tabs];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment   = NSLayoutAttributeTop;
    row.spacing     = browser_look_settings_tabs_gap;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    NSBox *line = [[NSBox alloc] initWithFrame:NSZeroRect];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *header = [[NSView alloc] initWithFrame:NSZeroRect];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:row];
    [header addSubview:line];
    NSView *root = self.window.contentView;
    [root addSubview:header];
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:header.topAnchor constant:browser_look_settings_bar_pad],
        [row.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [line.topAnchor constraintEqualToAnchor:row.bottomAnchor constant:browser_look_settings_bar_pad],
        [line.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [header.bottomAnchor constraintEqualToAnchor:line.bottomAnchor],
    ]];
    self.header = header;
}

/*
 * section_chosen: — a tab was clicked: show its section.
 *
 * Inputs:
 *   sender — the tab
 */
- (void)
section_chosen:(browser_settings_tab *)sender
{
    [self show_section:sender.ident animate:YES];
}

/*
 * show_section:animate: — put a section's pane in the window, in place of
 * the one there, and size the window to it, its top edge staying put, as
 * Mail's settings do; the title names the section and its tab is the
 * chosen one.  The width stays as the user left it.  A pane with tables
 * gets the height the user last gave it (pane_heights), never less than
 * it needs, and can be made taller; a pane without tables gets just its
 * own height, and only the window's width can change.
 *
 * Inputs:
 *   ident   — the section
 *   animate — whether the window glides to its new size
 */
- (void)
show_section:(NSString *)ident animate:(BOOL)animate
{
    NSUInteger i = section_index(ident);
    if (i == NSNotFound) {
        return;
    }
    NSView *pane = self.panes[i];
    if (pane == self.pane) {
        return;
    }
    [self.pane removeFromSuperview];
    self.pane = pane;
    self.window.title = sections[i].label;
    for (browser_settings_tab *tab in self.tabs) {
        tab.selected = [tab.ident isEqualToString:ident];
    }

    CGFloat least  = self.header.fittingSize.height + pane.fittingSize.height;
    BOOL stretches = pane_stretches(pane);
    self.window.contentMinSize = NSMakeSize(browser_look_settings_w, least);
    self.window.contentMaxSize = NSMakeSize(CGFLOAT_MAX, stretches ? CGFLOAT_MAX : least);
    NSRect frame   = self.window.frame;
    NSRect content = [self.window contentRectForFrameRect:frame];
    content.size.height = stretches ? MAX(least, self.pane_heights[ident].doubleValue) : least;
    NSRect target = [self.window frameRectForContentRect:content];
    target.origin.y = NSMaxY(frame) - target.size.height;
    [self.window setFrame:target display:YES animate:animate && self.window.visible];

    NSView *root = self.window.contentView;
    [root addSubview:pane];
    [NSLayoutConstraint activateConstraints:@[
        [pane.topAnchor constraintEqualToAnchor:self.header.bottomAnchor],
        [pane.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [pane.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        stretches ? [pane.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]
                  : [pane.bottomAnchor constraintLessThanOrEqualToAnchor:root.bottomAnchor],
    ]];
    /* The cookies are read only while their pane is in the window. */
    [self.cookies refresh];
}

/*
 * labelled:control: — a label and a control side by side.
 *
 * Inputs:
 *   label   — the text at the left
 *   control — the control
 *
 * Output:
 *   the row.
 */
- (NSView *)
labelled:(NSString *)label control:(NSView *)control
{
    NSTextField *text = [NSTextField labelWithString:label];
    text.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *row = [NSStackView stackViewWithViews:@[text, control]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    return row;
}

/* ── Showing ────────────────────────────────────────────────────────────── */

/*
 * show — see settings_window.h.
 */
- (void)
show
{
    [self refresh:nil];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

/*
 * refresh: — the controls from their source: on show all of them, on a
 * notification those it is about (the settings on the store's, the lists on
 * the blocker's, the plugins on theirs, the autofill tables on autofill's,
 * which is also posted when an address or card is saved).  A field being
 * edited keeps its text: the change may be the one it is making.
 *
 * Inputs:
 *   note — the notification, or nil for everything
 */
- (void)
refresh:(NSNotification *)note
{
    NSNotificationName name = note.name;
    if (name == nil || [name isEqualToString:browser_store_changed_note]) {
        if (self.home_field.currentEditor == nil) {
            char *home = browser_store_setting(self.context.store, BROWSER_SETTING_HOME, BROWSER_HOME_DEFAULT);
            self.home_field.stringValue = browser_string(home);
            free(home);
        }
        [self refresh_engine];
        [self refresh_agent];
        self.url_title_switch.state = self.context.url_in_title ? NSControlStateValueOn : NSControlStateValueOff;
        self.back_cache_switch.state = self.context.back_cache ? NSControlStateValueOn : NSControlStateValueOff;
        self.control_switch.state   = self.context.control.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        self.macpass_switch.state   = self.context.macpass.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        [self.toolbar_table reloadData];
        [self.websites refresh];
    }
    if (name == nil || [name isEqualToString:browser_adblock_changed]) {
        self.adblock_switch.state = self.context.adblock.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        [self.lists_table reloadData];
        self.remove_list_button.enabled = [self selected_list].custom;
        [self.websites refresh];
    }
    if (name == nil) {
        [self.cookies refresh];
    }
    if (name == nil || [name isEqualToString:browser_plugins_changed]) {
        [self.plugins_table reloadData];
        self.plugins_note.stringValue = [NSString stringWithFormat:
            @"A plugin is a folder in %@ with a plugin.ini naming its script, style sheet or native library. "
            @"Changes take effect on the next page load.", self.context.plugins.directory];
    }
    if (name == nil || [name isEqualToString:browser_autofill_changed]) {
        browser_address_list addresses = self.addresses;
        browser_card_list    cards     = self.cards;
        browser_address_list_free(&addresses);
        browser_card_list_free(&cards);
        browser_store_addresses(self.context.store, &addresses, NULL);
        browser_store_cards(self.context.store, &cards, NULL);
        self.addresses = addresses;
        self.cards     = cards;
        self.autofill_switch.state = self.context.autofill.enabled ? NSControlStateValueOn : NSControlStateValueOff;
        [self.addresses_table reloadData];
        [self.cards_table reloadData];
        [self tableViewSelectionDidChange:[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self.addresses_table]];
        [self tableViewSelectionDidChange:[NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self.cards_table]];
    }
}

/* ── General ────────────────────────────────────────────────────────────── */

/*
 * home_changed: — the home page field.
 *
 * Inputs:
 *   sender — the field
 */
- (void)
home_changed:(id)sender
{
    NSString *value = [self.home_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    browser_store_set_setting(self.context.store, BROWSER_SETTING_HOME, value.UTF8String, NULL);
}

/*
 * refresh_engine — the search engine pop-up and the custom URL field from
 * the settings; the field is editable only while Custom is chosen, and
 * keeps its text while being edited.
 */
- (void)
refresh_engine
{
    char *id = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH, BROWSER_SEARCH_DEFAULT);
    const browser_search_engine *engine = browser_search_engine_find(id);
    free(id);
    size_t count = 0;
    const browser_search_engine *engines = browser_search_engines(&count);
    [self.engine_popup selectItemAtIndex:(NSInteger)(engine - engines)];
    if (self.engine_field.currentEditor == nil) {
        char *custom = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH_CUSTOM, "");
        self.engine_field.stringValue = browser_string(custom);
        free(custom);
    }
    self.engine_field.enabled = strcmp(engine->id, BROWSER_SEARCH_CUSTOM) == 0;
}

/*
 * refresh_agent — the identity pop-up and the custom field from the
 * settings; the field is editable only while Custom is chosen, and keeps
 * its text while being edited.
 */
- (void)
refresh_agent
{
    char *id = browser_store_setting(self.context.store, BROWSER_SETTING_USER_AGENT, BROWSER_USER_AGENT_DEFAULT);
    const browser_user_agent *agent = browser_user_agent_find(id);
    free(id);
    size_t count = 0;
    const browser_user_agent *agents = browser_user_agents(&count);
    [self.agent_popup selectItemAtIndex:(NSInteger)(agent - agents)];
    if (self.agent_field.currentEditor == nil) {
        char *custom = browser_store_setting(self.context.store, BROWSER_SETTING_USER_AGENT_CUSTOM, "");
        self.agent_field.stringValue = browser_string(custom);
        free(custom);
    }
    self.agent_field.enabled = strcmp(agent->id, BROWSER_USER_AGENT_CUSTOM) == 0;
}

/*
 * agent_changed: — the identity pop-up: the setting, the field's state,
 * and every window's web view (through the store's notice).
 *
 * Inputs:
 *   sender — the pop-up
 */
- (void)
agent_changed:(id)sender
{
    size_t count = 0;
    const browser_user_agent *agents = browser_user_agents(&count);
    NSInteger index = self.agent_popup.indexOfSelectedItem;
    if (index >= 0 && (size_t)index < count) {
        browser_store_set_setting(self.context.store, BROWSER_SETTING_USER_AGENT, agents[index].id, NULL);
        browser_store_touched();
        [self refresh_agent];
        if (self.agent_field.enabled) {
            [self.window makeFirstResponder:self.agent_field];
        }
    }
}

/*
 * agent_string_changed: — the custom User-Agent field.
 *
 * Inputs:
 *   sender — the field
 */
- (void)
agent_string_changed:(id)sender
{
    NSString *value = [self.agent_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    browser_store_set_setting(self.context.store, BROWSER_SETTING_USER_AGENT_CUSTOM, value.UTF8String, NULL);
    browser_store_touched();
}

/*
 * url_in_title_changed: — the title-bar switch: every window retitles.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
url_in_title_changed:(NSButton *)sender
{
    self.context.url_in_title = sender.state == NSControlStateValueOn;
}

/*
 * back_cache_changed: — the Back cache switch: every tab applies it.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
back_cache_changed:(NSButton *)sender
{
    self.context.back_cache = sender.state == NSControlStateValueOn;
}

/*
 * control_changed: — the automation switch: the socket opens or closes.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
control_changed:(NSButton *)sender
{
    self.context.control.enabled = sender.state == NSControlStateValueOn;
}

/*
 * engine_changed: — the search engine pop-up: the setting and the custom
 * field's state, focusing the field when Custom is chosen.
 *
 * Inputs:
 *   sender — the pop-up
 */
- (void)
engine_changed:(id)sender
{
    size_t count = 0;
    const browser_search_engine *engines = browser_search_engines(&count);
    NSInteger index = self.engine_popup.indexOfSelectedItem;
    if (index >= 0 && (size_t)index < count) {
        browser_store_set_setting(self.context.store, BROWSER_SETTING_SEARCH, engines[index].id, NULL);
        [self refresh_engine];
        if (self.engine_field.enabled) {
            [self.window makeFirstResponder:self.engine_field];
        }
    }
}

/*
 * engine_url_changed: — the custom search URL field.  A URL without
 * {query} is kept as typed, but searches go to the default engine until
 * it has one (browser_search_url).
 *
 * Inputs:
 *   sender — the field
 */
- (void)
engine_url_changed:(id)sender
{
    NSString *value = [self.engine_field.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    browser_store_set_setting(self.context.store, BROWSER_SETTING_SEARCH_CUSTOM, value.UTF8String, NULL);
}

/* ── Content blocking ───────────────────────────────────────────────────── */

/*
 * adblock_changed: — the global switch.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
adblock_changed:(id)sender
{
    [self.context.adblock set_enabled:self.adblock_switch.state == NSControlStateValueOn];
}

/*
 * selected_list — the filter list selected in its table.
 *
 * Output:
 *   the list, or nil.
 */
- (browser_filter_list *)
selected_list
{
    NSInteger row = self.lists_table.selectedRow;
    NSArray<browser_filter_list *> *lists = self.context.adblock.lists;
    return row >= 0 && (NSUInteger)row < lists.count ? lists[(NSUInteger)row] : nil;
}

/*
 * list_toggled: — a list's checkbox.
 *
 * Inputs:
 *   sender — the checkbox; its tag is the row
 */
- (void)
list_toggled:(NSButton *)sender
{
    NSArray<browser_filter_list *> *lists = self.context.adblock.lists;
    if (sender.tag >= 0 && (NSUInteger)sender.tag < lists.count) {
        [self.context.adblock set_list:lists[(NSUInteger)sender.tag].ident enabled:sender.state == NSControlStateValueOn];
    }
}

/*
 * add_list: — Add List: a tool panel asking for a URL and a name.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
add_list:(id)sender
{
    NSTextField *url   = browser_text_field(@"", @"https://example.com/filters.txt", browser_look_settings_field_w);
    NSTextField *title = browser_text_field(@"", @"Name (optional)", browser_look_settings_field_w);
    NSStackView *content = shared_ui_vstack(@[url, title], shared_look_settings_row_gap);
    __weak browser_settings_window *weak_self = self;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:@"Add Filter List" headline:@"Add Filter List"
                                                      subtitle:@"A list in the Adblock Plus / uBlock Origin syntax, or a hosts file."
                                                        symbol:@"shield.lefthalf.filled" content:content
                                                       buttons:@[@"Add", @"Cancel"] destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        NSString *text = [url.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([weak_self.context.adblock add_list_with_url:text title:title.stringValue] == nil) {
            return @"That is not a URL, or the list is already here.";
        }
        return nil;
    }];
    [panel show_over:self.window];
    [panel.window makeFirstResponder:url];
}

/*
 * remove_list: — Remove the selected custom list.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
remove_list:(id)sender
{
    browser_filter_list *list = [self selected_list];
    if (list.custom) {
        [self.context.adblock remove_list:list.ident];
    }
}

/*
 * update_lists: — Update Now.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
update_lists:(id)sender
{
    [self.context.adblock update_now];
}

/* ── Plugins ────────────────────────────────────────────────────────────── */

/*
 * plugin_toggled: — a plugin's checkbox.
 *
 * Inputs:
 *   sender — the checkbox; its tag is the row
 */
- (void)
plugin_toggled:(NSButton *)sender
{
    NSArray<browser_plugin *> *plugins = self.context.plugins.plugins;
    if (sender.tag >= 0 && (NSUInteger)sender.tag < plugins.count) {
        [self.context.plugins set_plugin:plugins[(NSUInteger)sender.tag].name enabled:sender.state == NSControlStateValueOn];
    }
}

/*
 * open_plugins_folder: — show the plugins folder in the Finder.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
open_plugins_folder:(id)sender
{
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:self.context.plugins.directory isDirectory:YES]];
}

/*
 * reload_plugins: — Reload.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
reload_plugins:(id)sender
{
    [self.context.plugins reload];
}

/* ── Toolbar ────────────────────────────────────────────────────────────── */

/*
 * toolbar_toggled: — a button's checkbox: the toolbar's buttons become
 * the ticked ones, in the table's order, and every window follows.
 *
 * Inputs:
 *   sender — the checkbox; its tag is the row
 */
- (void)
toolbar_toggled:(NSButton *)sender
{
    size_t count = 0;
    const browser_toolbar_button *buttons = browser_toolbar_buttons(&count);
    NSArray<NSString *> *shown = self.context.toolbar_buttons;
    NSMutableArray<NSString *> *chosen = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        BOOL on = (NSInteger)i == sender.tag ? sender.state == NSControlStateValueOn : [shown containsObject:buttons[i].ident];
        if (on) {
            [chosen addObject:buttons[i].ident];
        }
    }
    self.context.toolbar_buttons = chosen;
}

/*
 * restore_toolbar: — Restore Default: the toolbar's own buttons again.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
restore_toolbar:(id)sender
{
    self.context.toolbar_buttons = nil;
}

/* ── Resizing ───────────────────────────────────────────────────────────── */

/*
 * windowDidEndLiveResize: — the user sized the window: a pane with tables
 * keeps that height for the next time it is shown.
 *
 * Inputs:
 *   note — the window's notification
 */
- (void)
windowDidEndLiveResize:(NSNotification *)note
{
    NSUInteger i = [self.panes indexOfObject:self.pane];
    if (i != NSNotFound && pane_stretches(self.pane)) {
        self.pane_heights[sections[i].ident] = @([self.window contentRectForFrameRect:self.window.frame].size.height);
    }
}

/* ── The tables ─────────────────────────────────────────────────────────── */

/*
 * numberOfRowsInTableView: — rows of a table.
 *
 * Inputs:
 *   table — the lists, plugins, toolbar, addresses or cards table
 *
 * Output:
 *   the count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    if (table == self.lists_table) {
        return (NSInteger)self.context.adblock.lists.count;
    }
    if (table == self.plugins_table) {
        return (NSInteger)self.context.plugins.plugins.count;
    }
    if (table == self.toolbar_table) {
        size_t count = 0;
        browser_toolbar_buttons(&count);
        return (NSInteger)count;
    }
    return table == self.addresses_table ? (NSInteger)self.addresses.count : (NSInteger)self.cards.count;
}

/*
 * tableView:viewForTableColumn:row: — a checkbox or a label.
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
    if (table == self.toolbar_table) {
        return [self toolbar_cell:column row:row];
    }
    BOOL lists = table == self.lists_table;
    browser_filter_list *list   = lists ? self.context.adblock.lists[(NSUInteger)row] : nil;
    browser_plugin      *plugin = table == self.plugins_table ? self.context.plugins.plugins[(NSUInteger)row] : nil;
    const browser_address *address = table == self.addresses_table && (NSUInteger)row < self.addresses.count
                                     ? &self.addresses.items[row] : NULL;
    const browser_card    *card    = table == self.cards_table && (NSUInteger)row < self.cards.count
                                     ? &self.cards.items[row] : NULL;

    if ([column.identifier isEqualToString:browser_settings_col_on]) {
        NSButton *box = [table makeViewWithIdentifier:browser_settings_col_on owner:self];
        if (box == nil) {
            box = [NSButton checkboxWithTitle:@"" target:self action:lists ? @selector(list_toggled:) : @selector(plugin_toggled:)];
            box.identifier  = browser_settings_col_on;
            box.controlSize = NSControlSizeSmall;
        }
        box.tag   = row;
        box.state = (lists ? list.enabled : plugin.enabled) ? NSControlStateValueOn : NSControlStateValueOff;
        return box;
    }
    NSTableCellView *cell = browser_settings_text_cell(table, self);
    NSString *text = @"", *tip = nil;
    if (address != NULL) {
        text = [column.identifier isEqualToString:col_name]   ? [browser_autofill address_summary:address]
             : [column.identifier isEqualToString:col_status] ? browser_string(address->email)
                                                              : browser_string(address->phone);
    } else if (card != NULL) {
        text = [column.identifier isEqualToString:col_name]   ? [NSString stringWithFormat:@"Card ending %s", card->last4]
             : [column.identifier isEqualToString:col_status] ? browser_string(card->holder)
                                                              : [NSString stringWithFormat:@"%02d/%d", card->exp_month, card->exp_year];
    } else if ([column.identifier isEqualToString:col_name]) {
        text = lists ? list.title : plugin.name;
        tip  = lists ? list.url : plugin.path;
    } else if ([column.identifier isEqualToString:col_status]) {
        text = lists ? (list.rules == 0       ? list.status
                        : list.duplicates == 0 ? [NSString stringWithFormat:@"%@ — %lu rules", list.status, (unsigned long)list.rules]
                                               : [NSString stringWithFormat:@"%@ — %lu rules, %lu already in other lists",
                                                                            list.status, (unsigned long)list.rules,
                                                                            (unsigned long)list.duplicates])
                     : (plugin.summary.length > 0 ? [NSString stringWithFormat:@"%@ — %@", plugin.status, plugin.summary]
                                                  : plugin.status);
    } else if ([column.identifier isEqualToString:col_updated]) {
        text = lists ? (list.updated != nil ? shared_ui_format_date((int64_t)list.updated.timeIntervalSince1970, shared_ui_date_list) : @"never")
                     : plugin.version;
    }
    cell.textField.stringValue = text;
    cell.toolTip = tip;
    return cell;
}

/*
 * toolbar_cell:row: — a Settings ▸ Toolbar cell: the button's checkbox
 * (ticked when the toolbar shows it), its name, or what it does (the
 * command's tooltip).
 *
 * Inputs:
 *   column — the column
 *   row    — the row: an index into browser_toolbar_buttons
 *
 * Output:
 *   the cell view.
 */
- (NSView *)
toolbar_cell:(NSTableColumn *)column row:(NSInteger)row
{
    size_t count = 0;
    const browser_toolbar_button *button = &browser_toolbar_buttons(&count)[row];
    if ([column.identifier isEqualToString:browser_settings_col_on]) {
        NSButton *box = [self.toolbar_table makeViewWithIdentifier:browser_settings_col_on owner:self];
        if (box == nil) {
            box = [NSButton checkboxWithTitle:@"" target:self action:@selector(toolbar_toggled:)];
            box.identifier  = browser_settings_col_on;
            box.controlSize = NSControlSizeSmall;
        }
        box.tag   = row;
        box.state = [self.context.toolbar_buttons containsObject:button->ident] ? NSControlStateValueOn : NSControlStateValueOff;
        return box;
    }
    NSTableCellView *cell = browser_settings_text_cell(self.toolbar_table, self);
    BOOL name = [column.identifier isEqualToString:col_name];
    cell.textField.stringValue = name ? button->label : shared_command_tooltip(button->ident);
    cell.toolTip = name ? nil : cell.textField.stringValue;   /* a description may be cut short */
    return cell;
}

/*
 * tableViewSelectionDidChange: — Remove follows the selection.
 *
 * Inputs:
 *   note — the table's notification
 */
- (void)
tableViewSelectionDidChange:(NSNotification *)note
{
    if (note.object == self.lists_table) {
        self.remove_list_button.enabled = [self selected_list].custom;
    } else if (note.object == self.addresses_table) {
        BOOL any = [self selected_address] != NULL;
        self.edit_address_button.enabled   = any;
        self.remove_address_button.enabled = any;
    } else if (note.object == self.cards_table) {
        BOOL any = [self selected_card] != NULL;
        self.edit_card_button.enabled   = any;
        self.remove_card_button.enabled = any;
    }
}

/*
 * tableView:shouldEditTableColumn:row: — no cell edits in place; the
 * Edit… buttons open a panel.
 */
- (BOOL)
tableView:(NSTableView *)table shouldEditTableColumn:(NSTableColumn *)column row:(NSInteger)row
{
    return NO;
}

/*
 * row_activated: — a double-click on an address or card edits it.
 *
 * Inputs:
 *   sender — the table
 */
- (void)
row_activated:(id)sender
{
    if (sender == self.addresses_table) {
        [self edit_address:sender];
    } else if (sender == self.cards_table) {
        [self edit_card:sender];
    }
}

/* ── Autofill ───────────────────────────────────────────────────────────── */

/*
 * macpass_changed: — the MacPass switch.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
macpass_changed:(NSButton *)sender
{
    self.context.macpass.enabled = sender.state == NSControlStateValueOn;
}

/*
 * autofill_changed: — the switch.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
autofill_changed:(NSButton *)sender
{
    self.context.autofill.enabled = sender.state == NSControlStateValueOn;
}

/*
 * selected_address — the address chosen in its table.
 *
 * Output:
 *   the address, or NULL.
 */
- (const browser_address *)
selected_address
{
    NSInteger row = self.addresses_table.selectedRow;
    return row >= 0 && (NSUInteger)row < self.addresses.count ? &self.addresses.items[row] : NULL;
}

/*
 * selected_card — the card chosen in its table.
 *
 * Output:
 *   the card, or NULL.
 */
- (const browser_card *)
selected_card
{
    NSInteger row = self.cards_table.selectedRow;
    return row >= 0 && (NSUInteger)row < self.cards.count ? &self.cards.items[row] : NULL;
}

/*
 * address_panel: — the panel that adds or edits an address.
 *
 * Inputs:
 *   existing — the address to edit, or NULL to add one
 */
- (void)
address_panel:(const browser_address *)existing
{
    NSArray<NSString *> *labels = @[@"First name", @"Last name", @"Organization", @"Street address", @"City",
                                    @"State / region", @"Postal code", @"Country", @"Email", @"Phone"];
    const char *const current[] = {
        existing ? existing->given_name : "", existing ? existing->family_name : "", existing ? existing->organization : "",
        existing ? existing->street : "", existing ? existing->city : "", existing ? existing->region : "",
        existing ? existing->postal_code : "", existing ? existing->country : "", existing ? existing->email : "",
        existing ? existing->phone : "",
    };
    NSMutableArray<NSTextField *> *fields = [NSMutableArray array];
    NSMutableArray<NSView *> *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < labels.count; i++) {
        NSTextField *field = browser_text_field(browser_string(current[i]), labels[i], browser_look_settings_field_w);
        [fields addObject:field];
        [rows addObject:field];
    }
    NSStackView *content = shared_ui_vstack(rows, shared_look_settings_row_gap);
    int64_t id = existing != NULL ? existing->id : 0;
    __weak browser_settings_window *weak_self = self;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:existing ? @"Edit Address" : @"Add Address"
                                                      headline:existing ? @"Edit Address" : @"Add Address"
                                                      subtitle:@"Each line fills the matching field of a form; leave what you do not use empty."
                                                        symbol:@"person.crop.rectangle" content:content
                                                       buttons:@[existing ? @"Save" : @"Add", @"Cancel"] destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        NSString *(^text)(NSUInteger) = ^NSString *(NSUInteger i) {
            return [fields[i].stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        };
        browser_address a = {
            .id = id, .given_name = (char *)text(0).UTF8String, .family_name = (char *)text(1).UTF8String,
            .organization = (char *)text(2).UTF8String, .street = (char *)text(3).UTF8String, .city = (char *)text(4).UTF8String,
            .region = (char *)text(5).UTF8String, .postal_code = (char *)text(6).UTF8String, .country = (char *)text(7).UTF8String,
            .email = (char *)text(8).UTF8String, .phone = (char *)text(9).UTF8String, .created_at = time(NULL),
        };
        char *err = NULL;
        int rc = id > 0 ? browser_store_address_update(weak_self.context.store, &a, &err)
                        : (browser_store_address_add(weak_self.context.store, &a, &err) > 0 ? 0 : -1);
        if (rc != 0) {
            NSString *why = browser_string(err);
            free(err);
            return why;
        }
        [NSNotificationCenter.defaultCenter postNotificationName:browser_autofill_changed object:weak_self];
        return nil;
    }];
    [panel show_over:self.window];
    [panel.window makeFirstResponder:fields.firstObject];
}

/*
 * add_address: — Add Address….
 */
- (void)
add_address:(id)sender
{
    [self address_panel:NULL];
}

/*
 * edit_address: — Edit… the selected address.
 */
- (void)
edit_address:(id)sender
{
    const browser_address *address = [self selected_address];
    if (address != NULL) {
        [self address_panel:address];
    }
}

/*
 * remove_address: — Remove the selected address, after asking.
 */
- (void)
remove_address:(id)sender
{
    const browser_address *address = [self selected_address];
    if (address == NULL) {
        return;
    }
    int64_t id = address->id;
    __weak browser_settings_window *weak_self = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Remove “%@”?", [browser_autofill address_summary:address]],
                      @"The address is removed from the shared database.", @"Remove", YES, ^(BOOL confirmed) {
        if (confirmed) {
            browser_store_address_remove(weak_self.context.store, id, NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_autofill_changed object:weak_self];
        }
    });
}

/*
 * card_panel: — the panel that adds or edits a card.  The number is asked
 * for in full and goes to the Keychain; editing shows it masked and keeps
 * the stored number unless a new one is typed.
 *
 * Inputs:
 *   existing — the card to edit, or NULL to add one
 */
- (void)
card_panel:(const browser_card *)existing
{
    NSTextField *holder = browser_text_field(existing ? browser_string(existing->holder) : @"", @"Name on card", browser_look_settings_field_w);
    NSTextField *number = browser_text_field(@"", existing ? [NSString stringWithFormat:@"•••• •••• •••• %s (unchanged)", existing->last4]
                                                           : @"Card number", browser_look_settings_field_w);
    NSTextField *month  = browser_text_field(existing ? [NSString stringWithFormat:@"%02d", existing->exp_month] : @"", @"MM", 60);
    NSTextField *year   = browser_text_field(existing ? [NSString stringWithFormat:@"%d", existing->exp_year] : @"", @"YYYY", 80);
    NSStackView *expiry = [NSStackView stackViewWithViews:@[[NSTextField labelWithString:@"Expires"], month, year]];
    expiry.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *content = shared_ui_vstack(@[holder, number, expiry], shared_look_settings_row_gap);
    int64_t id = existing != NULL ? existing->id : 0;
    NSString *old_last4 = existing != NULL ? browser_string(existing->last4) : nil;
    __weak browser_settings_window *weak_self = self;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:existing ? @"Edit Card" : @"Add Card"
                                                      headline:existing ? @"Edit Card" : @"Add Card"
                                                      subtitle:@"The number is kept in your macOS Keychain; the security code is never stored."
                                                        symbol:@"creditcard" content:content
                                                       buttons:@[existing ? @"Save" : @"Add", @"Cancel"] destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        NSString *typed  = [number.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *digits = typed.length > 0 ? [browser_autofill card_number_valid:typed] : nil;
        if (typed.length > 0 && digits == nil) {
            return @"That is not a card number.";
        }
        if (id == 0 && digits == nil) {
            return @"Type the card number.";
        }
        browser_card c = {
            .id = id, .holder = (char *)holder.stringValue.UTF8String,
            .last4 = (char *)(digits != nil ? [digits substringFromIndex:digits.length - 4] : old_last4).UTF8String,
            .exp_month = month.intValue, .exp_year = year.intValue, .created_at = time(NULL),
        };
        char *err = NULL;
        int64_t saved = id;
        int rc = id > 0 ? browser_store_card_update(weak_self.context.store, &c, &err)
                        : ((saved = browser_store_card_add(weak_self.context.store, &c, &err)) > 0 ? 0 : -1);
        if (rc != 0) {
            NSString *why = browser_string(err);
            free(err);
            return why;
        }
        if (digits != nil && ![browser_autofill set_card_number:digits for_card:saved]) {
            if (id == 0) {
                browser_store_card_remove(weak_self.context.store, saved, NULL);
            }
            return @"The Keychain refused the number.";
        }
        [NSNotificationCenter.defaultCenter postNotificationName:browser_autofill_changed object:weak_self];
        return nil;
    }];
    [panel show_over:self.window];
    [panel.window makeFirstResponder:existing ? holder : number];
}

/*
 * add_card: — Add Card….
 */
- (void)
add_card:(id)sender
{
    [self card_panel:NULL];
}

/*
 * edit_card: — Edit… the selected card.
 */
- (void)
edit_card:(id)sender
{
    const browser_card *card = [self selected_card];
    if (card != NULL) {
        [self card_panel:card];
    }
}

/*
 * remove_card: — Remove the selected card, and its number from the
 * Keychain, after asking.
 */
- (void)
remove_card:(id)sender
{
    const browser_card *card = [self selected_card];
    if (card == NULL) {
        return;
    }
    int64_t id = card->id;
    __weak browser_settings_window *weak_self = self;
    shared_ui_confirm(self.window, [NSString stringWithFormat:@"Remove the card ending %s?", card->last4],
                      @"Its record leaves the shared database and its number your Keychain.", @"Remove", YES, ^(BOOL confirmed) {
        if (confirmed) {
            [browser_autofill remove_card_number:id];
            browser_store_card_remove(weak_self.context.store, id, NULL);
            [NSNotificationCenter.defaultCenter postNotificationName:browser_autofill_changed object:weak_self];
        }
    });
}

@end
