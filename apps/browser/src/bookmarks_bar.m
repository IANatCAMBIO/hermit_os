/*
 * bookmarks_bar.m — see bookmarks_bar.h.
 */

#import "bookmarks_bar.h"
#import "commands.h"
#import "ui_util.h"
#import "favicons.h"
#import "look.h"
#import "shared_ui.h"
#import "shared_tool_panel.h"

#include "url_input.h"

/*
 * bookmarks_scroll_view — the bar's scroll view: a wheel or trackpad in
 * either direction scrolls it sideways (there is nowhere else to go), with
 * no scroller and no bounce.
 */
@interface bookmarks_scroll_view : NSScrollView
@end

@implementation bookmarks_scroll_view

/*
 * scrollWheel: — scroll sideways by the event's horizontal delta, or its
 * vertical one for a mouse wheel; line deltas (a mouse) are scaled by
 * browser_look_bookmarks_bar_wheel_step, precise ones (a trackpad) used
 * as they are.
 *
 * Inputs:
 *   event — the wheel event
 */
- (void)
scrollWheel:(NSEvent *)event
{
    CGFloat delta = event.scrollingDeltaX != 0.0 ? event.scrollingDeltaX : event.scrollingDeltaY;
    if (!event.hasPreciseScrollingDeltas) {
        delta *= browser_look_bookmarks_bar_wheel_step;
    }
    NSClipView *clip = self.contentView;
    CGFloat most = MAX(0.0, NSWidth(self.documentView.frame) - NSWidth(clip.bounds));
    NSPoint origin = clip.bounds.origin;
    origin.x = MIN(most, MAX(0.0, origin.x - delta));
    [clip scrollToPoint:origin];
    [self reflectScrolledClipView:clip];
}

@end

@interface browser_bookmarks_bar ()
@property (nonatomic, strong) browser_context *context;
@property (nonatomic, strong) bookmarks_scroll_view *scroll; /* scrolls sideways when the window is too narrow */
@property (nonatomic, strong) NSButton       *arrow;       /* at the right edge while there is more that way */
@property (nonatomic, strong) NSView         *container;   /* the buttons, exactly as wide as they are */
@property (nonatomic, strong) NSMutableArray<NSButton *> *bar_buttons;
@property (nonatomic, strong) NSMutableArray<NSString *> *urls;      /* per bookmark button, "" for a folder */
@property (nonatomic, strong) NSMutableArray<NSMenu *>   *menus;     /* per folder button, nil for a bookmark */
@property (nonatomic, assign) BOOL            stale;       /* built before the last change: built again when laid out */
@end

@implementation browser_bookmarks_bar

/*
 * init_with_context: — see bookmarks_bar.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
{
    if ((self = [super initWithFrame:NSMakeRect(0, 0, browser_look_window_w, browser_look_bookmarks_bar_h)]) == nil) {
        return nil;
    }
    _context = context;
    _scroll  = [[bookmarks_scroll_view alloc] initWithFrame:self.bounds];
    _scroll.drawsBackground       = NO;
    _scroll.hasHorizontalScroller = NO;
    _scroll.hasVerticalScroller   = NO;
    _scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    _scroll.contentView.postsBoundsChangedNotifications = YES;
    [self addSubview:_scroll];
    _arrow = [NSButton buttonWithImage:shared_ui_symbol(@"chevron.right", shared_look_ui_font) target:self action:@selector(arrow_clicked:)];
    _arrow.bordered    = NO;
    _arrow.toolTip     = @"More bookmarks";
    _arrow.contentTintColor = NSColor.secondaryLabelColor;
    [self addSubview:_arrow];
    [self rebuild];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrolled:) name:NSViewBoundsDidChangeNotification
                                             object:_scroll.contentView];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:browser_store_changed_note object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(icon_changed:) name:browser_favicon_changed object:nil];
    return self;
}

/*
 * dealloc — stop listening.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * buttons — see bookmarks_bar.h.
 */
- (NSArray<NSButton *> *)
buttons
{
    [self rebuild_if_stale];
    return self.bar_buttons;
}

/*
 * layout — a bar out of date is built again, then the scroll view fills the
 * bar, less the arrow's strip at the right while the buttons run past the
 * edge; the arrow sits in that strip.  AppKit lays out only windows on
 * screen, so of a window's tabs, each with a bar, one does the work.
 */
- (void)
layout
{
    [self rebuild_if_stale];
    [super layout];
    CGFloat bar_w = NSWidth(self.bounds), bar_h = NSHeight(self.bounds);
    NSClipView *clip = self.scroll.contentView;
    BOOL more = NSWidth(self.container.frame) - NSMinX(clip.bounds) > bar_w + 0.5;
    self.arrow.hidden = !more;
    self.scroll.frame = NSMakeRect(0, 0, more ? bar_w - browser_look_bookmarks_bar_arrow_w : bar_w, bar_h);
    self.arrow.frame  = NSMakeRect(bar_w - browser_look_bookmarks_bar_arrow_w, 0, browser_look_bookmarks_bar_arrow_w, bar_h);
    /* Narrower content than the scroll position allows: pull it back. */
    CGFloat most = MAX(0.0, NSWidth(self.container.frame) - NSWidth(clip.bounds));
    if (NSMinX(clip.bounds) > most) {
        [clip scrollToPoint:NSMakePoint(most, 0)];
        [self.scroll reflectScrolledClipView:clip];
    }
}

/*
 * scrolled: — the bar scrolled: the arrow may need to come or go.
 *
 * Inputs:
 *   note — NSViewBoundsDidChangeNotification from the clip view
 */
- (void)
scrolled:(NSNotification *)note
{
    self.needsLayout = YES;
}

/*
 * arrow_clicked: — the arrow: scroll one bar's width to the right.
 *
 * Inputs:
 *   sender — the arrow
 */
- (void)
arrow_clicked:(NSButton *)sender
{
    NSClipView *clip = self.scroll.contentView;
    CGFloat most = MAX(0.0, NSWidth(self.container.frame) - NSWidth(clip.bounds));
    [clip scrollToPoint:NSMakePoint(MIN(most, NSMinX(clip.bounds) + NSWidth(clip.bounds)), 0)];
    [self.scroll reflectScrolledClipView:clip];
}

/*
 * rebuild_if_stale — build the buttons again if anything changed since.
 */
- (void)
rebuild_if_stale
{
    if (self.stale) {
        [self rebuild];
    }
}

/*
 * changed: — the bookmarks changed: the buttons are out of date.
 *
 * Inputs:
 *   note — unused
 */
- (void)
changed:(NSNotification *)note
{
    self.stale       = YES;
    self.needsLayout = YES;
}

/*
 * icon_changed: — a site's icon became known: the buttons and menu items
 * for its pages take it; nothing is rebuilt (an icon's size is fixed, so
 * nothing moves), except in a window off screen, when it is next shown.
 *
 * Inputs:
 *   note — browser_favicon_changed, its userInfo naming the host
 */
- (void)
icon_changed:(NSNotification *)note
{
    if (self.stale || !self.window.isVisible) {
        [self changed:nil];
        return;
    }
    NSString *host = note.userInfo[@"host"];
    for (NSUInteger i = 0; i < self.urls.count; i++) {
        if ([browser_favicon_host(self.urls[i]) isEqualToString:host]) {
            self.bar_buttons[i].image = [self.context.favicons icon_for_url:self.urls[i]] ?: [browser_favicons placeholder];
        }
    }
    for (id menu in self.menus) {
        if (menu != NSNull.null) {
            refresh_menu_icons(menu, host, self.context.favicons);
        }
    }
}

/*
 * refresh_menu_icons — give a folder menu's items for a host their icon,
 * submenus included.
 *
 * Inputs:
 *   menu     — the menu
 *   host     — the site
 *   favicons — the icons
 */
static void
refresh_menu_icons(NSMenu *menu, NSString *host, browser_favicons *favicons)
{
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu != nil) {
            refresh_menu_icons(item.submenu, host, favicons);
        } else if ([browser_favicon_host(item.toolTip) isEqualToString:host]) {
            item.image = [favicons icon_for_url:item.toolTip] ?: [browser_favicons placeholder];
        }
    }
}

/*
 * bookmark_item — a menu item that opens a bookmark, with its site's icon.
 */
static NSMenuItem *
bookmark_item(const browser_bookmark *b, browser_favicons *favicons)
{
    NSString *url   = browser_string(b->url);
    NSString *title = browser_string(b->title);
    NSMenuItem *item = shared_command_menu_item(@"open-url", url);
    item.title   = title.length > 0 ? title : url;
    item.image   = [favicons icon_for_url:url] ?: [browser_favicons placeholder];
    item.toolTip = url;
    return item;
}

/*
 * browser_bookmark_menu_fill — see bookmarks_bar.h.
 */
void
browser_bookmark_menu_fill(NSMenu *menu, const browser_bookmark_list *list, int64_t parent, browser_favicons *favicons)
{
    for (size_t i = 0; i < list->count; i++) {
        const browser_bookmark *b = &list->items[i];
        if (b->parent_id != parent) {
            continue;
        }
        if (!browser_bookmark_is_folder(b)) {
            [menu addItem:bookmark_item(b, favicons)];
            continue;
        }
        NSString *title = browser_string(b->title);
        NSMenu *sub = [[NSMenu alloc] initWithTitle:title];
        browser_bookmark_menu_fill(sub, list, b->id, favicons);
        NSMenuItem *holder = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
        holder.submenu = sub;
        holder.image   = shared_ui_symbol(@"folder", shared_look_ui_font);
        [menu addItem:holder];
    }
}

/*
 * browser_bookmark_panel — see bookmarks_bar.h.
 */
void
browser_bookmark_panel(NSWindow *over, browser_store *store, int64_t bookmark_id,
                       NSString *title, NSString *url, int64_t parent_id)
{
    /* The top level (the default), the toolbar folder (on offer even
     * before it exists, as the way onto the bar), then every folder's
     * path.  The bookmark's own folder is the one shown first. */
    NSString *top = @"Bookmarks";
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithObjects:top, @BROWSER_BOOKMARKS_TOOLBAR, nil];
    NSString *current = top;
    browser_bookmark_list all = { 0 };
    browser_store_bookmarks(store, NULL, &all, NULL);
    for (size_t i = 0; i < all.count; i++) {
        if (!browser_bookmark_is_folder(&all.items[i])) {
            continue;
        }
        char *path = browser_bookmark_list_path(&all, all.items[i].id);
        NSString *name = browser_string(path);
        free(path);
        if (name.length > 0 && ![names containsObject:name]) {
            [names addObject:name];
        }
        if (all.items[i].id == parent_id && name.length > 0) {
            current = name;
        }
    }
    browser_bookmark_list_free(&all);

    NSTextField *title_field   = browser_text_field(title ?: @"", @"Title", browser_look_settings_field_w);
    NSTextField *address_field = browser_text_field(url ?: @"", @"Address", browser_look_settings_field_w);
    NSComboBox  *folder        = [[NSComboBox alloc] initWithFrame:NSZeroRect];
    folder.font           = [NSFont systemFontOfSize:shared_look_ui_font];
    folder.controlSize    = NSControlSizeSmall;
    folder.completes      = YES;
    folder.placeholderString = @"Folder";
    folder.stringValue    = current;
    folder.translatesAutoresizingMaskIntoConstraints = NO;
    [folder addItemsWithObjectValues:names];
    [folder.widthAnchor constraintEqualToConstant:browser_look_settings_field_w].active = YES;
    NSGridView *content = browser_form(@[@"Title:", @"Address:", @"Folder:"], @[title_field, address_field, folder]);

    BOOL editing = bookmark_id != 0;
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:editing ? @"Edit Bookmark" : @"Add Bookmark"
                                                      headline:@"" subtitle:nil symbol:nil content:content
                                                       buttons:@[editing ? @"Save" : @"Add", @"Cancel"]
                                                   destructive:-1 handler:^NSString *(NSInteger index) {
        if (index != 0) {
            return nil;
        }
        /* An empty query URL: words that are not an address give NULL
         * rather than a search page. */
        char *address = browser_url_from_input(address_field.stringValue.UTF8String, "");
        if (address == NULL) {
            return @"Enter a web address, such as example.com.";
        }
        NSString *name = [folder.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([name isEqualToString:top]) {
            name = @"";
        }
        char   *err    = NULL;
        int64_t parent = 0;
        int     failed = browser_store_folder_by_path(store, name.UTF8String, 1, &parent, &err) < 0;
        if (!failed && editing) {
            failed = browser_store_bookmark_update(store, bookmark_id, title_field.stringValue.UTF8String,
                                                   address, &err) != 0
                  || (parent != parent_id && browser_store_bookmark_move(store, bookmark_id, parent, 0, &err) != 0);
        } else if (!failed) {
            failed = browser_store_bookmark_add(store, title_field.stringValue.UTF8String, address,
                                                parent, time(NULL), &err) < 0;
        }
        free(address);
        browser_store_touched();   /* an edit may have half-landed: show what the store holds */
        if (failed) {
            NSString *why = browser_string(err);
            free(err);
            return why;
        }
        return nil;
    }];
    [panel show_over:over];
    [panel.window makeFirstResponder:title_field];
}

/*
 * bookmarks_toolbar_id — the top-level folder the bar shows
 * (BROWSER_BOOKMARKS_TOOLBAR) in a list.
 *
 * Inputs:
 *   list — the whole tree
 *
 * Output:
 *   its id, or 0 when there is none.
 */
static int64_t
bookmarks_toolbar_id(const browser_bookmark_list *list)
{
    for (size_t i = 0; i < list->count; i++) {
        const browser_bookmark *b = &list->items[i];
        if (b->parent_id == 0 && browser_bookmark_is_folder(b) && strcmp(b->title, BROWSER_BOOKMARKS_TOOLBAR) == 0) {
            return b->id;
        }
    }
    return 0;
}

/*
 * make_button — a bar button in Files' style: recessed, small text, an
 * icon at the left.
 *
 * Inputs:
 *   title — the text
 *   image — the icon
 *
 * Output:
 *   the button, sized to fit.
 */
static NSButton *
make_button(NSString *title, NSImage *image)
{
    NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
    button.title         = title;
    button.image         = image;
    button.imagePosition = NSImageLeft;
    button.bezelStyle    = NSBezelStyleRecessed;
    [button setButtonType:NSButtonTypeMomentaryPushIn];
    button.font = [NSFont systemFontOfSize:shared_look_ui_font];
    [button sizeToFit];
    return button;
}

/*
 * rebuild — the buttons from the store: the Bookmarks Toolbar folder's
 * contents in order, a button per bookmark and per folder.
 */
- (void)
rebuild
{
    self.stale = NO;
    [self.container removeFromSuperview];
    self.bar_buttons = [NSMutableArray array];
    self.urls        = [NSMutableArray array];
    self.menus       = [NSMutableArray array];
    CGFloat bar_h = NSHeight(self.bounds);
    self.container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(self.bounds), bar_h)];

    browser_bookmark_list list = { 0 };
    browser_store_bookmarks(self.context.store, NULL, &list, NULL);
    int64_t toolbar = bookmarks_toolbar_id(&list);
    CGFloat x = browser_look_bookmarks_bar_pad;
    for (size_t i = 0; toolbar > 0 && i < list.count; i++) {
        const browser_bookmark *b = &list.items[i];
        if (b->parent_id != toolbar) {
            continue;
        }
        NSString *title = browser_string(b->title);
        NSButton *button;
        if (browser_bookmark_is_folder(b)) {
            NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
            browser_bookmark_menu_fill(menu, &list, b->id, self.context.favicons);
            button = make_button(title, shared_ui_symbol(@"folder", shared_look_ui_font));
            button.action = @selector(folder_clicked:);
            [self.urls addObject:@""];
            [self.menus addObject:menu];
        } else {
            NSString *url = browser_string(b->url);
            button = make_button(title.length > 0 ? title : url,
                                 [self.context.favicons icon_for_url:url] ?: [browser_favicons placeholder]);
            button.toolTip = url;
            button.action  = @selector(bookmark_clicked:);
            [self.urls addObject:url];
            [self.menus addObject:(id)NSNull.null];
        }
        button.target = self;
        button.tag    = (NSInteger)self.bar_buttons.count;
        [self.bar_buttons addObject:button];
        x = [self place:button at:x];
    }
    browser_bookmark_list_free(&list);
    self.container.frame = NSMakeRect(0, 0, x, bar_h);
    self.scroll.documentView = self.container;
    self.needsLayout = YES;
}

/*
 * place:at: — put a button in the container, centred on the bar's
 * height.
 *
 * Inputs:
 *   button — the button, already sized
 *   x      — where its left edge goes
 *
 * Output:
 *   where the next one goes.
 */
- (CGFloat)
place:(NSButton *)button at:(CGFloat)x
{
    NSRect r = button.frame;
    r.size.height = MIN(r.size.height, NSHeight(self.bounds) - 4);
    r.origin      = NSMakePoint(x, (NSHeight(self.bounds) - r.size.height) / 2);
    button.frame  = r;
    [self.container addSubview:button];
    return x + r.size.width + browser_look_bookmarks_bar_gap;
}

/*
 * bookmark_clicked: — a bookmark button: open it.
 *
 * Inputs:
 *   sender — the button (tag = its index)
 */
- (void)
bookmark_clicked:(NSButton *)sender
{
    NSUInteger i = (NSUInteger)sender.tag;
    NSURL *url = i < self.urls.count ? [NSURL URLWithString:self.urls[i]] : nil;
    if (url != nil && self.selection_handler != nil) {
        self.selection_handler(url, browser_in_new_tab());
    }
}

/*
 * folder_clicked: — a folder button: its bookmarks drop down from the
 * button's lower-left corner.  NSButton is flipped, so that corner is
 * (0, height); the menu's first item lands at the location given, and its
 * glass runs browser_look_bookmarks_bar_menu_pad above that, so the
 * location goes that much lower for the menu's edge to meet the button's.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
folder_clicked:(NSButton *)sender
{
    NSUInteger i = (NSUInteger)sender.tag;
    NSMenu *menu = i < self.menus.count && self.menus[i] != (id)NSNull.null ? self.menus[i] : nil;
    [menu popUpMenuPositioningItem:nil
                        atLocation:NSMakePoint(0, NSHeight(sender.bounds) + browser_look_bookmarks_bar_menu_pad)
                            inView:sender];
}

@end
