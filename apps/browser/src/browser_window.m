/*
 * browser_window.m — see browser_window.h.
 */

#import "blocker_popover.h"
#import "bookmarks_bar.h"
#import "browser_window.h"
#import "certificate_panel.h"
#import "commands.h"
#import "control.h"
#import "automation_popover.h"
#import "downloads_popover.h"
#import "look.h"
#import "reader_mode.h"
#import "shared_tool_panel.h"

#include "identity.h"
#include "plugin_api.h"
#include "downloads.h"
#include "url_input.h"
#include "user_agent.h"

/* The toolbar's own identifiers (command items use the command table's).   */
static NSString *const toolbar_ident         = @"browser.tab";
static NSString *const address_item_ident    = @"browser.address";
static NSString *const overflow_item_ident   = @"browser.overflow";   /* the ⋯ menu at the toolbar's right */
static NSString *const start_page_name       = @"new_tab";            /* resources/new_tab.html: a new tab's page */
static NSString *const blocker_item_ident    = @"content-blocker";    /* the shield before it: the command's own */
static NSString *const tabbing_ident         = @"browser.tabs";
static NSString *const tabbing_private_ident = @"browser.tabs.private";

/*
 * WebKit's back/forward cache switch: no public API, but the preference
 * behind it has been in WKPreferences since the page cache was added.
 * Called only after respondsToSelector:, so a WebKit without it keeps
 * its default (the cache on).
 */
@interface WKPreferences (browser_back_cache)
@property (nonatomic, setter=_setUsesPageCache:) BOOL _usesPageCache;
@end

/*
 * WebKit's spare web content process: no public API, but WKProcessPool
 * has had these since macOS 10.12 (WKProcessPoolPrivate.h).  Called only
 * after respondsToSelector:, so a WebKit without them starts each
 * process when a page needs it, as before.
 */
@interface WKProcessPool (browser_prewarm)
@property (nonatomic, readonly) BOOL _hasPrewarmedWebProcess;
- (void)_warmInitialProcess;
@end

/*
 * WebKit's feature switches: no public API, the list behind Safari's
 * Feature Flags (WKPreferencesPrivate.h).  Called only after
 * respondsToSelector:, so a WebKit without them keeps its defaults.
 */
@interface WKPreferences (browser_features)
+ (NSArray *)_features;
- (void)_setEnabled:(BOOL)enabled forFeature:(id)feature;
- (BOOL)_isEnabledForFeature:(id)feature;
@end

/* The features switched, by WebKit's keys (macOS 26; both off by default). */
static NSString *const link_prefetch_feature = @"LinkPrefetchEnabled";
static NSString *const speculation_feature   = @"SpeculationRulesPrefetchEnabled";

/*
 * apply_feature — switch one of WebKit's features, if this WebKit has it.
 *
 * Inputs:
 *   preferences — the web view's preferences
 *   key         — the feature's key
 *   on          — on or off
 */
static void
apply_feature(WKPreferences *preferences, NSString *key, BOOL on)
{
    static NSMutableDictionary<NSString *, id> *found;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        found = [NSMutableDictionary dictionary];
        if (![WKPreferences respondsToSelector:@selector(_features)]
            || ![WKPreferences instancesRespondToSelector:@selector(_setEnabled:forFeature:)]
            || ![WKPreferences instancesRespondToSelector:@selector(_isEnabledForFeature:)]) {
            return;
        }
        for (id feature in [WKPreferences _features]) {
            NSString *name = [feature valueForKey:@"key"];
            if ([name isEqualToString:link_prefetch_feature] || [name isEqualToString:speculation_feature]) {
                found[name] = feature;
            }
        }
    });
    id feature = found[key];
    if (feature != nil && [preferences _isEnabledForFeature:feature] != on) {
        [preferences _setEnabled:on forFeature:feature];
    }
}

/*
 * apply_loading — the Settings ▸ Loading switches WebKit itself carries
 * out: whether the pages a web view leaves stay suspended in memory (each
 * with its web content process) for Back, where stopping drops those
 * already held, and whether it fetches what pages ask to have fetched
 * ahead, which a private window never does.
 *
 * Inputs:
 *   preferences — the web view's preferences
 *   context     — the settings
 *   is_private  — a private window's web view
 */
static void
apply_loading(WKPreferences *preferences, browser_context *context, BOOL is_private)
{
    BOOL keep = context.back_cache;
    if ([preferences respondsToSelector:@selector(_setUsesPageCache:)] && preferences._usesPageCache != keep) {
        preferences._usesPageCache = keep;
    }
    apply_feature(preferences, link_prefetch_feature, context.link_prefetch && !is_private);
    apply_feature(preferences, speculation_feature, context.speculation_rules && !is_private);
}

/*
 * prewarm_web_process — have a web content process started and waiting,
 * unless one already is, so the next tab or cross-site navigation takes
 * it instead of waiting for a launch (about a quarter off a new tab's
 * first load, measured).  The spare costs one idle process.
 *
 * Inputs:
 *   view — a web view, for the process pool every web view shares
 */
static void
prewarm_web_process(WKWebView *view)
{
    /* The pool's getter is deprecated (there is only one pool now), but
     * it is still the way to reach that pool. */
    id pool = [view.configuration valueForKey:@"processPool"];
    if ([pool respondsToSelector:@selector(_warmInitialProcess)]
        && [pool respondsToSelector:@selector(_hasPrewarmedWebProcess)] && ![pool _hasPrewarmedWebProcess]) {
        [pool _warmInitialProcess];
    }
}

/*
 * browser_address_field — the address field: a click into it while it is
 * not being edited selects the whole address, so typing replaces it, as
 * a browser's does; a drag selects what it covers, and clicks while
 * editing place the caret as in any field.
 */
@interface browser_address_field : NSTextField
@end

/*
 * browser_address_cell — the field's cell leaves room at the left for the
 * certificate lock and at the right for the bookmark star, for the text
 * drawn and the text edited alike.
 */
@interface browser_address_cell : NSTextFieldCell
@end

@implementation browser_address_cell

/*
 * drawingRectForBounds: — the text's rectangle, from browser_look_field_gap
 * after the lock's box to the same before the star's: measured, as the
 * lock and the star are placed, from the field's layout edges (its frame
 * less its alignment insets, a point under macOS 15 drawing), not added
 * to the bezel's own text inset (which would double the space).
 *
 * Inputs:
 *   bounds — the cell's bounds
 *
 * Output:
 *   the rectangle the text is drawn and edited in.
 */
- (NSRect)
drawingRectForBounds:(NSRect)bounds
{
    NSRect r = [super drawingRectForBounds:bounds];
    NSEdgeInsets edges = self.controlView.alignmentRectInsets;
    CGFloat left  = NSMinX(bounds) + edges.left + browser_look_field_pad + browser_look_lock_w + browser_look_field_gap;
    CGFloat right = NSMaxX(bounds) - edges.right - browser_look_field_pad - browser_look_bookmark_w - browser_look_field_gap;
    r.origin.x   = left;
    r.size.width = right - left;
    return r;
}

@end

@implementation browser_address_field

/*
 * cellClass — the cell with room for the icon.
 */
+ (Class)
cellClass
{
    return browser_address_cell.class;
}

/*
 * becomeFirstResponder — focus; when a mouse click brought it, the whole
 * address is selected once the click is over.  The click's own tracking
 * (AppKit's, in the field editor, until the mouse-up) places the caret
 * or selects a dragged range after this returns, so the selection waits
 * for the default run-loop mode, which comes back after the tracking,
 * and leaves a dragged range alone.
 *
 * Output:
 *   YES when the field took focus.
 */
- (BOOL)
becomeFirstResponder
{
    if (![super becomeFirstResponder]) {
        return NO;
    }
    if (NSApp.currentEvent.type == NSEventTypeLeftMouseDown) {
        [self performSelector:@selector(select_all_after_click) withObject:nil afterDelay:0 inModes:@[NSDefaultRunLoopMode]];
    }
    return YES;
}

/*
 * select_all_after_click — the deferred selection: everything, unless the
 * click became a drag that selected a range, or focus moved on.
 */
- (void)
select_all_after_click
{
    NSTextView *editor = (NSTextView *)self.currentEditor;
    if (editor != nil && self.window.firstResponder == editor && editor.selectedRange.length == 0) {
        [editor selectAll:nil];
    }
}

@end

/* The name the status script posts link hovers under.                       */
static NSString *const status_handler = @"browser_status";

/* The name the autofill script posts form requests under (autofill.h).    */
static NSString *const autofill_handler = @AUTOFILL_HANDLER;

/* The name Vault's script posts sign-in fields under (vault.h).         */
static NSString *const vault_handler = @VAULT_HANDLER;

/* The name the element picker posts under, in the client world.            */
static NSString *const picker_handler = @"browser_picker";

/* The element picker (start_element_picker), run in the main frame's client
 * world: the DOM is the page's, the script's names are out of its reach.
 * An outline and a label over the page, which the pointer passes through,
 * follow the element under the mouse; the press, the click and the keys
 * go no further than the picker.  A click hides every element its selector
 * matches and posts {selector}; Esc posts {cancel}.  The outline is the
 * Web Inspector's blue; %g is browser_look_picker_border.                  */
static NSString *const picker_script_format =
    @"(function () {\n"
    @"  if (window.browser_picker_done) { return; }\n"
    @"  var root = document.documentElement;\n"
    @"  var box = document.createElement('div'), label = document.createElement('div'), current = null;\n"
    @"  box.style.cssText = 'all:initial;position:fixed;pointer-events:none;z-index:2147483647;box-sizing:border-box;display:none;'\n"
    @"    + 'border:%gpx solid rgb(61,129,214);background:rgba(111,168,220,0.35);';\n"
    @"  label.style.cssText = 'all:initial;position:fixed;pointer-events:none;z-index:2147483647;display:none;white-space:nowrap;'\n"
    @"    + 'font:11px -apple-system,sans-serif;color:#fff;background:rgb(61,129,214);padding:1px 4px;border-radius:3px;';\n"
    @"  root.appendChild(box); root.appendChild(label);\n"
    @"  function own(el) {\n"
    @"    if (el.id) { return '#' + CSS.escape(el.id); }\n"
    @"    var tag = el.tagName.toLowerCase();\n"
    @"    var classes = Array.prototype.map.call(el.classList, function (c) { return '.' + CSS.escape(c); }).join('');\n"
    @"    if (classes) { return tag + classes; }\n"
    @"    var name = el.getAttribute('name');\n"
    @"    return name ? tag + '[name=\"' + name.replace(/[\"\\\\]/g, '\\\\$&') + '\"]' : '';\n"
    @"  }\n"
    @"  function selector(el) {\n"
    @"    var path = [], e = el;\n"
    @"    while (e && e !== document.body && e !== root) {\n"
    @"      var mine = own(e);\n"
    @"      if (mine) { path.unshift(mine); return path.join(' > '); }\n"
    @"      var n = 1, s = e;\n"
    @"      while ((s = s.previousElementSibling)) { if (s.tagName === e.tagName) { n++; } }\n"
    @"      path.unshift(e.tagName.toLowerCase() + ':nth-of-type(' + n + ')');\n"
    @"      e = e.parentElement;\n"
    @"    }\n"
    @"    path.unshift('body');\n"
    @"    return path.join(' > ');\n"
    @"  }\n"
    @"  function show(el) {\n"
    @"    current = el;\n"
    @"    if (!el) { box.style.display = label.style.display = 'none'; return; }\n"
    @"    var r = el.getBoundingClientRect();\n"
    @"    box.style.left = r.left + 'px'; box.style.top = r.top + 'px';\n"
    @"    box.style.width = r.width + 'px'; box.style.height = r.height + 'px';\n"
    @"    box.style.display = 'block';\n"
    @"    label.textContent = selector(el);\n"
    @"    label.style.display = 'block';\n"
    @"    var h = label.offsetHeight;\n"
    @"    label.style.left = Math.max(0, r.left) + 'px';\n"
    @"    label.style.top = (r.top >= h ? r.top - h : Math.min(r.bottom, innerHeight - h)) + 'px';\n"
    @"  }\n"
    @"  function pickable(el) { return el && el !== root && el !== document.body && el !== box && el !== label; }\n"
    @"  function move(e) { var el = document.elementFromPoint(e.clientX, e.clientY); show(pickable(el) ? el : null); }\n"
    @"  function swallow(e) { e.preventDefault(); e.stopPropagation(); e.stopImmediatePropagation(); }\n"
    @"  function click(e) {\n"
    @"    swallow(e);\n"
    @"    move(e);\n"
    @"    if (!current) { return; }\n"
    @"    var s = selector(current);\n"
    @"    try { document.querySelectorAll(s).forEach(function (n) { n.style.setProperty('display', 'none', 'important'); }); } catch (x) {}\n"
    @"    done({ selector: s });\n"
    @"  }\n"
    @"  function key(e) { swallow(e); if (e.key === 'Escape') { done({ cancel: true }); } }\n"
    @"  function rescroll() { show(current); }\n"
    @"  var swallowed = ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'dblclick', 'contextmenu', 'keypress', 'keyup'];\n"
    @"  function done(message) {\n"
    @"    removeEventListener('mousemove', move, true); removeEventListener('click', click, true);\n"
    @"    removeEventListener('keydown', key, true); removeEventListener('scroll', rescroll, true);\n"
    @"    swallowed.forEach(function (t) { removeEventListener(t, swallow, true); });\n"
    @"    box.remove(); label.remove();\n"
    @"    window.browser_picker_done = null;\n"
    @"    window.webkit.messageHandlers.browser_picker.postMessage(message);\n"
    @"  }\n"
    @"  window.browser_picker_done = done;\n"
    @"  addEventListener('mousemove', move, true); addEventListener('click', click, true);\n"
    @"  addEventListener('keydown', key, true); addEventListener('scroll', rescroll, true);\n"
    @"  swallowed.forEach(function (t) { addEventListener(t, swallow, true); });\n"
    @"})();\n";

/* Injected in every page (document start, the main frame): tells the
 * window which link the mouse is over, for the status bar.                  */
static NSString *const status_script =
    @"(function () {\n"
    @"  var last = null;\n"
    @"  function tell(href) { if (href !== last) { last = href; window.webkit.messageHandlers."
    @"browser_status.postMessage(href || ''); } }\n"
    @"  document.addEventListener('mouseover', function (e) {\n"
    @"    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;\n"
    @"    tell(a ? a.href : '');\n"
    @"  }, true);\n"
    @"  document.addEventListener('mouseleave', function () { tell(''); }, true);\n"
    @"})();\n";

/* Injected while Settings ▸ Loading connects early (the main frame, client
 * world): a mouse that rests REST_MS on a link to another site has WebKit
 * connect to it (<link rel=preconnect>), so a click finds the connection
 * open.  A site is not asked again for AGAIN_MS: an idle connection lasts
 * about that long.                                                         */
static NSString *const connect_script =
    @"(function () {\n"
    @"  var REST_MS = 100, AGAIN_MS = 10000, timer = 0, asked = {};\n"
    @"  function connect(origin) {\n"
    @"    var now = performance.now();\n"
    @"    if (asked[origin] !== undefined && now - asked[origin] < AGAIN_MS) { return; }\n"
    @"    asked[origin] = now;\n"
    @"    var link = document.createElement('link');\n"
    @"    link.rel = 'preconnect';\n"
    @"    link.href = origin;\n"
    @"    (document.head || document.documentElement).appendChild(link);\n"
    @"    link.remove();\n"
    @"  }\n"
    @"  document.addEventListener('mouseover', function (e) {\n"
    @"    clearTimeout(timer);\n"
    @"    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;\n"
    @"    if (a && /^https?:$/.test(a.protocol) && a.origin !== location.origin) { timer = setTimeout(connect, REST_MS, a.origin); }\n"
    @"  }, true);\n"
    @"  document.addEventListener('mouseleave', function () { clearTimeout(timer); }, true);\n"
    @"})();\n";

/* The order of the web view's KVO keys, and the keys.                      */
static NSString *const observed_keys[] = {
    @"title", @"URL", @"loading", @"canGoBack", @"canGoForward",
    @"hasOnlySecureContent", @"serverTrust", @"estimatedProgress",
};
#define OBSERVED_COUNT (sizeof observed_keys / sizeof observed_keys[0])

/* ── The message proxy ───────────────────────────────────────────────────── */

/*
 * message_proxy — WKUserContentController retains its message handlers, so
 * a window that registered itself would never be released: this stands in
 * for it and holds it weakly.
 */
@interface message_proxy : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) browser_window *window;
@end

/* ── The web view ───────────────────────────────────────────────────────── */

/* Where WebKit's next new web view for this page goes
 * (createWebViewWithConfiguration:): a page's own window.open and a link
 * with a target open a tab in front; the context menu's items say.      */
typedef enum {
    browser_link_open_default,   /* a tab, in front */
    browser_link_open_tab,       /* Open Link in New Tab: a tab, behind */
    browser_link_open_window,    /* Open Link / Image / Frame / Video in New Window: a window of its own */
} browser_link_open;

/*
 * browser_web_search — what the web view's UI delegate (the browser_window)
 * offers its context menu: the search engine's name for the Search With
 * item's title, and the search itself.
 */
@protocol browser_web_search
/*
 * search_engine_name — the engine Settings picked, as the menu names it.
 *
 * Output:
 *   the engine's name, or the custom query URL's host.
 */
- (NSString *)
search_engine_name;

/*
 * search_web_for: — search for some words in a new tab in front.
 *
 * Inputs:
 *   text — the words (the page's selection)
 */
- (void)
search_web_for:(NSString *)text;
@end

/* WebKit's identifiers for the context-menu items this view takes over:
 * the _WKMenuItemIdentifier… constants of WKMenuItemIdentifiersPrivate.h,
 * not public on macOS; their values read from WebKit at run time
 * (macOS 26).  Should one change, that item keeps WebKit's behaviour.    */
static NSString *const webkit_open_link_in_window  = @"WKMenuItemIdentifierOpenLinkInNewWindow";
static NSString *const webkit_open_image_in_window = @"WKMenuItemIdentifierOpenImageInNewWindow";
static NSString *const webkit_open_frame_in_window = @"WKMenuItemIdentifierOpenFrameInNewWindow";
static NSString *const webkit_open_media_in_window = @"WKMenuItemIdentifierOpenMediaInNewWindow";
static NSString *const webkit_search_web           = @"WKMenuItemIdentifierSearchWeb";

/*
 * webkit_menu_route — one context-menu item rerouted through
 * browser_web_view's open_in: the item shown, WebKit's item whose action
 * it replays (the same one, but for the added Open Link in New Tab), that
 * item's own target and action, and where the new page goes.
 */
@interface webkit_menu_route : NSObject
@property (nonatomic, strong) NSMenuItem        *shown;
@property (nonatomic, strong) NSMenuItem        *webkit_item;
@property (nonatomic, strong) id                 target;
@property (nonatomic, assign) SEL                action;
@property (nonatomic, assign) browser_link_open  open;
@end

@implementation webkit_menu_route
@end

/*
 * browser_web_view — the tab's WKWebView, with its context menu made to
 * act inside this browser:
 *   - Open Link in New Tab is added to a link's menu.  WebKit does not say
 *     which link the menu is for, so it, like Open Link / Image / Frame /
 *     Video in New Window, replays WebKit's own action (its target and
 *     action, sent from its own item, which is how WebKit tells its items
 *     apart): WebKit then asks the UI delegate for a new web view, and
 *     link_open, set first, says where it goes — WebKit's items alone
 *     would open a tab, whatever they are called.
 *   - Search With searches with the engine Settings picked, in a tab.
 *     WebKit's item calls the system's Search With service, which Safari
 *     provides, so it opened the search in Safari.
 */
@interface browser_web_view : WKWebView
@property (nonatomic, assign) browser_link_open link_open;
@property (nonatomic, strong) NSMutableArray<webkit_menu_route *> *routes;   /* while a context menu is up */
@end

@implementation browser_web_view

/*
 * route_item:shown:open: — send a menu item through open_in:, keeping what
 * WebKit gave it so open_in: can replay it.
 *
 * Inputs:
 *   webkit_item — WebKit's item, whose action is replayed
 *   shown       — the item shown: webkit_item itself, or one added
 *   open        — where the new page goes
 */
- (void)
route_item:(NSMenuItem *)webkit_item shown:(NSMenuItem *)shown open:(browser_link_open)open
{
    webkit_menu_route *route = [[webkit_menu_route alloc] init];
    route.shown       = shown;
    route.webkit_item = webkit_item;
    route.target      = webkit_item.target;
    route.action      = webkit_item.action;
    route.open        = open;
    [self.routes addObject:route];
    shown.target = self;
    shown.action = @selector(open_in:);
}

/*
 * willOpenMenu:withEvent: — a context menu is about to open: put Open Link
 * in New Tab before WebKit's Open Link in New Window, route every
 * "… in New Window" item through open_in:, and make Search With this
 * browser's.
 *
 * Inputs:
 *   menu  — WebKit's menu for what was clicked
 *   event — the click
 */
- (void)
willOpenMenu:(NSMenu *)menu withEvent:(NSEvent *)event
{
    [super willOpenMenu:menu withEvent:event];
    self.link_open = browser_link_open_default;
    self.routes    = [NSMutableArray array];
    NSArray<NSString *> *window_items = @[ webkit_open_link_in_window, webkit_open_image_in_window,
                                           webkit_open_frame_in_window, webkit_open_media_in_window ];
    for (NSMenuItem *item in [menu.itemArray copy]) {
        if ([item.identifier isEqualToString:webkit_open_link_in_window]) {
            NSMenuItem *tab_item = [[NSMenuItem alloc] initWithTitle:@"Open Link in New Tab" action:NULL keyEquivalent:@""];
            [menu insertItem:tab_item atIndex:[menu indexOfItem:item]];
            [self route_item:item shown:tab_item open:browser_link_open_tab];
        }
        if ([window_items containsObject:item.identifier]) {
            [self route_item:item shown:item open:browser_link_open_window];
        } else if ([item.identifier isEqualToString:webkit_search_web]) {
            id<browser_web_search> owner = (id<browser_web_search>)self.UIDelegate;
            item.title  = [NSString stringWithFormat:@"Search with %@", [owner search_engine_name]];
            item.target = self;
            item.action = @selector(search_selection:);
        }
    }
}

/*
 * open_in: — a rerouted item was chosen: note where the page goes, then
 * run WebKit's own action for it, from WebKit's own item.
 *
 * Inputs:
 *   sender — the menu item chosen
 */
- (void)
open_in:(NSMenuItem *)sender
{
    for (webkit_menu_route *route in self.routes) {
        if (route.shown == sender) {
            self.link_open           = route.open;
            route.webkit_item.target = route.target;
            route.webkit_item.action = route.action;
            [NSApp sendAction:route.action to:route.target from:route.webkit_item];
            break;
        }
    }
    self.routes = nil;
}

/*
 * search_selection: — Search With: the page's selection, searched for by
 * the UI delegate.  The selection is read by a script in the client world
 * (out of the page's reach): getSelection, or the selected part of the
 * focused text field, which getSelection does not see, following focus
 * into same-origin frames.  WebKit's NSServicesMenuRequestor route
 * (writeSelectionToPasteboard:types:) answers YES and declares the string
 * type but leaves the pasteboard empty (macOS 26), so it is not used.
 *
 * Inputs:
 *   sender — the menu item
 */
- (void)
search_selection:(NSMenuItem *)sender
{
    static NSString *const script =
        @"(() => {"
         "  let doc = document;"
         "  for (;;) {"
         "    const el = doc.activeElement;"
         "    if (el && (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT')) {"
         "      try {"
         "        if (el.selectionEnd > el.selectionStart) {"
         "          return el.value.substring(el.selectionStart, el.selectionEnd);"
         "        }"
         "      } catch (e) {}"
         "    }"
         "    if (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) {"
         "      try { if (el.contentDocument) { doc = el.contentDocument; continue; } } catch (e) {}"
         "    }"
         "    return String(doc.getSelection() || '');"
         "  }"
         "})()";
    __weak browser_web_view *weak_self = self;
    [self evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
           completionHandler:^(id result, NSError *error) {
        (void)error;
        NSString *text = [result isKindOfClass:NSString.class]
                         ? [(NSString *)result stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                         : nil;
        if (text.length > 0) {
            [(id<browser_web_search>)weak_self.UIDelegate search_web_for:text];
        }
    }];
}

@end

@interface browser_window () <NSWindowDelegate, NSToolbarDelegate, NSSearchFieldDelegate, NSMenuDelegate,
                              WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, browser_web_search>
@property (nonatomic, strong) browser_context *context;
@property (nonatomic, strong) WKWebView *web_view;
@property (nonatomic, assign) BOOL is_private;
@property (nonatomic, strong) WKWebsiteDataStore *data_store;
@property (nonatomic, strong) NSTextField *address;
@property (nonatomic, strong) NSButton *certificate_button;        /* inside the address field, before the text: the connection's lock */
@property (nonatomic, strong) browser_bookmarks_bar *bookmarks_bar;   /* between the toolbar and the tab bar */
@property (nonatomic, strong) NSTitlebarAccessoryViewController *bookmarks_accessory;   /* hides it */
@property (nonatomic, strong) NSImageView *tab_icon;               /* the site's icon in the tab */
@property (nonatomic, strong) NSProgressIndicator *loading_bar;  /* at the status bar's right while a page loads: how far it has got */
@property (nonatomic, strong) NSView *find_bar;
@property (nonatomic, strong) NSTextField *find_field;
@property (nonatomic, strong) NSTextField *find_result;
@property (nonatomic, strong) NSLayoutConstraint *find_bar_height;
@property (nonatomic, strong) NSTextField *status_label;
@property (nonatomic, strong) NSBox *automation_banner;          /* automation_agent's notice, a red strip above the page */
@property (nonatomic, strong) NSTextField *automation_label;     /* ... its text                                          */
@property (nonatomic, strong) NSLayoutConstraint *automation_banner_height;   /* 0 while no agent drives the tab */
@property (nonatomic, strong) message_proxy *proxy;
@property (nonatomic, copy)   NSString *completion_url;    /* the history URL the address field completed to */
@property (nonatomic, copy)   NSString *completion_shown;  /* ... and the text it shows for it                */
@property (nonatomic, assign) BOOL completing;             /* while the field's text is being set here       */
@property (nonatomic, assign) BOOL bookmarked;             /* the current URL has a bookmark                  */
@property (nonatomic, assign) BOOL reader_on;              /* reader mode is over the page (a new page ends it) */
@property (nonatomic, strong) NSButton *bookmark_button;     /* the bookmark glyph at the address field's end (refresh_bookmarked) */
@property (nonatomic, copy)   NSString *current_host;      /* the site of the page shown */
@property (nonatomic, copy)   NSString *coming_host;       /* the site of the load whose rule lists are applied */
@property (nonatomic, copy)   NSString *status_message;    /* show_status's text; a hover replaces it         */
@property (nonatomic, strong) NSMapTable<WKDownload *, id> *downloads;   /* in flight → where each lands (NSNull until decided) */
@property (nonatomic, strong) WKNavigation *error_navigation;   /* the error page's load, while it is the current one */
@property (nonatomic, copy)   NSURL *guessed_url;               /* the pending load's address, when its https:// is a guess */
@property (nonatomic, strong) WKNavigation *pending_navigation; /* the main-frame load not yet finished (load_pending) */
@property (nonatomic, strong) NSArray<WKContentRuleList *> *applied_rules;   /* what the content controller holds (apply_adblock_for_host:) */
@property (nonatomic, strong) NSTimer *title_timer;             /* the title's history write, pending (note_title) */
@property (nonatomic, assign) CFAbsoluteTime last_death;        /* when the content process last died; 0 for never */
@property (nonatomic, strong) browser_downloads_popover *downloads_popover;   /* the open Downloads popover, if any */
@property (nonatomic, strong) browser_automation_popover *automation_popover; /* the open Automation popover, if any */
@property (nonatomic, strong) browser_blocker_popover *blocker_popover;       /* the open shield popover, if any    */
@property (nonatomic, weak)   NSPopover *click_closed_popover;  /* the popover a mouse-down outside it closed (toggle_popover_closed) */
@property (nonatomic, assign) NSInteger click_closed_event;     /* that click's event number                                 */
@property (nonatomic, strong) browser_page_report *page_report;
@property (nonatomic, assign) BOOL reload_on_blocker;   /* reload_when_blocker_ready is pending */
@property (nonatomic, copy)   void (^redirect_waiting)(BOOL allow);  /* the redirect the question up is about */
@property (nonatomic, assign) BOOL redirect_refused;    /* the user kept this page: it is not asked about again */
@property (nonatomic, assign) BOOL asking_open;         /* ask_to_open: has its question up      */
@property (nonatomic, copy)   NSDictionary<NSString *, id> *deferred_entry;   /* restored, loads when first selected (restore_session_entry:now:) */

/*
 * picker_message: — the element picker finished: a selector to hide on
 * the site, or a cancel.
 *
 * Inputs:
 *   body — {"selector"} or {"cancel": true}
 */
- (void)picker_message:(NSDictionary *)body;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, assign) BOOL automation_scripts;   /* install_user_scripts: put browser_control's in */
@property (nonatomic, assign) BOOL vault_script;       /* ... and browser_vault's */
@property (nonatomic, assign) BOOL connect_script_on;    /* ... and connect_script */
@property (nonatomic, strong) browser_vault_tab *vault;
@property (nonatomic, assign) NSUInteger tab_id;
@property (nonatomic, strong) NSMutableArray<NSDictionary<NSString *, id> *> *console_log;   /* console_entries */
@property (nonatomic, strong) NSMutableArray<void (^)(BOOL)> *load_waiters;                 /* when_loaded: blocks */
@property (nonatomic, strong) NSDictionary<NSString *, id> *dialog;                        /* pending_dialog */
@property (nonatomic, copy)   void (^dialog_finish)(NSDictionary<NSString *, id> *answer); /* answers it and closes the panel */

/*
 * console_message: — the console script reports a line the page wrote or
 * an error it raised: kept for console_entries.
 *
 * Inputs:
 *   body — {"level", "text", "source", "line"}
 */
- (void)console_message:(NSDictionary *)body;

/*
 * hover_link: — the status script says the mouse is over a link (or left
 * one): the status bar shows its URL, or the last message again.
 *
 * Inputs:
 *   href — the link, or ""
 */
- (void)hover_link:(NSString *)href;

/*
 * autofill_request:frame: — the autofill script found a form: offer the
 * saved addresses or cards in a menu under the focused field, and fill
 * the frame that asked.  An unasked-for request (a field taking focus) is
 * honoured only when autofill is on and the field is in the main frame.
 *
 * Inputs:
 *   body  — the request (kind, fields, the field's rectangle, forced)
 *   frame — where it came from
 */
- (void)autofill_request:(NSDictionary *)body frame:(WKFrameInfo *)frame;
@end

/* Every open tab, in opening order: what keeps a controller alive (nothing
 * else holds it) and what the app delegate asks for the front one.        */
static NSMutableArray<browser_window *> *open_windows;

/* The last tab number given out (tab_id).                                   */
static NSUInteger last_tab_id;

@implementation message_proxy

/*
 * userContentController:didReceiveScriptMessage: — a link hover from the
 * status script, the element picker's pick, a form from autofill's, a
 * fill button from Vault's or a console line.
 *
 * Inputs:
 *   controller — the page's controller (unused)
 *   message    — the script's message, under its handler's name
 */
- (void)
userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message
{
    if ([message.name isEqualToString:status_handler] && [message.body isKindOfClass:NSString.class]) {
        [self.window hover_link:(NSString *)message.body];
    } else if ([message.name isEqualToString:picker_handler] && [message.body isKindOfClass:NSDictionary.class]) {
        [self.window picker_message:(NSDictionary *)message.body];
    } else if ([message.name isEqualToString:autofill_handler] && [message.body isKindOfClass:NSDictionary.class]) {
        [self.window autofill_request:(NSDictionary *)message.body frame:message.frameInfo];
    } else if ([message.name isEqualToString:vault_handler] && [message.body isKindOfClass:NSDictionary.class]) {
        [self.window.vault message:(NSDictionary *)message.body frame:message.frameInfo];
    } else if ([message.name isEqualToString:browser_console_handler] && [message.body isKindOfClass:NSDictionary.class]) {
        [self.window console_message:(NSDictionary *)message.body];
    }
}

@end

static const shared_command_handler_t *window_commands(size_t *n);

/* Stops every timer of a page (ask_redirect:decide:).                       */
static NSString *const stop_timers_js = @"for (let id = setTimeout(() => {}, 0); id > 0; id--) { clearTimeout(id); }";

@implementation browser_window

/* ── Building ───────────────────────────────────────────────────────────── */

/*
 * init_with_context:private:data_store:configuration: — see browser_window.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
          private:(BOOL)is_private
       data_store:(WKWebsiteDataStore *)data_store
    configuration:(WKWebViewConfiguration *)configuration
{
    NSSize size = NSMakeSize(browser_look_window_w, browser_look_window_h);
    char  *saved = browser_store_setting(context.store, BROWSER_SETTING_WINDOW, NULL);
    if (saved != NULL) {
        int w = 0, h = 0;
        if (sscanf(saved, "%d,%d", &w, &h) == 2 && w >= browser_look_window_min_w && h >= browser_look_window_min_h) {
            size = NSMakeSize(w, h);
        }
        free(saved);
    }
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    if ((self = [super initWithWindow:window]) == nil) {
        return nil;
    }
    _context    = context;
    _is_private = is_private;
    _tab_id     = ++last_tab_id;
    _downloads  = [NSMapTable strongToStrongObjectsMapTable];
    _console_log  = [NSMutableArray array];
    _load_waiters = [NSMutableArray array];
    _page_report  = [[browser_page_report alloc] init];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(page_report_changed:)
                                               name:browser_page_report_changed object:_page_report];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(popover_will_close:)
                                               name:NSPopoverWillCloseNotification object:nil];
    _data_store = data_store ?: (is_private ? WKWebsiteDataStore.nonPersistentDataStore
                                            : WKWebsiteDataStore.defaultDataStore);

    window.title              = @BROWSER_APP_NAME;
    window.toolbarStyle       = NSWindowToolbarStyleExpanded;
    window.delegate           = self;
    window.minSize            = NSMakeSize(browser_look_window_min_w, browser_look_window_min_h);
    window.tabbingMode        = NSWindowTabbingModePreferred;
    window.tabbingIdentifier  = is_private ? tabbing_private_ident : tabbing_ident;
    window.releasedWhenClosed = NO;
    [window center];

    [self build_web_view:configuration];
    [self build_layout];
    /* The bookmarks bar, a title-bar accessory: under the toolbar and
     * above the tab bar, as Files' sits. */
    __weak browser_window *weak_self = self;
    self.bookmarks_bar = [[browser_bookmarks_bar alloc] init_with_context:context];
    self.bookmarks_bar.selection_handler = ^(NSURL *url, BOOL new_tab) {
        if (new_tab) {
            [weak_self open_tab_with_url:url in_front:YES];
        } else {
            [weak_self load_url:url];
        }
    };
    self.bookmarks_accessory = [[NSTitlebarAccessoryViewController alloc] init];
    self.bookmarks_accessory.view            = self.bookmarks_bar;
    self.bookmarks_accessory.layoutAttribute = NSLayoutAttributeBottom;
    self.bookmarks_accessory.hidden          = !context.bookmarks_bar_shown;
    [window addTitlebarAccessoryViewController:self.bookmarks_accessory];
    self.tab_icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.tab_icon.frame = NSMakeRect(0, 0, browser_look_favicon, browser_look_favicon);
    self.tab_icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self build_toolbar];
    [self observe];

    if (open_windows == nil) {
        open_windows = [NSMutableArray array];
    }
    [open_windows addObject:self];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(adblock_changed:)
                                               name:browser_adblock_changed object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(plugins_changed:)
                                               name:browser_plugins_changed object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(store_changed:)
                                               name:browser_store_changed_note object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(favicon_changed:)
                                               name:browser_favicon_changed object:nil];
    return self;
}

/*
 * open_window_with_context:private: — see browser_window.h.
 */
+ (browser_window *)
open_window_with_context:(browser_context *)context private:(BOOL)is_private
{
    browser_window *window = [[browser_window alloc] init_with_context:context private:is_private
                                                            data_store:nil configuration:nil];
    [window show_on_its_own];
    return window;
}

/*
 * show_on_its_own — show this tab as a window of its own, in front.  A
 * window with tabbing preferred is shown as a tab of the window that has
 * the focus, so a new window would land in the old one: tabbing is off
 * while it is shown, then preferred again, so it still takes tabs of its
 * own (add_tab:, Sort Tabs).
 */
- (void)
show_on_its_own
{
    self.window.tabbingMode = NSWindowTabbingModeDisallowed;
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    self.window.tabbingMode = NSWindowTabbingModePreferred;
}

/*
 * all_windows — see browser_window.h.
 */
+ (NSArray<browser_window *> *)
all_windows
{
    return open_windows != nil ? [open_windows copy] : @[];
}

/*
 * window_with_id: — see browser_window.h.
 */
+ (browser_window *)
window_with_id:(NSUInteger)tab_id
{
    for (browser_window *window in open_windows) {
        if (window.tab_id == tab_id) {
            return window;
        }
    }
    return nil;
}

/*
 * front_window — see browser_window.h.
 */
+ (browser_window *)
front_window
{
    for (NSWindow *window in @[NSApp.keyWindow ?: NSNull.null, NSApp.mainWindow ?: NSNull.null]) {
        if ([window isKindOfClass:NSWindow.class] && [window.windowController isKindOfClass:browser_window.class]) {
            return window.windowController;
        }
    }
    for (browser_window *window in open_windows.reverseObjectEnumerator) {
        if (!window.is_private && window.window.isVisible) {
            return window;
        }
    }
    return open_windows.lastObject;
}

/*
 * build_web_view: — the WKWebView and its configuration: the data store,
 * the user agent, the plugins' scripts, the status script, developer
 * extras (so the context menu offers Inspect Element), the Loading
 * section's switches as the settings have them.
 *
 * Inputs:
 *   given — a configuration WebKit handed over, or nil
 */
- (void)
build_web_view:(WKWebViewConfiguration *)given
{
    WKWebViewConfiguration *config = given ?: [[WKWebViewConfiguration alloc] init];
    if (given == nil) {
        config.websiteDataStore = self.data_store;
        char app_name[BROWSER_USER_AGENT_MAX];
        config.applicationNameForUserAgent =
            @(browser_user_agent_app_name(self.context.safari_version.UTF8String, app_name, sizeof app_name));
        /* WebKit hands every window.open to createWebViewWithConfiguration:,
         * which blocks those no click asked for unless the site may open
         * pop-ups (Settings ▸ Websites). */
        config.preferences.javaScriptCanOpenWindowsAutomatically = YES;
        config.upgradeKnownHostsToHTTPS = YES;
    } else {
        /* WebKit's copy for a popup shares the opener's content controller,
         * and adding this tab's handlers to it would raise (a name may be
         * registered once per controller) and act on the opener's scripts:
         * the popup gets a controller of its own. */
        config.userContentController = [[WKUserContentController alloc] init];
    }
    config.allowsAirPlayForMediaPlayback = YES;
    [config.preferences setValue:@YES forKey:@"developerExtrasEnabled"];
    /* navigator.mediaDevices (getUserMedia, enumerateDevices) is off in a
     * WKWebView until these private preferences turn it on; without it
     * meeting sites such as Teams find no camera API and stop at a blank
     * page.  Each use still asks the user (requestMediaCapturePermission…). */
    [config.preferences setValue:@YES forKey:@"mediaDevicesEnabled"];
    [config.preferences setValue:@YES forKey:@"mediaStreamEnabled"];
    [config.preferences setValue:@YES forKey:@"peerConnectionEnabled"];
    [config.preferences setValue:@YES forKey:@"screenCaptureEnabled"];
    apply_loading(config.preferences, self.context, self.is_private);

    self.proxy        = [[message_proxy alloc] init];
    self.proxy.window = self;
    WKUserContentController *content = config.userContentController;
    [content addScriptMessageHandler:self.proxy name:status_handler];
    /* Autofill lives in the client world, out of the page's reach: a page
     * can neither define the script's names first nor post to its
     * handler. */
    [content addScriptMessageHandler:self.proxy contentWorld:WKContentWorld.defaultClientWorld name:autofill_handler];
    [content addScriptMessageHandler:self.proxy contentWorld:WKContentWorld.defaultClientWorld name:vault_handler];
    [content addScriptMessageHandler:self.proxy contentWorld:WKContentWorld.defaultClientWorld name:picker_handler];
    [content addScriptMessageHandler:self.proxy name:browser_console_handler];
    [self install_user_scripts:content];

    WKWebView *view = [[browser_web_view alloc] initWithFrame:NSZeroRect configuration:config];
    view.customUserAgent = [self user_agent];
    view.navigationDelegate = self;
    view.UIDelegate         = self;
    view.allowsBackForwardNavigationGestures = YES;
    view.allowsMagnification                 = YES;
    view.inspectable                         = YES;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    self.web_view = view;
    self.vault  = [[browser_vault_tab alloc] init_with_vault:self.context.vault web_view:view];
}

/*
 * connects_early — does this window connect to a hovered link's site?
 *
 * Output:
 *   YES when the setting is on and the window is not private.
 */
- (BOOL)
connects_early
{
    return self.context.connect_early && !self.is_private;
}

/*
 * install_user_scripts: — the status script, the autofill
 * script, Vault's while that is on, reader mode, connecting early while that is on, the automation scripts while automation is on and
 * every enabled plugin's, replacing what was there.  The status script is
 * the main frame's alone: a link hovered inside an iframe shows no
 * address, and the ad and embed frames do not each run a listener.
 *
 * Inputs:
 *   content — the web view's content controller
 */
- (void)
install_user_scripts:(WKUserContentController *)content
{
    [content removeAllUserScripts];
    [content addUserScript:[[WKUserScript alloc] initWithSource:status_script
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:YES]];
    [content addUserScript:[browser_autofill user_script]];
    self.vault_script = self.context.vault.enabled;
    if (self.vault_script) {
        [content addUserScript:[browser_vault user_script]];
    }
    [content addUserScript:browser_reader_user_script()];
    self.connect_script_on = [self connects_early];
    if (self.connect_script_on) {
        [content addUserScript:[[WKUserScript alloc] initWithSource:connect_script
                                                      injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                                   forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld]];
    }
    self.automation_scripts = self.context.control.enabled;
    if (self.automation_scripts) {
        for (WKUserScript *script in [browser_control user_scripts]) {
            [content addUserScript:script];
        }
    }
    for (WKUserScript *script in [self.context.plugins user_scripts]) {
        [content addUserScript:script];
    }
}

/*
 * build_layout — top to bottom: the Find bar (collapsed), the web view,
 * the status bar (a thin progress bar at its right while a page loads).
 */
- (void)
build_layout
{
    NSView *root = self.window.contentView;


    self.find_bar = [self make_find_bar];
    [root addSubview:self.find_bar];
    [root addSubview:self.web_view];

    /* The automation notice (automation_agent): a red strip across the top
     * of the content, above the Find bar and the page.  It is the window's
     * own view, not markup in the page, so a site can neither hide nor
     * imitate it, and the page an agent reads or pictures is unchanged. */
    self.automation_banner = [[NSBox alloc] initWithFrame:NSZeroRect];
    self.automation_banner.translatesAutoresizingMaskIntoConstraints = NO;
    self.automation_banner.boxType     = NSBoxCustom;
    self.automation_banner.borderWidth = 0;
    self.automation_banner.fillColor   = NSColor.systemRedColor;
    self.automation_banner.hidden      = YES;
    [root addSubview:self.automation_banner];
    self.automation_label = [NSTextField labelWithString:@""];
    self.automation_label.translatesAutoresizingMaskIntoConstraints = NO;
    self.automation_label.font          = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    self.automation_label.textColor     = NSColor.whiteColor;
    self.automation_label.alignment     = NSTextAlignmentCenter;
    self.automation_label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.automation_label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self.automation_banner addSubview:self.automation_label];
    self.automation_banner_height = [self.automation_banner.heightAnchor constraintEqualToConstant:0];

    /* The status bar: a 1 pt rule, then the bar itself (shared_look_status_h)
     * with its label centred on the bar alone, as Files lays it out; a
     * rule inside the bar would leave the text half a point low. */
    NSView *status = [[NSView alloc] initWithFrame:NSZeroRect];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    status.wantsLayer = YES;
    [root addSubview:status];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    rule.boxType = NSBoxSeparator;
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:rule];
    self.status_label = shared_ui_status_label(status, status.centerYAnchor, NSTextAlignmentLeft);
    /* A thin determinate bar at the bar's right, as Safari's address-field
     * progress, following the web view's estimatedProgress; hidden while idle. */
    self.loading_bar = [[NSProgressIndicator alloc] init];
    self.loading_bar.translatesAutoresizingMaskIntoConstraints = NO;
    self.loading_bar.style         = NSProgressIndicatorStyleBar;
    self.loading_bar.controlSize   = NSControlSizeMini;   /* the thinnest bar, in the 20 pt status bar */
    self.loading_bar.indeterminate = NO;
    self.loading_bar.minValue      = 0.0;
    self.loading_bar.maxValue      = 1.0;
    self.loading_bar.hidden        = YES;
    [status addSubview:self.loading_bar];

    self.find_bar_height = [self.find_bar.heightAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [self.automation_banner.topAnchor constraintEqualToAnchor:root.topAnchor],
        [self.automation_banner.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.automation_banner.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        self.automation_banner_height,
        [self.automation_label.centerYAnchor constraintEqualToAnchor:self.automation_banner.centerYAnchor],
        [self.automation_label.centerXAnchor constraintEqualToAnchor:self.automation_banner.centerXAnchor],
        [self.automation_label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.automation_banner.leadingAnchor constant:browser_look_find_pad],
        [self.automation_label.trailingAnchor constraintLessThanOrEqualToAnchor:self.automation_banner.trailingAnchor constant:-browser_look_find_pad],
        [self.find_bar.topAnchor constraintEqualToAnchor:self.automation_banner.bottomAnchor],
        [self.find_bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.find_bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        self.find_bar_height,
        [self.web_view.topAnchor constraintEqualToAnchor:self.find_bar.bottomAnchor],
        [self.web_view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.web_view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [rule.topAnchor constraintEqualToAnchor:self.web_view.bottomAnchor],
        [rule.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1],
        [status.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [status.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [status.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [status.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [status.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [self.status_label.leadingAnchor constraintEqualToAnchor:status.leadingAnchor constant:shared_look_status_inset],
        [self.status_label.trailingAnchor constraintLessThanOrEqualToAnchor:self.loading_bar.leadingAnchor constant:-shared_look_status_inset],
        [self.loading_bar.trailingAnchor constraintEqualToAnchor:status.trailingAnchor constant:-shared_look_status_inset],
        [self.loading_bar.centerYAnchor constraintEqualToAnchor:status.centerYAnchor],
        [self.loading_bar.widthAnchor constraintEqualToConstant:browser_look_loading_bar_w],
    ]];
    self.find_bar.hidden = YES;
}

/*
 * make_find_bar — the Find bar: a search field, previous and next, a
 * result label and Done.
 *
 * Output:
 *   the bar, not yet constrained.
 */
- (NSView *)
make_find_bar
{
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;

    NSSearchField *field = [[NSSearchField alloc] initWithFrame:NSZeroRect];
    field.placeholderString = @"Find in page";
    field.delegate          = self;
    field.sendsSearchStringImmediately = YES;
    field.sendsWholeSearchString       = NO;
    field.target = self;
    field.action = @selector(find_typed:);
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:field];
    self.find_field = field;

    NSButton *previous = [NSButton buttonWithImage:shared_ui_symbol(@"chevron.up", 0) target:self action:@selector(find_previous:)];
    NSButton *next     = [NSButton buttonWithImage:shared_ui_symbol(@"chevron.down", 0) target:self action:@selector(find_next:)];
    NSButton *done     = [NSButton buttonWithTitle:@"Done" target:self action:@selector(hide_find:)];
    previous.toolTip = @"Previous match";
    next.toolTip     = @"Next match";
    for (NSButton *button in @[previous, next, done]) {
        button.bezelStyle  = NSBezelStyleAccessoryBarAction;
        button.controlSize = NSControlSizeSmall;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [bar addSubview:button];
    }
    self.find_result = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentLeft);

    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];
    rule.boxType = NSBoxSeparator;
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:rule];

    [NSLayoutConstraint activateConstraints:@[
        [field.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:browser_look_find_pad],
        [field.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [field.widthAnchor constraintEqualToConstant:browser_look_find_field_w],
        [previous.leadingAnchor constraintEqualToAnchor:field.trailingAnchor constant:browser_look_find_pad],
        [previous.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [next.leadingAnchor constraintEqualToAnchor:previous.trailingAnchor constant:2],
        [next.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [self.find_result.leadingAnchor constraintEqualToAnchor:next.trailingAnchor constant:browser_look_find_pad],
        [self.find_result.trailingAnchor constraintLessThanOrEqualToAnchor:done.leadingAnchor constant:-browser_look_find_pad],
        [done.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-browser_look_find_pad],
        [done.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [rule.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [rule.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
    ]];
    shared_ui_use_ui_font(bar);
    return bar;
}

/*
 * build_toolbar — the window's toolbar: icon-only command buttons from the
 * command table around the address field.
 */
- (void)
build_toolbar
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:toolbar_ident];
    toolbar.delegate                = self;
    toolbar.displayMode             = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbar = toolbar;
}

/*
 * toolbar_idents — the toolbar's items, left to right: the navigation
 * buttons shown, a space, the address item (the certificate button and
 * the field), a space, the other buttons shown (the shield, the ⋯ menu's
 * commands), then the ⋯ menu, which is always there.  Every list this
 * returns keeps the same order, the spaces included, so one is always a
 * subsequence of the full one (apply_toolbar relies on it).
 *
 * Inputs:
 *   shown — the identifiers of the buttons shown (the context's
 *           toolbar_buttons), or nil for every button
 *
 * Output:
 *   the identifiers.
 */
static NSArray<NSToolbarItemIdentifier> *
toolbar_idents(NSArray<NSString *> *shown)
{
    size_t count = 0;
    const browser_toolbar_button *buttons = browser_toolbar_buttons(&count);
    NSMutableArray<NSToolbarItemIdentifier> *idents = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        if (i == browser_toolbar_leading_count) {
            [idents addObjectsFromArray:@[NSToolbarSpaceItemIdentifier, address_item_ident, NSToolbarSpaceItemIdentifier]];
        }
        if (shown == nil || [shown containsObject:buttons[i].ident]) {
            [idents addObject:buttons[i].ident];
        }
    }
    [idents addObject:overflow_item_ident];
    return idents;
}

/*
 * apply_toolbar — bring the toolbar's items in line with Settings ▸
 * Toolbar: the items no longer wanted go, the newly wanted are inserted
 * in their places.  The items both lists hold stay as they are, the
 * address field among them, so its text and focus survive.  Windows'
 * toolbars share one identifier and AppKit repeats an insert or a removal
 * in every one of them, so by the time a second window gets here its
 * toolbar may already match: then nothing changes.
 */
- (void)
apply_toolbar
{
    NSToolbar *toolbar = self.window.toolbar;
    NSArray<NSToolbarItemIdentifier> *wanted = toolbar_idents(self.context.toolbar_buttons);
    for (NSInteger i = (NSInteger)toolbar.items.count - 1; i >= 0; i--) {
        if (![wanted containsObject:toolbar.items[(NSUInteger)i].itemIdentifier]) {
            [toolbar removeItemAtIndex:i];
        }
    }
    for (NSUInteger i = 0; i < wanted.count; i++) {
        if (i >= toolbar.items.count || ![toolbar.items[i].itemIdentifier isEqualToString:wanted[i]]) {
            [toolbar insertItemWithItemIdentifier:wanted[i] atIndex:(NSInteger)i];
        }
    }
}

/*
 * overflow_menu — the ⋯ menu's commands: reader, the downloads and the
 * Library, then Sort Tabs, which validates disabled with a single tab.
 * The items validate through the responder chain as the menu bar's do, so
 * their titles follow the page (Hide Reader).
 *
 * Output:
 *   the menu.
 */
static NSMenu *
overflow_menu(void)
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"More"];
    [menu addItem:shared_command_menu_item(@"reader-mode", nil)];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_command_menu_item(@"show-downloads", nil)];
    [menu addItem:shared_command_menu_item(@"show-library", nil)];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItem:shared_command_menu_item(@"sort-tabs", nil)];
    return menu;
}

/*
 * toolbarDefaultItemIdentifiers: — the items shown: those Settings ▸
 * Toolbar chose.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *
 * Output:
 *   toolbar_idents() of the context's toolbar_buttons.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents(self.context.toolbar_buttons);
}

/*
 * toolbarAllowedItemIdentifiers: — every item the toolbar can show: the
 * toolbar is customised in Settings ▸ Toolbar, not by AppKit's sheet
 * (allowsUserCustomization is off), and apply_toolbar inserts from this
 * set.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *
 * Output:
 *   toolbar_idents() of every button.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return toolbar_idents(nil);
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — make one item:
 * the address field, the security glyph, or a command button.
 *
 * Inputs:
 *   toolbar — the window's toolbar (unused)
 *   ident   — the item's identifier
 *   flag    — unused
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident willBeInsertedIntoToolbar:(BOOL)flag
{
    if ([ident isEqualToString:address_item_ident]) {
        /* The same field as Files' path bar: a rounded, monospaced,
         * single-line field in a box that carries the item's size, and a
         * bookmark glyph (filled when the page is bookmarked) inside the
         * field at its right end, where Files has its favorites star.  The certificate button is a bare
         * glyph too, inside the field at its left end, where a browser's
         * lock goes, its glyph the connection's state (update_security).
         * The cell keeps the text clear of both.  Both are
         * shared_link_buttons: over a text field the pointer would be the
         * I-beam, and the hand is what says they can be clicked.
         * A toolbar item sizes a custom view from its constraints, so the
         * box fixes the height (a bare field gets squeezed and clips the
         * bottom of its text) and bounds the width: a >= and a <= constraint,
         * nothing equal (an equal one, however weak, is the fitting size,
         * and the whole toolbar overflows). */
        NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, browser_look_address_min_w, browser_look_address_h)];
        NSTextField *field = [[browser_address_field alloc] initWithFrame:NSZeroRect];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.placeholderString = @"Search or enter an address";
        field.bezelStyle        = NSTextFieldRoundedBezel;
        field.font              = [NSFont monospacedSystemFontOfSize:browser_look_address_font weight:NSFontWeightRegular];
        field.delegate          = self;
        field.target            = self;
        field.action            = @selector(address_entered:);
        field.focusRingType     = NSFocusRingTypeNone;
        field.usesSingleLineMode = YES;
        field.cell.wraps         = NO;
        field.cell.scrollable    = YES;
        field.lineBreakMode      = NSLineBreakByTruncatingTail;
        [box addSubview:field];
        NSButton *lock = [shared_link_button buttonWithImage:shared_ui_symbol(@"lock.open.fill", browser_look_glyph_font) target:self
                                            action:@selector(show_certificate)];
        lock.translatesAutoresizingMaskIntoConstraints = NO;
        lock.bordered = NO;   /* a bare glyph over the field */
        [box addSubview:lock];
        self.certificate_button = lock;
        NSButton *mark = [shared_link_button buttonWithImage:shared_ui_symbol(@"bookmark", browser_look_glyph_font) target:self
                                            action:@selector(bookmark_page)];
        mark.translatesAutoresizingMaskIntoConstraints = NO;
        mark.bordered = NO;   /* a bare glyph over the field */
        [box addSubview:mark];
        self.bookmark_button = mark;
        [NSLayoutConstraint activateConstraints:@[
            [box.heightAnchor constraintEqualToConstant:browser_look_address_h],
            [box.widthAnchor constraintGreaterThanOrEqualToConstant:browser_look_address_min_w],
            [box.widthAnchor constraintLessThanOrEqualToConstant:browser_look_address_max_w],
            [field.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
            [field.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
            [field.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],
            [mark.trailingAnchor constraintEqualToAnchor:field.trailingAnchor constant:-browser_look_field_pad],
            [mark.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
            [mark.widthAnchor constraintEqualToConstant:browser_look_bookmark_w],
            [lock.leadingAnchor constraintEqualToAnchor:field.leadingAnchor constant:browser_look_field_pad],
            [lock.centerYAnchor constraintEqualToAnchor:field.centerYAnchor],
            [lock.widthAnchor constraintEqualToConstant:browser_look_lock_w],
        ]];
        [self refresh_bookmarked];
        [self update_security];
        [box setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        self.address = field;
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
        item.view    = box;
        item.label   = @"Address";
        item.toolTip = @"Search or enter an address";
        item.visibilityPriority = NSToolbarItemVisibilityPriorityHigh;
        return item;
    }
    if ([ident isEqualToString:overflow_item_ident]) {
        /* Bordered like the command buttons; the menu drops from it with
         * no chevron of its own. */
        NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:ident];
        item.menu           = overflow_menu();
        item.label          = @"More";
        item.toolTip        = @"Reader, downloads, the Library and tab sorting";
        item.image          = shared_ui_symbol(@"ellipsis", 0.0);
        item.showsIndicator = NO;
        item.bordered       = YES;
        return item;
    }
    if ([ident isEqualToString:@"back"] || [ident isEqualToString:@"forward"]) {
        /* A press and hold lists the pages that way (menuNeedsUpdate:). */
        NSMenu *pages = [[NSMenu alloc] init];
        pages.identifier = ident;
        pages.delegate   = self;
        return shared_command_menu_toolbar_item(ident, pages);
    }
    return shared_command_toolbar_item(ident);
}

/*
 * menuNeedsUpdate: — Back's or Forward's press-and-hold menu is about to
 * open: fill it with the tab's pages that way, nearest first, at most
 * browser_look_nav_menu of them, each with its site's icon, its title (its
 * address when it has none) and its address as the tooltip.  The list is
 * WebKit's own back/forward list, so it is the tab's, private tabs
 * included, and choosing a page jumps there as that many Backs would.
 *
 * Inputs:
 *   menu — the menu; its identifier is the item's, "back" or "forward"
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    [menu removeAllItems];
    WKBackForwardList *history = self.web_view.backForwardList;
    BOOL back = [menu.identifier isEqualToString:@"back"];
    /* backList runs oldest to newest; the nearest page leads the menu. */
    NSArray<WKBackForwardListItem *> *pages = back ? history.backList.reverseObjectEnumerator.allObjects
                                                   : history.forwardList;
    NSUInteger shown = MIN(pages.count, (NSUInteger)browser_look_nav_menu);
    for (NSUInteger i = 0; i < shown; i++) {
        WKBackForwardListItem *page = pages[i];
        NSString *address = page.URL.absoluteString ?: @"";
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:page.title.length > 0 ? page.title : address
                                                      action:@selector(go_to_page:) keyEquivalent:@""];
        item.target            = self;
        item.representedObject = page;
        item.toolTip           = address;
        item.image             = [self.context.favicons icon_for_url:address];
        [menu addItem:item];
    }
}

/*
 * go_to_page: — a page chosen from Back's or Forward's menu: show it.
 *
 * Inputs:
 *   sender — the menu item; its representedObject is the
 *            WKBackForwardListItem
 */
- (void)
go_to_page:(NSMenuItem *)sender
{
    [self.web_view goToBackForwardListItem:sender.representedObject];
}

/* ── Observing the web view ─────────────────────────────────────────────── */

/*
 * observe — watch the web view's title, URL, loading state and the rest.
 */
- (void)
observe
{
    for (size_t i = 0; i < OBSERVED_COUNT; i++) {
        [self.web_view addObserver:self forKeyPath:observed_keys[i] options:NSKeyValueObservingOptionNew context:NULL];
    }
    self.observing = YES;
}

/*
 * observeValueForKeyPath:ofObject:change:context: — a watched property of
 * the web view moved: show it.
 *
 * Inputs:
 *   key_path — which
 *   object   — the web view (unused)
 *   change   — unused
 *   context  — unused
 */
- (void)
observeValueForKeyPath:(NSString *)key_path ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if ([key_path isEqualToString:@"title"]) {
        [self update_title];
        [self note_title];
    } else if ([key_path isEqualToString:@"URL"]) {
        [self show_current_url];
        [self update_title];
        [self update_security];
        [self refresh_bookmarked];
        [self update_favicon];
    } else if ([key_path isEqualToString:@"loading"]) {
        self.loading_bar.doubleValue = self.web_view.estimatedProgress;
        self.loading_bar.hidden      = !self.web_view.loading;
    } else if ([key_path isEqualToString:@"estimatedProgress"]) {
        self.loading_bar.doubleValue = self.web_view.estimatedProgress;
    } else if ([key_path isEqualToString:@"hasOnlySecureContent"] || [key_path isEqualToString:@"serverTrust"]) {
        /* Both arrive after the URL, once the response is in: the lock
         * waits for them (on the URL change alone the trust is still NULL). */
        [self update_security];
    }
    [self.window.toolbar validateVisibleItems];
}

/*
 * note_title — the page's title changed: history takes it once it has
 * settled, browser_look_title_write_s after the last change (a page sets
 * its title several times while loading, a web app on every view), not
 * per change.
 */
- (void)
note_title
{
    [self.title_timer invalidate];
    self.title_timer = [NSTimer scheduledTimerWithTimeInterval:browser_look_title_write_s target:self
                                                      selector:@selector(write_title:) userInfo:nil repeats:NO];
}

/*
 * write_title: — the settled title into history (note_title), unless the
 * tab is private or shows the error page.
 *
 * Inputs:
 *   timer — the timer, or nil when the tab closes with a write pending
 */
- (void)
write_title:(NSTimer *)timer
{
    [self.title_timer invalidate];
    self.title_timer = nil;
    NSString *url = self.web_view.URL.absoluteString, *title = self.web_view.title;
    if (!self.is_private && self.error_navigation == nil && url != nil && title.length > 0) {
        browser_store_history_title(self.context.store, url.UTF8String, title.UTF8String, NULL);
    }
}

/*
 * update_title — the window (and tab) title: the page's title (a restored
 * tab's saved one until it loads), else its host, else the app's name; the page's address after it when Settings
 * says so (url_in_title); private tabs say so last.
 */
- (void)
update_title
{
    NSString *title = self.deferred_entry != nil ? self.deferred_entry[@"title"] : self.web_view.title;
    if (title.length == 0) {
        title = [NSURL URLWithString:self.current_url].host ?: @BROWSER_APP_NAME;
    }
    if (self.context.url_in_title && self.current_url.length > 0) {
        title = [NSString stringWithFormat:@"%@ — %@", title, self.current_url];
    }
    self.window.title = self.is_private ? [title stringByAppendingString:@" — Private"] : title;
}

/*
 * show_current_url — the address field shows the page's URL, unless the
 * user is typing in it.
 */
- (void)
show_current_url
{
    if (self.window.firstResponder == self.address.currentEditor) {
        return;
    }
    self.address.stringValue = self.current_url;
    self.address.toolTip     = self.current_url;
}

/*
 * current_url — see browser_window.h.
 */
- (NSString *)
current_url
{
    if (self.deferred_entry != nil) {
        return self.deferred_entry[@"url"];
    }
    NSString *url = self.web_view.URL.absoluteString;
    return url != nil && ![url isEqualToString:@"about:blank"] ? url : @"";
}

/*
 * update_security — the certificate button inside the address field: a
 * closed lock (lock.fill) for an HTTPS page whose certificate WebKit
 * accepted with everything on it encrypted, an open lock
 * (lock.open.fill) otherwise; its tooltip is the connection line, which
 * the certificate panel repeats.  It is enabled on an HTTPS page, which
 * has a certificate to show (a button in a custom view is not validated
 * with the toolbar's items).
 */
- (void)
update_security
{
    BOOL https  = [self.web_view.URL.scheme isEqualToString:@"https"];
    BOOL secure = https && self.web_view.serverTrust != NULL && self.web_view.hasOnlySecureContent;
    self.certificate_button.image   = shared_ui_symbol(secure ? @"lock.fill" : @"lock.open.fill", browser_look_glyph_font);
    self.certificate_button.toolTip = [self connection_line];
    self.certificate_button.enabled = https;
}

/*
 * connection_line — one line on the page's connection.
 *
 * Output:
 *   the line.
 */
- (NSString *)
connection_line
{
    NSURL *url = self.web_view.URL;
    if ([url.scheme isEqualToString:@"https"]) {
        return self.web_view.hasOnlySecureContent
            ? [NSString stringWithFormat:@"Encrypted connection to %@.", url.host]
            : @"Encrypted page with some content loaded unencrypted.";
    }
    if ([url.scheme isEqualToString:@"http"]) {
        return @"Not encrypted: anyone on the network can read this page. No certificate.";
    }
    return @"No certificate: not a web page.";
}

/*
 * show_certificate — the certificate button was clicked: the certificate
 * panel for the page's trust, or a notice when the page came without one
 * (the button is disabled then, but the command path can still arrive
 * here).
 */
- (void)
show_certificate
{
    SecTrustRef trust = self.web_view.serverTrust;
    if (trust == NULL) {
        shared_ui_notice(self.window, @"No certificate", [self connection_line], nil);
        return;
    }
    browser_certificate_panel(trust, self.web_view.URL, self.window);
}

/*
 * refresh_bookmarked — is the page bookmarked?  Cached for the menu
 * item's validation, which AppKit asks after every event, and shown on the
 * button at the address field's end: a filled bookmark (bookmark.fill)
 * for a bookmarked page, an outline (bookmark) for one that is not, with
 * a tooltip saying what a click does.  The other Hermit OS apps mark
 * favorites with a star; Browser keeps bookmarks, so it shows the bookmark
 * glyph instead, on purpose.
 */
- (void)
refresh_bookmarked
{
    NSString *url = self.current_url;
    int64_t   id  = 0;
    self.bookmarked = url.length > 0 && browser_store_bookmark_find(self.context.store, url.UTF8String, &id, NULL) == 1;
    self.bookmark_button.image   = shared_ui_symbol(self.bookmarked ? @"bookmark.fill" : @"bookmark", browser_look_glyph_font);
    self.bookmark_button.toolTip = self.bookmarked ? @"Remove Bookmark…" : @"Add Bookmark…";
    self.bookmark_button.enabled = url.length > 0;
}

/* ── Loading ────────────────────────────────────────────────────────────── */

/*
 * load_url: — see browser_window.h.
 */
- (void)
load_url:(NSURL *)url
{
    [self load_url:url guessed:NO];
}

/*
 * load_url:guessed: — load a page.
 *
 * Inputs:
 *   url     — the address; nil does nothing
 *   guessed — YES when its https:// was not typed: should nothing answer
 *             there soon, http:// is tried (load_failed:error:)
 */
- (void)
load_url:(NSURL *)url guessed:(BOOL)guessed
{
    if (url == nil) {
        return;
    }
    /* A navigation started elsewhere (a bookmark, a menu, the control
     * socket) while the address field still holds the keyboard ends the
     * editing there: show_current_url leaves a field being edited alone,
     * so it would go on showing the old address. */
    if (self.window.firstResponder == self.address.currentEditor) {
        [self.window makeFirstResponder:self.web_view];
    }
    self.pending_navigation = url.isFileURL
        ? [self.web_view loadFileURL:url allowingReadAccessToURL:url.URLByDeletingLastPathComponent]
        : [self.web_view loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy
                                                  timeoutInterval:guessed ? browser_look_https_timeout : browser_look_load_timeout]];
    self.guessed_url = guessed ? url : nil;
}

/*
 * load_input: — see browser_window.h.
 */
- (void)
load_input:(NSString *)text
{
    NSURL    *url   = [self url_for_text:text search:NO];
    NSString *typed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self load_url:url guessed:[url.absoluteString isEqualToString:[@"https://" stringByAppendingString:typed]]];
}

/*
 * url_for_text:search: — the URL for some text under the search engine
 * Settings picked: what the address bar makes of it (url_input.h), or,
 * with search, always the search for it.
 *
 * Inputs:
 *   text   — the text
 *   search — YES to search even for text that looks like an address
 *
 * Output:
 *   the URL, or nil for blank text.
 */
- (NSURL *)
url_for_text:(NSString *)text search:(BOOL)search
{
    char *engine_id  = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH, BROWSER_SEARCH_DEFAULT);
    char *custom     = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH_CUSTOM, "");
    const char *query = browser_search_url(engine_id, custom);
    char *url = search ? browser_search_from_text(text.UTF8String, query)
                       : browser_url_from_input(text.UTF8String, query);
    free(engine_id);
    free(custom);
    if (url == NULL) {
        return nil;
    }
    NSURL *parsed = [NSURL URLWithString:browser_string(url)]
                 ?: [NSURL URLWithString:[browser_string(url) stringByAddingPercentEncodingWithAllowedCharacters:
                                          NSCharacterSet.URLQueryAllowedCharacterSet]];
    free(url);
    return parsed;
}

/*
 * search_engine_name — see browser_web_search above.
 */
- (NSString *)
search_engine_name
{
    char *engine_id = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH, BROWSER_SEARCH_DEFAULT);
    const browser_search_engine *engine = browser_search_engine_find(engine_id);
    free(engine_id);
    if (engine->url != NULL) {
        return browser_string(engine->name);
    }
    char *custom = browser_store_setting(self.context.store, BROWSER_SETTING_SEARCH_CUSTOM, "");
    char *host   = browser_url_host(browser_search_url(BROWSER_SEARCH_CUSTOM, custom));
    free(custom);
    NSString *name = host != NULL ? browser_string(host) : @"the Web";
    free(host);
    return name;
}

/*
 * search_web_for: — see browser_web_search above.
 */
- (void)
search_web_for:(NSString *)text
{
    NSURL *url = [self url_for_text:text search:YES];
    if (url != nil) {
        [self open_tab_with_url:url in_front:YES];
    }
}

/*
 * show_home — see browser_window.h.
 */
- (void)
show_home
{
    char *home = browser_store_setting(self.context.store, BROWSER_SETTING_HOME, BROWSER_HOME_DEFAULT);
    if (home[0] == '\0') {
        [self show_start_page];
    } else {
        [self load_input:browser_string(home)];
    }
    free(home);
}

/*
 * show_start_page — see browser_window.h.  The page is read from the
 * bundle once and kept: it is a few hundred bytes and never changes.
 */
- (void)
show_start_page
{
    static NSString *page;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle URLForResource:start_page_name withExtension:@"html"];
        page = (url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] : nil) ?: @"";
    });
    self.pending_navigation = [self.web_view loadHTMLString:page baseURL:nil];
    [self focus_address];
}

/*
 * session_entry — see browser_window.h.
 */
- (NSDictionary<NSString *, id> *)
session_entry
{
    if (self.deferred_entry != nil) {
        return self.deferred_entry;
    }
    NSMutableDictionary<NSString *, id> *entry = [@{@"url": self.current_url, @"title": self.web_view.title ?: @""} mutableCopy];
    id state = self.current_url.length > 0 ? self.web_view.interactionState : nil;
    if ([state isKindOfClass:NSData.class]) {
        entry[@"state"] = state;
    }
    return entry;
}

/*
 * restore_session_entry:now: — see browser_window.h.
 */
- (void)
restore_session_entry:(NSDictionary<NSString *, id> *)entry now:(BOOL)now
{
    self.deferred_entry = entry;
    if (now) {
        [self show_deferred_entry];
        return;
    }
    [self update_title];
    [self show_current_url];
    [self update_favicon];
}

/*
 * show_deferred_entry — load what a restored tab held: WebKit's
 * back-forward state, which goes to its current page; the address alone
 * when there is no state or WebKit refused it; the start page for a tab
 * that had none.  Nothing when the tab has no deferred entry.
 */
- (void)
show_deferred_entry
{
    NSDictionary<NSString *, id> *entry = self.deferred_entry;
    if (entry == nil) {
        return;
    }
    self.deferred_entry = nil;
    NSData *state = entry[@"state"];
    if (state != nil) {
        self.web_view.interactionState = state;
    }
    if (self.web_view.backForwardList.currentItem == nil) {
        NSURL *url = [entry[@"url"] length] > 0 ? [NSURL URLWithString:entry[@"url"]] : nil;
        if (url != nil) {
            [self load_url:url];
        } else {
            [self show_start_page];
        }
    }
}

/*
 * open_tab_with_url:in_front: — see browser_window.h.
 */
- (browser_window *)
open_tab_with_url:(NSURL *)url in_front:(BOOL)in_front
{
    browser_window *tab = [self add_tab:in_front];
    if (url != nil) {
        [tab load_url:url];
    } else {
        [tab show_start_page];
    }
    return tab;
}

/*
 * add_tab: — see browser_window.h.
 */
- (browser_window *)
add_tab:(BOOL)in_front
{
    browser_window *tab = [[browser_window alloc] init_with_context:self.context private:self.is_private
                                                         data_store:self.data_store configuration:nil];
    [self.window addTabbedWindow:tab.window ordered:NSWindowAbove];
    if (in_front) {
        [tab.window makeKeyAndOrderFront:nil];
    }
    return tab;
}

/*
 * focus_address — see browser_window.h.
 */
- (void)
focus_address
{
    [self.window makeFirstResponder:self.address];
    [self.address.currentEditor selectAll:nil];
}

/*
 * show_status: — see browser_window.h.
 */
- (void)
show_status:(NSString *)message
{
    self.status_message = message;
    shared_ui_status_show(self.status_label, message, NO);
}

/*
 * show_passing_status: — see browser_window.h.
 */
- (void)
show_passing_status:(NSString *)message
{
    self.status_message = nil;     /* a hover ends it, as it ends no steady one */
    shared_ui_status_show(self.status_label, message, YES);
}

/*
 * setAutomation_agent: — see browser_window.h.
 *
 * Inputs:
 *   agent — who is driving, or nil
 */
- (void)
setAutomation_agent:(NSString *)agent
{
    /* U+FE0E asks for the ‼ as text, drawn white like the rest: the emoji
     * form is red, and vanishes on the red strip. */
    _automation_agent = agent.length > 0 ? [agent copy] : nil;
    BOOL shown = _automation_agent != nil;
    self.automation_banner.hidden          = !shown;
    self.automation_banner_height.constant = shown ? browser_look_automation_banner_h : 0;
    self.automation_label.stringValue      = shown ? [NSString stringWithFormat:@"\u203C\uFE0E This tab is being controlled by automation: %@ \u203C\uFE0E", agent] : @"";
    NSString *tip = shown ? @"A program is driving this tab over the control socket. "
                            @"Switch automation off (Tools ▸ Automation, the toolbar's antenna, or Settings ▸ General) to end it." : nil;
    self.automation_banner.toolTip = tip;
    self.automation_label.toolTip  = tip;
}

/*
 * hover_link: — see the class extension.
 */
- (void)
hover_link:(NSString *)href
{
    shared_ui_status_show(self.status_label, href.length > 0 ? href : self.status_message, NO);
}

/* ── The address field ──────────────────────────────────────────────────── */

/*
 * address_entered: — Return in the address field: go there.  Text that is
 * the completion the field offered loads the history URL it stood for.
 *
 * Inputs:
 *   sender — the field
 */
- (void)
address_entered:(id)sender
{
    NSString *text = self.address.stringValue;
    if (self.completion_url != nil && [text isEqualToString:self.completion_shown]) {
        [self load_url:[NSURL URLWithString:self.completion_url]];
    } else {
        [self load_input:text];
    }
    self.completion_url = nil;
    [self.window makeFirstResponder:self.web_view];
}

/*
 * completion_display:for: — how a history URL is shown as the completion
 * of typed text: the URL from the point the typed text matches (its
 * start, after its scheme, or after "www."), so what was typed stays as
 * typed.
 *
 * Inputs:
 *   url   — the history URL
 *   typed — the text
 *
 * Output:
 *   the text to show, or nil when the URL does not continue the text.
 */
- (NSString *)
completion_display:(NSString *)url for:(NSString *)typed
{
    if (typed.length == 0) {
        return nil;
    }
    NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithObject:@0];
    NSRange scheme = [url rangeOfString:@"://"];
    if (scheme.location != NSNotFound) {
        NSUInteger after = scheme.location + 3;
        [offsets addObject:@(after)];
        if ([[url substringFromIndex:after] hasPrefix:@"www."]) {
            [offsets addObject:@(after + 4)];
        }
    }
    for (NSNumber *offset in offsets) {
        NSString *tail = [url substringFromIndex:offset.unsignedIntegerValue];
        if (tail.length > typed.length && [tail.lowercaseString hasPrefix:typed.lowercaseString]) {
            return [typed stringByAppendingString:[tail substringFromIndex:typed.length]];
        }
    }
    return nil;
}

/*
 * controlTextDidChange: — typing in the address field: offer the history's
 * best continuation, selected after the typed text so the next key
 * replaces it.  Only when text was added (a deletion offers nothing), and
 * never for text with a space (a search).  In the Find field: search.
 *
 * Inputs:
 *   note — the field's notification
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    if (note.object == self.find_field) {
        [self find:self.find_field.stringValue backwards:NO];
        return;
    }
    if (note.object != self.address || self.completing) {
        return;
    }
    NSTextView *editor = (NSTextView *)self.address.currentEditor;
    NSString   *typed  = self.address.stringValue;
    self.completion_url = nil;
    if (typed.length == 0 || [typed containsString:@" "] || editor.selectedRange.location != typed.length) {
        return;
    }
    /* A deletion leaves the cursor at the end too: the key tells.        */
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeKeyDown && event.charactersIgnoringModifiers.length > 0) {
        unichar c = [event.charactersIgnoringModifiers characterAtIndex:0];
        if (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) {
            return;
        }
    }
    char *url = NULL;
    if (browser_store_history_complete(self.context.store, typed.UTF8String, &url, NULL) != 1 || url == NULL) {
        return;
    }
    NSString *full    = browser_string(url);
    NSString *display = [self completion_display:full for:typed];
    free(url);
    if (display == nil) {
        return;
    }
    self.completing = YES;
    self.completion_url   = full;
    self.completion_shown = display;
    editor.string = display;
    editor.selectedRange = NSMakeRange(typed.length, display.length - typed.length);
    self.completing = NO;
}

/*
 * control:textView:doCommandBySelector: — Escape in the address field puts
 * the page's URL back and returns to the page; in the Find field it closes
 * the bar.
 *
 * Inputs:
 *   control  — the field
 *   view     — its editor (unused)
 *   selector — the command
 *
 * Output:
 *   YES when handled here.
 */
- (BOOL)
control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)selector
{
    if (selector != @selector(cancelOperation:)) {
        return NO;
    }
    if (control == self.address) {
        self.completion_url = nil;
        self.address.stringValue = self.current_url;
        [self.window makeFirstResponder:self.web_view];
        return YES;
    }
    if (control == self.find_field) {
        [self hide_find:nil];
        return YES;
    }
    return NO;
}

/* ── Find ───────────────────────────────────────────────────────────────── */

/*
 * show_find — open the Find bar and put the cursor in it.
 */
- (void)
show_find
{
    self.find_bar.hidden = NO;
    self.find_bar_height.constant = browser_look_find_bar_h;
    [self.window makeFirstResponder:self.find_field];
}

/*
 * hide_find: — close the Find bar.
 *
 * Inputs:
 *   sender — unused
 */
- (void)
hide_find:(id)sender
{
    self.find_bar.hidden = YES;
    self.find_bar_height.constant = 0;
    self.find_result.stringValue = @"";
    [self.window makeFirstResponder:self.web_view];
}

/*
 * find:backwards: — search the page for text, wrapping.
 *
 * Inputs:
 *   text      — what to find; empty clears the result
 *   backwards — YES to search up
 */
- (void)
find:(NSString *)text backwards:(BOOL)backwards
{
    if (text.length == 0) {
        self.find_result.stringValue = @"";
        return;
    }
    WKFindConfiguration *config = [[WKFindConfiguration alloc] init];
    config.backwards     = backwards;
    config.caseSensitive = NO;
    config.wraps         = YES;
    __weak browser_window *weak_self = self;
    [self.web_view findString:text withConfiguration:config completionHandler:^(WKFindResult *result) {
        weak_self.find_result.stringValue = result.matchFound ? @"" : @"Not found";
    }];
}

/*
 * find_typed: — the Find field's action (Return): the next match.
 *
 * Inputs:
 *   sender — the field
 */
- (void)
find_typed:(id)sender
{
    [self find:self.find_field.stringValue backwards:NO];
}

/*
 * find_next: — the next match.
 *
 * Inputs:
 *   sender — unused
 */
- (void)
find_next:(id)sender
{
    if (self.find_bar.hidden) {
        [self show_find];
    }
    [self find:self.find_field.stringValue backwards:NO];
}

/*
 * find_previous: — the match before.
 *
 * Inputs:
 *   sender — unused
 */
- (void)
find_previous:(id)sender
{
    if (self.find_bar.hidden) {
        [self show_find];
    }
    [self find:self.find_field.stringValue backwards:YES];
}

/* ── Zoom ───────────────────────────────────────────────────────────────── */

/*
 * set_zoom: — the page zoom, clamped, remembered for the site (not from a
 * private tab, which leaves no trace of the sites it visits).
 *
 * Inputs:
 *   percent — the zoom, 100 = actual size
 */
- (void)
set_zoom:(double)percent
{
    percent = MAX(browser_look_zoom_min, MIN(browser_look_zoom_max, percent));
    self.web_view.pageZoom = percent / 100.0;
    if (self.current_host.length > 0 && !self.is_private) {
        browser_store_site_set_zoom(self.context.store, self.current_host.UTF8String, (int)lround(percent), NULL);
    }
    [self show_status:percent == 100 ? @"" : [NSString stringWithFormat:@"Zoom %d%%", (int)lround(percent)]];
}

/*
 * apply_site_zoom — the zoom remembered for the page's site, or actual
 * size.
 */
- (void)
apply_site_zoom
{
    int zoom = 100;
    if (self.current_host.length > 0) {
        browser_store_site_zoom(self.context.store, self.current_host.UTF8String, &zoom, NULL);
    }
    self.web_view.pageZoom = zoom / 100.0;
}

/* ── Bookmarks ──────────────────────────────────────────────────────────── */

/*
 * bookmark_page — Add Bookmark: browser_bookmark_panel for the page, its
 * title and address filed at the top level unless changed; for a page
 * already bookmarked, a panel offers to remove it instead.
 */
- (void)
bookmark_page
{
    NSString *url = self.current_url;
    if (url.length == 0) {
        return;
    }
    int64_t existing = 0;
    if (browser_store_bookmark_find(self.context.store, url.UTF8String, &existing, NULL) == 1) {
        __weak browser_window *weak_self = self;
        shared_ui_confirm(self.window, @"Remove this bookmark?", @"The page stays in your history.", @"Remove", NO,
                          ^(BOOL confirmed) {
            if (confirmed) {
                browser_store_bookmark_remove(weak_self.context.store, existing, NULL);
                browser_store_touched();
            }
        });
        return;
    }
    browser_bookmark_panel(self.window, self.context.store, 0, self.web_view.title, url, 0);
}

/* ── The content blocker and plugins ────────────────────────────────────── */

/*
 * apply_adblock_for_host: — give the web view the rule lists for a host
 * (none when the site is allowed), before its page loads.  The same lists
 * as it holds are left alone: swapping rule lists is not free, and most
 * navigations and blocker notices change nothing for this tab.
 *
 * Inputs:
 *   host — the page's host, or nil
 */
- (void)
apply_adblock_for_host:(NSString *)host
{
    NSArray<WKContentRuleList *> *lists = [self.context.adblock rule_lists_for_host:host];
    if ([lists isEqualToArray:self.applied_rules]) {
        return;
    }
    WKUserContentController *content = self.web_view.configuration.userContentController;
    [content removeAllContentRuleLists];
    for (WKContentRuleList *list in lists) {
        [content addContentRuleList:list];
    }
    self.applied_rules = lists;
}

/*
 * adblock_changed: — the blocker changed: when its rule lists did (not
 * just a status line), re-apply for the current page (in force from its
 * next request), revalidate the shield and the site's menu item, and
 * reload when reload_when_blocker_ready waits and nothing still compiles.
 *
 * Inputs:
 *   note — browser_adblock_changed
 */
- (void)
adblock_changed:(NSNotification *)note
{
    if (![note.userInfo[browser_adblock_rules_key] boolValue]) {
        return;
    }
    [self apply_adblock_for_host:self.current_host];
    [self.window.toolbar validateVisibleItems];
    if (self.reload_on_blocker && !self.context.adblock.busy) {
        self.reload_on_blocker = NO;
        [self.web_view reload];
    }
}

/*
 * reload_when_blocker_ready — see browser_window.h.
 */
- (void)
reload_when_blocker_ready
{
    self.reload_on_blocker = YES;
}

/*
 * page_report_changed: — the page's report moved: the shield's count and
 * badge follow.
 *
 * Inputs:
 *   note — browser_page_report_changed (unused)
 */
- (void)
page_report_changed:(NSNotification *)note
{
    [self.window.toolbar validateVisibleItems];
}

/*
 * popover_will_close: — one of the tab's popovers is closing: when a
 * mouse-down outside it closed it (a transient popover does), remember
 * which click, so the toolbar button that click lands on does not open
 * it again on the mouse-up (toggle_popover_closed).
 *
 * Inputs:
 *   note — NSPopoverWillCloseNotification, its object the popover
 */
- (void)
popover_will_close:(NSNotification *)note
{
    if (note.object != self.blocker_popover && note.object != self.downloads_popover && note.object != self.automation_popover) {
        return;
    }
    NSEvent *event = NSApp.currentEvent;
    BOOL by_click  = event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown
                  || event.type == NSEventTypeOtherMouseDown;
    self.click_closed_popover = by_click ? note.object : nil;
    self.click_closed_event   = by_click ? event.eventNumber : 0;
}

/*
 * start_element_picker — see browser_window.h.  The window takes the keys
 * so Esc reaches the page.
 */
- (void)
start_element_picker
{
    if (self.current_host.length == 0) {
        return;
    }
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.web_view];
    NSString *script = [NSString stringWithFormat:picker_script_format, browser_look_picker_border];
    [self.web_view evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
    [self show_status:@"Click the element to hide on this site; Esc to stop."];
}

/*
 * picker_message: — see the class extension.
 */
- (void)
picker_message:(NSDictionary *)body
{
    NSString *selector = [body[@"selector"] isKindOfClass:NSString.class] ? body[@"selector"] : nil;
    if (selector.length == 0 || self.current_host.length == 0) {
        [self show_status:@""];
        return;
    }
    [self.context.adblock hide_selector:selector on_site:self.current_host];
    [self show_status:[NSString stringWithFormat:@"Hidden on %@: %@. The shield's Restore Hidden shows it again.", self.current_host, selector]];
}

/*
 * plugins_changed: — the plugin set changed: the user scripts are rebuilt
 * for the next page load.
 *
 * Inputs:
 *   note — browser_plugins_changed
 */
- (void)
plugins_changed:(NSNotification *)note
{
    [self install_user_scripts:self.web_view.configuration.userContentController];
}

/*
 * user_agent — the User-Agent string Settings asks for (user_agent.h), or
 * nil for WebKit's own.
 *
 * Output:
 *   the string, or nil.
 */
- (NSString *)
user_agent
{
    char *id     = browser_store_setting(self.context.store, BROWSER_SETTING_USER_AGENT, BROWSER_USER_AGENT_DEFAULT);
    char *custom = browser_store_setting(self.context.store, BROWSER_SETTING_USER_AGENT_CUSTOM, "");
    char        built[BROWSER_USER_AGENT_MAX];
    const char *string = browser_user_agent_string(id, custom, self.context.safari_version.UTF8String, built, sizeof built);
    NSString *agent = string != NULL ? @(string) : nil;
    free(id);
    free(custom);
    return agent;
}

/*
 * store_changed: — bookmarks or settings changed, here or elsewhere: the
 * star may be wrong (the bookmarks bar rereads on the same notice), the
 * bar's, the title's, the user agent's, the Loading section's, automation's,
 * Vault's and the toolbar's settings may have moved.
 *
 * Inputs:
 *   note — browser_store_changed_note
 */
- (void)
store_changed:(NSNotification *)note
{
    [self refresh_bookmarked];
    self.bookmarks_accessory.hidden = !self.context.bookmarks_bar_shown;
    [self update_title];
    /* WebKit reports no custom agent as "", so a nil wanted and "" held
     * are the same thing. */
    NSString *agent   = [self user_agent];
    NSString *current = self.web_view.customUserAgent;
    if ((agent.length > 0 || current.length > 0) && ![agent isEqualToString:current]) {
        self.web_view.customUserAgent = agent;
    }
    apply_loading(self.web_view.configuration.preferences, self.context, self.is_private);
    if (!self.context.control.enabled) {
        self.automation_agent = nil;
    }
    if (self.context.control.enabled != self.automation_scripts) {
        /* Automation was switched: the next page has its scripts or not,
         * and a page already open gets them now. */
        [self install_user_scripts:self.web_view.configuration.userContentController];
        if (self.automation_scripts) {
            [browser_control inject_into:self.web_view];
        }
    }
    if (self.context.vault.enabled != self.vault_script) {
        /* Vault was switched: as above. */
        [self install_user_scripts:self.web_view.configuration.userContentController];
        [self.vault setting_changed];
    }
    if ([self connects_early] != self.connect_script_on) {
        [self install_user_scripts:self.web_view.configuration.userContentController];   /* from the next page */
    }
    [self apply_toolbar];
    [self.window.toolbar validateVisibleItems];
}

/*
 * favicon_changed: — a site's icon arrived: the tab shows it if it is
 * this page's.
 *
 * Inputs:
 *   note — browser_favicon_changed
 */
- (void)
favicon_changed:(NSNotification *)note
{
    [self update_favicon];
}

/*
 * update_favicon — the site's icon in the tab, beside the title, or none.
 */
- (void)
update_favicon
{
    NSImage *icon = [self.context.favicons icon_for_url:self.current_url];
    self.tab_icon.image = icon;
    self.window.tab.accessoryView = icon != nil ? self.tab_icon : nil;
}

/*
 * when_closed — run a block once when a panel closes, however it
 * closes, then stop watching.
 *
 * Inputs:
 *   window — the panel's window
 *   block  — what to do
 */
static void
when_closed(NSWindow *window, void (^block)(void))
{
    __block id token = nil;
    token = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:window
                                                             queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        [NSNotificationCenter.defaultCenter removeObserver:token];
        block();
    }];
}

/* ── Navigation delegate ────────────────────────────────────────────────── */

/*
 * user_initiated — was a navigation started by the user's click or key,
 * even through the page's script?  WebKit's private _isUserInitiated
 * (WKNavigationActionPrivate.h), asked only where it answers.
 *
 * Inputs:
 *   action — the navigation
 *
 * Output:
 *   YES when WebKit says so; NO otherwise, or where it cannot say.
 */
static BOOL
user_initiated(WKNavigationAction *action)
{
    SEL ask = NSSelectorFromString(@"_isUserInitiated");
    return [action respondsToSelector:ask] && [[action valueForKey:@"_isUserInitiated"] boolValue];
}

/*
 * ask_to_open:from: — a page asked, without a click, to open an address
 * another app handles (zoommtg:, msteams:, mailto:): ask the user, naming
 * the app and the page, as Safari does.  An address no app handles is
 * dropped, and so is a request while the question is already up (a page
 * retrying in a loop asks once).
 *
 * Inputs:
 *   url  — the address
 *   host — the asking page's host, or nil
 */
- (void)
ask_to_open:(NSURL *)url from:(NSString *)host
{
    NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:url];
    if (app == nil || self.asking_open) {
        return;
    }
    NSString *name = [NSFileManager.defaultManager displayNameAtPath:app.path].stringByDeletingPathExtension;
    NSString *who  = host.length > 0 ? host : @"This page";
    self.asking_open = YES;
    __weak browser_window *weak = self;
    [SharedToolPanel show_message:[NSString stringWithFormat:@"Open %@?", name]
                          message:[NSString stringWithFormat:@"%@ wants to open %@.", who, name]
                           symbol:@"arrow.up.forward.app"
                          buttons:@[@"Open", @"Cancel"]
                      destructive:-1
                             over:self.window
                          handler:^(NSInteger index) {
        weak.asking_open = NO;
        if (index == 0) {
            [NSWorkspace.sharedWorkspace openURL:url];
        }
    }];
}

/*
 * host_of — the host of a URL, as the per-site settings are keyed.
 *
 * Inputs:
 *   url — the URL, may be nil
 *
 * Output:
 *   the host, or nil when there is none (about:blank, file:).
 */
static NSString *
host_of(NSURL *url)
{
    char *host = url != nil ? browser_url_host(url.absoluteString.UTF8String) : NULL;
    NSString *text = host != NULL ? browser_string(host) : nil;
    free(host);
    return text;
}

/*
 * webView:decidePolicyForNavigationAction:decisionHandler: — before a load:
 * a ⌘-click or a link to a new window opens a tab; a scheme the web view
 * cannot show (mailto:, tel:, an app's) goes to the system, after a
 * question when the page asked without a click (ask_to_open:from:); the native
 * plugins may block or redirect; a page with ads sending the tab to another
 * site by itself is asked about (is_unasked_redirect:); a main-frame load
 * gets the blocker's rules for its host first.
 *
 * Inputs:
 *   view    — the web view (unused)
 *   action  — the navigation
 *   decide  — called with the policy
 */
- (void)
webView:(WKWebView *)view decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide
{
    NSURL *url = action.request.URL;
    BOOL main_frame = action.targetFrame == nil || action.targetFrame.isMainFrame;
    BOOL this_page  = action.targetFrame.isMainFrame;       /* not a window about to open */

    BOOL with_cmd   = (action.modifierFlags & NSEventModifierFlagCommand) != 0;
    BOOL with_shift = (action.modifierFlags & NSEventModifierFlagShift) != 0;
    if (action.navigationType == WKNavigationTypeLinkActivated && (with_cmd || action.targetFrame == nil)) {
        /* ⌘-click opens behind (⌘⇧-click in front); a link to a new window
         * opens in front. */
        [self open_tab_with_url:url in_front:!with_cmd || with_shift];
        decide(WKNavigationActionPolicyCancel);
        return;
    }
    NSString *scheme = url.scheme.lowercaseString;
    if (!(scheme == nil || [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]
          || [scheme isEqualToString:@"file"] || [scheme isEqualToString:@"about"]
          || [scheme isEqualToString:@"data"] || [scheme isEqualToString:@"blob"]
          || [scheme isEqualToString:@"javascript"])) {
        /* A link the user followed, or a script run by their click (a
         * meeting page's Launch button), opens the other app at once; a
         * page asking on its own (a meeting page on load) asks first. */
        if (action.navigationType == WKNavigationTypeLinkActivated || user_initiated(action)) {
            [NSWorkspace.sharedWorkspace openURL:url];
        } else {
            [self ask_to_open:url from:action.sourceFrame.request.URL.host];
        }
        decide(WKNavigationActionPolicyCancel);
        return;
    }
    NSString *redirect = nil;
    int verdict = [self.context.plugins navigate:url.absoluteString main_frame:main_frame redirect:&redirect];
    if (verdict == BROWSER_PLUGIN_BLOCK) {
        [self show_status:[NSString stringWithFormat:@"Blocked by a plugin: %@", url.absoluteString]];
        decide(WKNavigationActionPolicyCancel);
        return;
    }
    if (verdict == BROWSER_PLUGIN_REDIRECT && redirect != nil) {
        decide(WKNavigationActionPolicyCancel);
        if (main_frame) {
            [self load_url:[NSURL URLWithString:redirect]];
        }
        return;
    }
    void (^proceed)(void) = ^{
        if (this_page) {
            /* The rules must be in place before the load; the page shown is
             * still the old one until didCommitNavigation:. */
            self.coming_host = host_of(url);
            [self apply_adblock_for_host:self.coming_host];
            BOOL may_stay = action.shouldPerformDownload
                            || (url.fragment != nil && [self.coming_host isEqualToString:self.current_host]);
            if (self.redirect_refused && !may_stay) {
                /* WebKit drops a load when the page shown tries to leave
                 * again, so one that keeps trying would hold the user: its
                 * timers stop.  A download or a #fragment stays on the page. */
                [self.web_view evaluateJavaScript:stop_timers_js inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                                completionHandler:nil];
            }
        }
        decide(action.shouldPerformDownload ? WKNavigationActionPolicyDownload : WKNavigationActionPolicyAllow);
    };
    if (![self is_unasked_redirect:action]) {
        proceed();
        return;
    }
    [self ask_redirect:host_of(url) decide:^(BOOL allow) {
        if (allow) {
            proceed();
        } else {
            decide(WKNavigationActionPolicyCancel);
        }
    }];
}

/*
 * is_unasked_redirect: — is a page with ads sending the tab to another site
 * by itself?  Advertising code written into a page does, and no rule list
 * can stop it.  Only a page the blocker stopped something on is suspected,
 * so a link shortener or a plain sign-in page passes; so do a server's
 * redirect, a submitted form, Browser's own loads, and whatever the user's
 * click or key began.
 *
 * Inputs:
 *   action — the navigation
 *
 * Output:
 *   YES when the user is to be asked (ask_redirect:decide:).
 */
- (BOOL)
is_unasked_redirect:(WKNavigationAction *)action
{
    NSString *to = host_of(action.request.URL);
    if (!action.targetFrame.isMainFrame || action.navigationType != WKNavigationTypeOther
        || self.page_report.blocked == 0 || self.current_host.length == 0 || to.length == 0) {
        return NO;
    }
    /* Private (WKNavigationActionPrivate.h); without them nobody can tell,
     * and nothing is asked. */
    for (NSString *key in @[@"_isUserInitiated", @"_isRedirect", @"_mainFrameNavigation"]) {
        if (![action respondsToSelector:NSSelectorFromString(key)]) {
            return NO;
        }
    }
    /* A load Browser began (an address typed, a bookmark) is the pending one
     * already; one the page began is not pending until it starts. */
    WKNavigation *navigation = [action valueForKey:@"_mainFrameNavigation"];
    if (navigation == nil || navigation == self.pending_navigation
        || [[action valueForKey:@"_isUserInitiated"] boolValue] || [[action valueForKey:@"_isRedirect"] boolValue]) {
        return NO;
    }
    return !browser_vault_same_site(self.current_host, to) && self.context.redirect_guard;
}

/*
 * ask_redirect:decide: — may this page send the tab to another site?  The
 * answer remembered for the page's site, else a question.  A page kept is
 * not asked about again, however often it tries.
 *
 * Inputs:
 *   to     — the other site's host
 *   decide — called once with YES to go there, NO to stay
 */
- (void)
ask_redirect:(NSString *)to decide:(void (^)(BOOL allow))decide
{
    NSString *host   = self.current_host;
    NSNumber *answer = self.context.redirect_sites[host];
    if (answer.boolValue) {
        decide(YES);
        return;
    }
    if (self.redirect_waiting != nil && [self.dialog[@"to"] isEqualToString:to]) {
        /* A page that tries again while the question is up: WebKit has
         * dropped the older try, so the answer goes to this one. */
        self.redirect_waiting(NO);
        self.redirect_waiting = decide;
        return;
    }
    if (answer != nil || self.redirect_refused || self.dialog != nil) {
        self.redirect_refused = self.redirect_refused || answer != nil;
        [self show_status:[NSString stringWithFormat:@"Kept this page from sending you to %@", to]];
        decide(NO);
        return;
    }
    NSString *message = @"You did not click anything. Pages with ads do this to show you an advertisement, "
                        @"but a sign-in or a payment can work this way too.";
    self.redirect_waiting = decide;
    /* self is held until the answer: WebKit's handler must be called. */
    [self ask_site:host dialog:@{ @"kind": @"redirect", @"message": message, @"host": host, @"to": to }
          headline:[NSString stringWithFormat:@"%@ wants to send you to %@", host, to]
            symbol:@"arrow.uturn.right" buttons:@[[NSString stringWithFormat:@"Go to %@", to], @"Stay Here"] remember:NO
            answer:^(BOOL allow, BOOL keep) {
        void (^waiting)(BOOL) = self.redirect_waiting;
        self.redirect_waiting = nil;
        self.redirect_refused = !allow && [self.current_host isEqualToString:host];     /* the user may have moved on */
        if (keep) {
            NSMutableDictionary<NSString *, NSNumber *> *sites = [self.context.redirect_sites mutableCopy];
            sites[host] = @(allow);
            self.context.redirect_sites = sites;
        }
        waiting(allow);
    }];
}

/*
 * webView:decidePolicyForNavigationResponse:decisionHandler: — a response
 * the web view cannot show (an attachment, a binary) is downloaded.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   response — the response
 *   decide   — called with the policy
 */
- (void)
webView:(WKWebView *)view decidePolicyForNavigationResponse:(WKNavigationResponse *)response
    decisionHandler:(void (^)(WKNavigationResponsePolicy))decide
{
    BOOL attachment = NO;
    if ([response.response isKindOfClass:NSHTTPURLResponse.class]) {
        NSString *disposition = ((NSHTTPURLResponse *)response.response).allHeaderFields[@"Content-Disposition"];
        attachment = [disposition.lowercaseString hasPrefix:@"attachment"];
    }
    decide(response.canShowMIMEType && !attachment ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyDownload);
}

/*
 * webView:didStartProvisionalNavigation: — a page is on its way: the
 * status bar says so.
 *
 * Inputs:
 *   view       — the web view (unused)
 *   navigation — unused
 */
- (void)
webView:(WKWebView *)view didStartProvisionalNavigation:(WKNavigation *)navigation
{
    if (self.pending_navigation == nil) {
        self.pending_navigation = navigation;       /* a link, a reload, back: WebKit's own start */
    }
    [self show_status:@""];
    shared_ui_status_show(self.status_label, [NSString stringWithFormat:@"Loading %@…", view.URL.host ?: @""], NO);
}

/*
 * webView:didCommitNavigation: — the new page has started arriving: it
 * has its process, so a spare is started for the next (prewarm_web_process),
 * its site is the current one and its zoom applies, reader mode, which belonged to the old page, is
 * over, and so are its console and its report.
 *
 * Inputs:
 *   view       — the web view (unused)
 *   navigation — unused
 */
- (void)
webView:(WKWebView *)view didCommitNavigation:(WKNavigation *)navigation
{
    prewarm_web_process(view);
    [self.vault cancel];
    self.current_host = host_of(view.URL);
    [self apply_adblock_for_host:self.current_host];
    [self apply_site_zoom];
    self.reader_on = NO;
    [self clear_console];
    [self.page_report reset];
    self.redirect_refused = NO;
}

/*
 * _webView:contentRuleListWithIdentifier:performedAction:forURL: — WebKit
 * tells a navigation delegate that implements this what a content rule
 * list did to a load.  The method is WebKit's private delegate protocol's
 * (WKNavigationDelegatePrivate.h, where the action is a
 * _WKContentRuleListAction), the one way the app learns of a block, since
 * the rules run in WebKit's processes; the header is not public, so the
 * action's blockedLoad is read by key.  A blocked load goes to the page's
 * report, for the shield's popover.
 *
 * Inputs:
 *   view   — the web view (unused)
 *   ident  — the rule list ("merged.net", "merged.cos" or the user's; unused)
 *   action — what was done: blockedLoad, blockedCookies, madeHTTPS, ...
 *   url    — the load's address
 */
- (void)
_webView:(WKWebView *)view contentRuleListWithIdentifier:(NSString *)ident performedAction:(id)action forURL:(NSURL *)url
{
    if ([[action valueForKey:@"blockedLoad"] boolValue]) {
        [self.page_report add_blocked:url];
    }
}

/*
 * webView:didFinishNavigation: — the page loaded: record the visit (not
 * in a private tab), tell the plugins and whoever waits (when_loaded:),
 * clear the status.  The error page (show_load_error:) finishing is not a
 * visit: it carries the failing address and would put it in history under
 * "Cannot open the page".
 *
 * Inputs:
 *   view       — the web view
 *   navigation — the load that finished
 */
- (void)
webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation
{
    if (navigation != nil && navigation == self.error_navigation) {
        self.error_navigation = nil;
        [self finish_load:NO];
        return;
    }
    NSString *url = self.current_url;
    if (url.length > 0 && !self.is_private && ![url hasPrefix:@"file:"] && ![url hasPrefix:@"data:"]) {
        browser_store_history_record(self.context.store, url.UTF8String, view.title.UTF8String ?: "", time(NULL), NULL);
    }
    [self.context.plugins page_loaded:url title:view.title];
    [self.context.favicons fetch_for_web_view:view persist:!self.is_private];
    [self update_favicon];
    shared_ui_status_show(self.status_label, self.status_message ?: @"", NO);
    [self finish_load:YES];
}

/*
 * when_loaded: — see browser_window.h.
 */
- (void)
when_loaded:(void (^)(BOOL ok))block
{
    if (!self.load_pending) {
        block(YES);
        return;
    }
    [self.load_waiters addObject:[block copy]];
}

/*
 * load_pending — see browser_window.h.
 */
- (BOOL)
load_pending
{
    return self.pending_navigation != nil || self.web_view.loading;
}

/*
 * finish_load: — a load ended: the blocks waiting for it run.
 *
 * Inputs:
 *   ok — YES for a page, NO for the error page or a closing tab
 */
- (void)
finish_load:(BOOL)ok
{
    self.pending_navigation = nil;
    NSArray<void (^)(BOOL)> *waiting = [self.load_waiters copy];
    [self.load_waiters removeAllObjects];
    for (void (^block)(BOOL) in waiting) {
        block(ok);
    }
}

/*
 * console_message: — see the class extension.
 */
- (void)
console_message:(NSDictionary *)body
{
    if (self.console_log.count >= (NSUInteger)browser_look_console_keep) {
        [self.console_log removeObjectAtIndex:0];
    }
    [self.console_log addObject:@{
        @"level":  [body[@"level"] isKindOfClass:NSString.class] ? body[@"level"] : @"log",
        @"text":   [body[@"text"] isKindOfClass:NSString.class] ? body[@"text"] : @"",
        @"source": [body[@"source"] isKindOfClass:NSString.class] ? body[@"source"] : @"",
        @"line":   [body[@"line"] isKindOfClass:NSNumber.class] ? body[@"line"] : @0,
        @"time":   @(time(NULL)),
    }];
}

/*
 * console_entries — see browser_window.h.
 */
- (NSArray<NSDictionary<NSString *, id> *> *)
console_entries
{
    return [self.console_log copy];
}

/*
 * clear_console — see browser_window.h.
 */
- (void)
clear_console
{
    [self.console_log removeAllObjects];
}

/*
 * webView:didFailProvisionalNavigation:withError: — the page could not be
 * reached: a page saying why, at the failing address.
 *
 * Inputs:
 *   view       — the web view
 *   navigation — the load
 *   error      — why
 */
- (void)
webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self load_failed:navigation error:error];
}

/*
 * webView:didFailNavigation:withError: — a committed load failed.
 *
 * Inputs:
 *   view       — the web view
 *   navigation — the load
 *   error      — why
 */
- (void)
webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self load_failed:navigation error:error];
}

/*
 * nothing_at_https — did a load fail because no HTTPS server answered?  A
 * server with a bad certificate did answer, and is not one to go around.
 *
 * Inputs:
 *   error — why the load failed
 *
 * Output:
 *   YES when plain HTTP is worth a try.
 */
static BOOL
nothing_at_https(NSError *error)
{
    return [error.domain isEqualToString:NSURLErrorDomain]
           && (error.code == NSURLErrorCannotConnectToHost || error.code == NSURLErrorSecureConnectionFailed
               || error.code == NSURLErrorTimedOut || error.code == NSURLErrorNetworkConnectionLost);
}

/*
 * load_failed:error: — a load ended in an error.  A cancelled one (the
 * user typed another address, a download or a plugin's redirect took
 * over, a policy changed) shows nothing: when it was the pending load,
 * whoever waits is told; a load that replaced it is pending in its place.
 * A guessed https:// address nothing answers at is tried with http://.
 * Any other error gets the error page.
 *
 * Inputs:
 *   navigation — the load
 *   error      — why
 */
- (void)
load_failed:(WKNavigation *)navigation error:(NSError *)error
{
    BOOL cancelled = [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled;
    BOOL policy    = [error.domain isEqualToString:@"WebKitErrorDomain"] && (error.code == 102 || error.code == 204);
    NSURL *failing = error.userInfo[NSURLErrorFailingURLErrorKey];
    if (cancelled || policy) {
        /* The old page stays: it gets its rules back, unless another load
         * has put its own in place. */
        if ([host_of(failing) isEqualToString:self.coming_host]) {
            [self apply_adblock_for_host:self.current_host];
        }
        if (navigation != nil && navigation == self.pending_navigation) {
            [self finish_load:NO];
        }
        return;
    }
    NSURL *guessed = navigation == self.pending_navigation ? self.guessed_url : nil;
    if (guessed != nil && nothing_at_https(error) && [failing.host isEqualToString:guessed.host]) {
        NSURLComponents *plain = [NSURLComponents componentsWithURL:guessed resolvingAgainstBaseURL:NO];
        plain.scheme = @"http";
        [self load_url:plain.URL];
        return;
    }
    [self show_load_error:error];
}

/*
 * show_load_error: — the error page, which becomes the pending load.
 *
 * Inputs:
 *   error — the failure
 */
- (void)
show_load_error:(NSError *)error
{
    NSURL *failing = error.userInfo[NSURLErrorFailingURLErrorKey] ?: self.web_view.URL;
    NSString *page = [NSString stringWithFormat:
        @"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Cannot open the page</title>"
        @"<style>body{font:-apple-system-body;font-family:-apple-system,sans-serif;margin:15vh auto;max-width:36em;"
        @"padding:0 2em;color:CanvasText;background:Canvas;color-scheme:light dark}h1{font-size:1.4em}"
        @"p{color:GrayText}code{word-break:break-all}</style></head><body>"
        @"<h1>%@ cannot open the page</h1><p><code>%@</code></p><p>%@</p></body></html>",
        @BROWSER_APP_NAME, browser_html_escape(failing.absoluteString ?: @""), browser_html_escape(error.localizedDescription)];
    self.error_navigation   = [self.web_view loadHTMLString:page baseURL:failing];
    self.pending_navigation = self.error_navigation;
    shared_ui_status_show(self.status_label, error.localizedDescription, NO);
}

/*
 * webView:didReceiveAuthenticationChallenge:completionHandler: — a site
 * asks for a name and password (HTTP authentication): a tool panel asks
 * the user.  Server-trust challenges are left to the system's judgement.
 *
 * Inputs:
 *   view      — the web view (unused)
 *   challenge — the challenge
 *   complete  — called with the disposition and credential
 */
- (void)
webView:(WKWebView *)view didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))complete
{
    NSString *method = challenge.protectionSpace.authenticationMethod;
    if (!([method isEqualToString:NSURLAuthenticationMethodHTTPBasic] || [method isEqualToString:NSURLAuthenticationMethodHTTPDigest]
          || [method isEqualToString:NSURLAuthenticationMethodDefault] || [method isEqualToString:NSURLAuthenticationMethodNTLM])
        || challenge.previousFailureCount > 2) {
        complete(NSURLSessionAuthChallengePerformDefaultHandling, nil);
        return;
    }
    NSTextField       *user     = browser_text_field(@"", @"Name", browser_look_settings_field_w);
    NSSecureTextField *password = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    password.placeholderString = @"Password";
    password.font              = [NSFont systemFontOfSize:shared_look_ui_font];
    password.controlSize       = NSControlSizeSmall;
    password.translatesAutoresizingMaskIntoConstraints = NO;
    [password.widthAnchor constraintEqualToConstant:browser_look_settings_field_w].active = YES;
    NSStackView *content = shared_ui_vstack(@[user, password], shared_look_settings_row_gap);

    NSString *host  = challenge.protectionSpace.host ?: @"";
    NSString *realm = challenge.protectionSpace.realm ?: @"";
    NSString *subtitle = [NSString stringWithFormat:@"%@ asks for a name and password%@.", host,
                          realm.length > 0 ? [NSString stringWithFormat:@" (“%@”)", realm] : @""];
    [self show_dialog:@{ @"kind": @"auth", @"message": subtitle, @"host": host, @"realm": realm }
             headline:@"Sign In" subtitle:subtitle symbol:@"person.badge.key" content:content
              buttons:@[@"Sign In", @"Cancel"] focus:user
              collect:^NSDictionary<NSString *, id> *{ return @{ @"user": user.stringValue, @"password": password.stringValue }; }
               answer:^(NSDictionary<NSString *, id> *answer) {
        if (![answer[@"accept"] boolValue]) {
            complete(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
            return;
        }
        NSString *name = [answer[@"user"] isKindOfClass:NSString.class] ? answer[@"user"] : @"";
        NSString *word = [answer[@"password"] isKindOfClass:NSString.class] ? answer[@"password"] : @"";
        complete(NSURLSessionAuthChallengeUseCredential,
                 [NSURLCredential credentialWithUser:name password:word persistence:NSURLCredentialPersistenceForSession]);
    }];
}

/*
 * webViewWebContentProcessDidTerminate: — WebKit's content process died
 * (out of memory, a crash): reload the page once; when the process dies
 * again soon after, before or after the page has loaded, the error page
 * shows instead of a reload loop.
 *
 * Inputs:
 *   view — the web view
 */
- (void)
webViewWebContentProcessDidTerminate:(WKWebView *)view
{
    CFAbsoluteTime now   = CFAbsoluteTimeGetCurrent();
    BOOL           again = self.last_death != 0 && now - self.last_death < browser_look_crash_loop_s;
    self.last_death = now;
    if (again) {
        [self show_load_error:[NSError errorWithDomain:@BROWSER_BUNDLE_ID code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"The page stopped responding twice and was not reloaded again.",
            NSURLErrorFailingURLErrorKey: view.URL ?: [NSURL URLWithString:@"about:blank"] }]];
        return;
    }
    [self show_status:@"The page stopped responding and was reloaded"];
    [view reload];
}

/* ── Downloads ──────────────────────────────────────────────────────────── */

/*
 * webView:navigationResponse:didBecomeDownload: — a response became a
 * download: this window follows it.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   response — unused
 *   download — the download
 */
- (void)
webView:(WKWebView *)view navigationResponse:(WKNavigationResponse *)response didBecomeDownload:(WKDownload *)download
{
    [self track_download:download];
}

/*
 * webView:navigationAction:didBecomeDownload: — a link with the download
 * attribute became a download.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   action   — unused
 *   download — the download
 */
- (void)
webView:(WKWebView *)view navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)download
{
    [self track_download:download];
}

/*
 * _webView:contextMenuDidCreateDownload: — the context menu's Download
 * Image or Download Linked File started a download.  WebKit reports these
 * only through its private delegate protocol (WKNavigationDelegatePrivate.h);
 * the public didBecomeDownload: callbacks never see them, and a download
 * no delegate takes is dropped without a destination.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   download — the download
 */
- (void)
_webView:(WKWebView *)view contextMenuDidCreateDownload:(WKDownload *)download
{
    [self track_download:download];
}

/*
 * track_download: — follow a download to the end.
 *
 * Inputs:
 *   download — the download
 */
- (void)
track_download:(WKDownload *)download
{
    download.delegate = self;
    [self.downloads setObject:NSNull.null forKey:download];
    [self show_status:@"Downloading…"];
}

/*
 * download:decideDestinationUsingResponse:suggestedFilename:completionHandler:
 * — where a download goes: the Downloads folder, under a name not yet taken.
 *
 * Inputs:
 *   download — the download
 *   response — unused
 *   filename — the server's name for it
 *   complete — called with the file URL
 */
- (void)
download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response
    suggestedFilename:(NSString *)filename completionHandler:(void (^)(NSURL *))complete
{
    NSURL *folder = browser_downloads_folder();
    NSString *name = filename.length > 0 ? filename.lastPathComponent : @"download";
    NSURL *target = [folder URLByAppendingPathComponent:name];
    for (NSUInteger n = 2; [NSFileManager.defaultManager fileExistsAtPath:target.path]; n++) {
        NSString *numbered = [NSString stringWithFormat:@"%@ %lu%@", name.stringByDeletingPathExtension, (unsigned long)n,
                              name.pathExtension.length > 0 ? [@"." stringByAppendingString:name.pathExtension] : @""];
        target = [folder URLByAppendingPathComponent:numbered];
    }
    [self.downloads setObject:target forKey:download];
    [self show_status:[NSString stringWithFormat:@"Downloading %@…", target.lastPathComponent]];
    complete(target);
}

/*
 * revalidate_all_toolbars — every window's toolbar validates again, so a
 * count kept in the shared context (the Downloads button's badge) shows
 * at once in all of them.
 */
static void
revalidate_all_toolbars(void)
{
    for (browser_window *window in [browser_window all_windows]) {
        [window.window.toolbar validateVisibleItems];
    }
}

/*
 * downloadDidFinish: — a download landed: record it for the Downloads
 * button (downloads.h), count it on that button's badge and say so.  A
 * private tab's is only said.
 *
 * Inputs:
 *   download — the download
 */
- (void)
downloadDidFinish:(WKDownload *)download
{
    id target = [self.downloads objectForKey:download];
    [self.downloads removeObjectForKey:download];
    if (![target isKindOfClass:NSURL.class]) {
        return;
    }
    NSString *name = ((NSURL *)target).lastPathComponent;
    if (self.is_private) {
        [self show_status:[@"Downloaded " stringByAppendingString:name]];
        return;
    }
    char *err = NULL;
    if (browser_downloads_record(((NSURL *)target).fileSystemRepresentation, (int64_t)time(NULL), &err) != 0) {
        [self show_status:[NSString stringWithFormat:@"Downloaded %@ (not listed under Downloads: %@)", name, browser_string(err)]];
        free(err);
        return;
    }
    self.context.unseen_downloads++;
    revalidate_all_toolbars();
    [self show_status:[NSString stringWithFormat:@"Downloaded %@ — see ⋯ ▸ Show Downloads", name]];
}

/*
 * download:didFailWithError:resumeData: — a download failed.
 *
 * Inputs:
 *   download — the download
 *   error    — why
 *   data     — resume data (unused: a retry is a new click)
 */
- (void)
download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)data
{
    [self.downloads removeObjectForKey:download];
    [self show_status:[NSString stringWithFormat:@"Download failed: %@", error.localizedDescription]];
}

/* ── UI delegate ────────────────────────────────────────────────────────── */

/*
 * webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:
 * — a page (or a link with target) wants a new window: a new tab in front,
 * built on the configuration WebKit hands over; from the context menu,
 * Open Link in New Tab opens it behind (as a ⌘-click does) and Open Link /
 * Image / Frame / Video in New Window in a window of its own
 * (browser_web_view); all count as a click.
 * A pop-up no click asked for opens
 * only where the site may open pop-ups (BROWSER_PERMISSION_POPUPS); else
 * the status bar says it was blocked.  Whether a click asked is WebKit's
 * private _isUserInitiated (WKNavigationActionPrivate.h), read by key; a
 * WebKit without it counts every window as asked for.
 *
 * Inputs:
 *   view     — the page's web view (a browser_web_view: its link_open)
 *   config   — the configuration the new view must use
 *   action   — the navigation to perform in it
 *   features — unused
 *
 * Output:
 *   the new tab's web view, or nil for a blocked pop-up.
 */
- (WKWebView *)
webView:(WKWebView *)view createWebViewWithConfiguration:(WKWebViewConfiguration *)config
    forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features
{
    browser_link_open link_open = ((browser_web_view *)view).link_open;
    ((browser_web_view *)view).link_open = browser_link_open_default;
    /* WebKit does not count a context-menu choice as a click, but the
     * context menu's items are one: link_open is set only by them. */
    BOOL clicked = link_open != browser_link_open_default
                   || ![action respondsToSelector:NSSelectorFromString(@"_isUserInitiated")]
                   || [[action valueForKey:@"_isUserInitiated"] boolValue];
    NSString *host = action.sourceFrame.securityOrigin.host.lowercaseString ?: @"";
    if (!clicked && browser_store_permission(self.context.store, host.UTF8String, BROWSER_PERMISSION_POPUPS) != SHARED_DB_SITE_ALLOW) {
        [self show_status:[NSString stringWithFormat:@"Blocked a pop-up window from %@ — allow it in Settings ▸ Websites",
                           host.length > 0 ? host : @"the page"]];
        return nil;
    }
    browser_window *tab = [[browser_window alloc] init_with_context:self.context private:self.is_private
                                                         data_store:self.data_store configuration:config];
    if (link_open == browser_link_open_window) {
        [tab show_on_its_own];
    } else {
        [self.window addTabbedWindow:tab.window ordered:NSWindowAbove];
        if (link_open == browser_link_open_default) {
            [tab.window makeKeyAndOrderFront:nil];
        }
    }
    return tab.web_view;
}

/*
 * webViewDidClose: — a page closed its own window (window.close()).
 *
 * Inputs:
 *   view — the web view
 */
- (void)
webViewDidClose:(WKWebView *)view
{
    [self.window performClose:nil];
}

/*
 * show_dialog:headline:subtitle:symbol:content:buttons:focus:collect:answer:
 * — a dialog the page put up (alert, confirm, prompt, HTTP auth, camera,
 * microphone or screen access): a tool
 * panel over the window, and the record automation reads (pending_dialog)
 * and answers (answer_dialog:).  The answer reaches `answer` once, whether
 * the panel's button, its close box or automation gave it.
 *
 * Inputs:
 *   dialog   — the record: kind, message, host and the rest
 *   headline — the panel's headline
 *   subtitle — under it, or @""
 *   symbol   — the panel's symbol
 *   content  — the panel's content view
 *   buttons  — the accepting button first, then Cancel if any
 *   focus    — the view to give the keyboard, or nil
 *   collect  — what the content's fields hold, keyed as answer_dialog:'s
 *              dictionary, or nil
 *   answer   — takes the answer: "accept" and what collect gave
 */
- (void)
show_dialog:(NSDictionary<NSString *, id> *)dialog headline:(NSString *)headline subtitle:(NSString *)subtitle
    symbol:(NSString *)symbol content:(NSView *)content buttons:(NSArray<NSString *> *)buttons focus:(NSView *)focus
    collect:(NSDictionary<NSString *, id> *(^)(void))collect answer:(void (^)(NSDictionary<NSString *, id> *answer))answer
{
    __block BOOL answered = NO;
    __weak browser_window *weak_self = self;
    void (^finish)(NSDictionary<NSString *, id> *) = ^(NSDictionary<NSString *, id> *result) {
        if (answered) {
            return;
        }
        answered = YES;
        weak_self.dialog        = nil;
        weak_self.dialog_finish = nil;
        answer(result);
    };
    SharedToolPanel *panel = [SharedToolPanel panel_with_title:@BROWSER_APP_NAME headline:headline subtitle:subtitle
                                                        symbol:symbol content:content buttons:buttons destructive:-1
                                                       handler:^NSString *(NSInteger index) {
        NSMutableDictionary<NSString *, id> *result = [(collect != nil ? collect() : @{}) mutableCopy];
        result[@"accept"] = @(index == 0);
        finish(result);
        return nil;
    }];
    when_closed(panel.window, ^{
        finish(@{ @"accept": @NO });
    });
    self.dialog        = dialog;
    self.dialog_finish = ^(NSDictionary<NSString *, id> *result) {
        finish(result);
        [panel.window close];
    };
    [panel show_over:self.window];
    if (focus != nil) {
        [panel.window makeFirstResponder:focus];
    }
}

/*
 * pending_dialog — see browser_window.h.
 */
- (NSDictionary<NSString *, id> *)
pending_dialog
{
    return self.dialog;
}

/*
 * answer_dialog: — see browser_window.h.
 */
- (BOOL)
answer_dialog:(NSDictionary<NSString *, id> *)answer
{
    if (self.dialog_finish == nil) {
        return NO;
    }
    self.dialog_finish(answer);
    return YES;
}

/*
 * webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:
 * — alert(): a tool panel.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   message  — the text
 *   frame    — whose page
 *   complete — called when dismissed
 */
- (void)
webView:(WKWebView *)view runJavaScriptAlertPanelWithMessage:(NSString *)message
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))complete
{
    NSString *host = frame.securityOrigin.host ?: @"";
    [self show_dialog:@{ @"kind": @"alert", @"message": message ?: @"", @"host": host }
             headline:[NSString stringWithFormat:@"%@ says", host.length > 0 ? host : @"The page"] subtitle:@""
               symbol:@"info.circle.fill" content:shared_ui_note(message ?: @"", browser_look_settings_field_w)
              buttons:@[@"OK"] focus:nil collect:nil answer:^(NSDictionary<NSString *, id> *answer) {
        complete();
    }];
}

/*
 * webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:
 * — confirm(): a tool panel with OK and Cancel.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   message  — the question
 *   frame    — whose page
 *   complete — called with the answer
 */
- (void)
webView:(WKWebView *)view runJavaScriptConfirmPanelWithMessage:(NSString *)message
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))complete
{
    NSString *host = frame.securityOrigin.host ?: @"";
    [self show_dialog:@{ @"kind": @"confirm", @"message": message ?: @"", @"host": host }
             headline:[NSString stringWithFormat:@"%@ asks", host.length > 0 ? host : @"The page"] subtitle:@""
               symbol:@"questionmark.circle" content:shared_ui_note(message ?: @"", browser_look_settings_field_w)
              buttons:@[@"OK", @"Cancel"] focus:nil collect:nil answer:^(NSDictionary<NSString *, id> *answer) {
        complete([answer[@"accept"] boolValue]);
    }];
}

/*
 * webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:
 * — prompt(): a tool panel with a field.
 *
 * Inputs:
 *   view     — the web view (unused)
 *   prompt   — the question
 *   text     — the default answer
 *   frame    — whose page
 *   complete — called with the answer, or nil for Cancel
 */
- (void)
webView:(WKWebView *)view runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt defaultText:(NSString *)text
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSString *))complete
{
    NSString    *host  = frame.securityOrigin.host ?: @"";
    NSTextField *field = browser_text_field(text ?: @"", nil, browser_look_settings_field_w);
    [self show_dialog:@{ @"kind": @"prompt", @"message": prompt ?: @"", @"default": text ?: @"", @"host": host }
             headline:[NSString stringWithFormat:@"%@ asks", host.length > 0 ? host : @"The page"] subtitle:prompt ?: @""
               symbol:@"text.cursor" content:field buttons:@[@"OK", @"Cancel"] focus:field
              collect:^NSDictionary<NSString *, id> *{ return @{ @"text": field.stringValue }; }
               answer:^(NSDictionary<NSString *, id> *answer) {
        complete([answer[@"accept"] boolValue] ? ([answer[@"text"] isKindOfClass:NSString.class] ? answer[@"text"] : @"") : nil);
    }];
}

/*
 * ask_site:dialog:headline:symbol:buttons:remember:answer: — a question
 * about what a site may do, with "Remember for <site>" under it (not in a
 * private window, nor for a page without a host).
 *
 * Inputs:
 *   host     — the site, lower case, may be empty
 *   dialog   — show_dialog:'s record; its message is the panel's text
 *   headline — the panel's headline
 *   symbol   — its symbol
 *   buttons  — the accepting button, then the refusing one
 *   remember — whether "Remember" starts ticked
 *   answer   — called once: accepted or not, and whether to remember it
 */
- (void)
ask_site:(NSString *)host dialog:(NSDictionary<NSString *, id> *)dialog headline:(NSString *)headline
    symbol:(NSString *)symbol buttons:(NSArray<NSString *> *)buttons remember:(BOOL)remember
    answer:(void (^)(BOOL accept, BOOL remember))answer
{
    BOOL      keep = !self.is_private && host.length > 0;
    NSButton *box  = [NSButton checkboxWithTitle:[NSString stringWithFormat:@"Remember for %@", host] target:nil action:nil];
    box.state = remember ? NSControlStateValueOn : NSControlStateValueOff;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *note = shared_ui_note(dialog[@"message"], browser_look_settings_field_w);
    [self show_dialog:dialog headline:headline subtitle:@"" symbol:symbol
              content:keep ? shared_ui_vstack(@[note, box], shared_look_settings_row_gap) : note buttons:buttons focus:nil
              collect:^NSDictionary<NSString *, id> *{ return @{ @"remember": @(box.state == NSControlStateValueOn) }; }
               answer:^(NSDictionary<NSString *, id> *given) {
        answer([given[@"accept"] boolValue], keep && [given[@"remember"] boolValue]);
    }];
}

/*
 * ask_permissions:host:what:symbol:decide: — may a site use something?
 * Its answers in the store first (its own, else the default for every
 * site): any deny refuses, all allow grants; otherwise a tool panel asks,
 * with "Remember for <site>" (not in a private window), which stores the
 * answer as the site's own for each permission asked.
 *
 * Inputs:
 *   asked  — the permissions (browser_permission values) the use needs
 *   host   — the site asking, lower case
 *   what   — the thing, as the panel names it ("camera and microphone")
 *   symbol — the panel's symbol
 *   decide — called once with YES to allow, NO to refuse
 */
- (void)
ask_permissions:(NSArray<NSNumber *> *)asked host:(NSString *)host what:(NSString *)what
    symbol:(NSString *)symbol decide:(void (^)(BOOL allow))decide
{
    BOOL all_allowed = YES;
    for (NSNumber *p in asked) {
        int value = browser_store_permission(self.context.store, host.UTF8String, (browser_permission)p.intValue);
        if (value == SHARED_DB_SITE_DENY) {
            decide(NO);
            return;
        }
        all_allowed = all_allowed && value == SHARED_DB_SITE_ALLOW;
    }
    if (all_allowed) {
        decide(YES);
        return;
    }
    NSString *site    = host.length > 0 ? host : @"the page";
    NSString *message = [NSString stringWithFormat:@"Allow %@ to use your %@?", site, what];
    browser_store *store = self.context.store;
    [self ask_site:host dialog:@{ @"kind": @"permission", @"message": message, @"host": host, @"device": what }
          headline:[NSString stringWithFormat:@"%@ wants your %@", host.length > 0 ? host : @"The page", what]
            symbol:symbol buttons:@[@"Allow", @"Don't Allow"] remember:YES
            answer:^(BOOL allow, BOOL keep) {
        if (keep) {
            for (NSNumber *p in asked) {
                browser_store_site_set_permission(store, host.UTF8String, (browser_permission)p.intValue,
                                                  allow ? SHARED_DB_SITE_ALLOW : SHARED_DB_SITE_DENY, NULL);
            }
            browser_store_touched();
        }
        decide(allow);
    }];
}

/*
 * webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:
 * — getUserMedia(): the camera, the microphone or both, as the site's
 * permissions say (ask_permissions:…).  macOS then asks once more, the
 * first time, whether Browser itself may.
 *
 * Inputs:
 *   view    — the web view (unused)
 *   origin  — the site asking
 *   frame   — unused
 *   type    — camera, microphone or both
 *   decide  — called with grant or deny
 */
- (void)
webView:(WKWebView *)view requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin
    initiatedByFrame:(WKFrameInfo *)frame type:(WKMediaCaptureType)type
    decisionHandler:(void (^)(WKPermissionDecision))decide
{
    NSArray<NSNumber *> *asked = type == WKMediaCaptureTypeCamera     ? @[@(BROWSER_PERMISSION_CAMERA)]
                               : type == WKMediaCaptureTypeMicrophone ? @[@(BROWSER_PERMISSION_MICROPHONE)]
                               : @[@(BROWSER_PERMISSION_CAMERA), @(BROWSER_PERMISSION_MICROPHONE)];
    NSString *what = type == WKMediaCaptureTypeCamera     ? @"camera"
                   : type == WKMediaCaptureTypeMicrophone ? @"microphone"
                   :                                        @"camera and microphone";
    [self ask_permissions:asked host:origin.host.lowercaseString ?: @"" what:what
                   symbol:type == WKMediaCaptureTypeMicrophone ? @"mic.fill" : @"video.fill"
                   decide:^(BOOL allow) {
        decide(allow ? WKPermissionDecisionGrant : WKPermissionDecisionDeny);
    }];
}

/* WebKit's answers to a screen-sharing request (WKUIDelegatePrivate.h's
 * WKDisplayCapturePermissionDecision): refuse, or let the user pick a
 * screen or a window in the system's picker.                               */
enum {
    display_capture_deny          = 0,
    display_capture_screen_prompt = 1,
};

/*
 * _webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:
 * — getDisplayMedia(): WebKit asks a UI delegate that implements this
 * method of its private protocol (WKUIDelegatePrivate.h; the header is
 * not public).  Allowed (ask_permissions:…), the system's picker lets the
 * user choose what to share.  macOS asks once, the first time, whether
 * Browser may record the screen.
 *
 * Inputs:
 *   view   — the web view (unused)
 *   origin — the site asking
 *   frame  — unused
 *   audio  — whether the page also wants the system's sound (unused)
 *   decide — called with display_capture_deny or _screen_prompt
 */
- (void)
_webView:(WKWebView *)view requestDisplayCapturePermissionForOrigin:(WKSecurityOrigin *)origin
    initiatedByFrame:(WKFrameInfo *)frame withSystemAudio:(BOOL)audio decisionHandler:(void (^)(NSInteger))decide
{
    [self ask_permissions:@[@(BROWSER_PERMISSION_SCREEN)] host:origin.host.lowercaseString ?: @"" what:@"screen"
                   symbol:@"rectangle.on.rectangle" decide:^(BOOL allow) {
        decide(allow ? display_capture_screen_prompt : display_capture_deny);
    }];
}

/*
 * webView:runOpenPanelWithParameters:initiatedByFrame:completionHandler: —
 * a file input: the system's open panel.
 *
 * Inputs:
 *   view       — the web view (unused)
 *   parameters — what the page allows
 *   frame      — unused
 *   complete   — called with the chosen files, or nil
 */
- (void)
webView:(WKWebView *)view runOpenPanelWithParameters:(WKOpenPanelParameters *)parameters
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSArray<NSURL *> *))complete
{
    shared_ui_pick_path(parameters.allowsDirectories ? SharedPickFolder : SharedPickOpenFile,
                        @"Choose a file for the page", @"Choose", nil, nil, nil, ^(NSString *path) {
        complete(path != nil ? @[[NSURL fileURLWithPath:path]] : nil);
    });
}

/* ── Window delegate ────────────────────────────────────────────────────── */

/*
 * windowDidEndLiveResize: — remember the size for the next window.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowDidEndLiveResize:(NSNotification *)note
{
    NSSize size = self.window.contentView.frame.size;
    char value[64];
    snprintf(value, sizeof value, "%d,%d", (int)size.width, (int)size.height);
    browser_store_set_setting(self.context.store, BROWSER_SETTING_WINDOW, value, NULL);
}

/*
 * windowDidBecomeKey: — the tab was selected: a restored tab loads now.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowDidBecomeKey:(NSNotification *)note
{
    [self show_deferred_entry];
}

/*
 * windowDidChangeOcclusionState: — the tab came on screen without becoming
 * key (selected while the app is in the background, by automation or a
 * tab closing): a restored tab loads now, as on windowDidBecomeKey:.  A
 * background tab is ordered out, so it never counts as visible.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowDidChangeOcclusionState:(NSNotification *)note
{
    if (self.window.occlusionState & NSWindowOcclusionStateVisible) {
        [self show_deferred_entry];
    }
}

/*
 * windowWillClose: — the tab is closing: stop observing, detach from the
 * web view and let go.
 *
 * Inputs:
 *   note — the notification (unused)
 */
- (void)
windowWillClose:(NSNotification *)note
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (self.observing) {
        for (size_t i = 0; i < OBSERVED_COUNT; i++) {
            [self.web_view removeObserver:self forKeyPath:observed_keys[i]];
        }
        self.observing = NO;
    }
    if (self.title_timer != nil) {
        [self write_title:nil];
    }
    [self finish_load:NO];
    [self.vault cancel];
    [self.web_view stopLoading];
    /* A download this tab was following would finish unseen (the delegate
     * goes with the tab) and never reach the record: stop it. */
    for (WKDownload *download in self.downloads.keyEnumerator) {
        [download cancel:nil];
    }
    self.web_view.navigationDelegate = nil;
    self.web_view.UIDelegate         = nil;
    [self.web_view removeFromSuperview];
    self.web_view = nil;
    self.window.delegate = nil;
    /* Let go once the window has finished closing (this is its notification). */
    browser_window *me = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [open_windows removeObject:me];
    });
}

/*
 * newWindowForTab: — the tab bar's + button: a new tab beside this one.
 *
 * Inputs:
 *   sender — unused
 */
- (void)
newWindowForTab:(id)sender
{
    [self open_tab_with_url:nil in_front:YES];
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * run_command: — see browser_window.h.
 *
 * Inputs:
 *   sender — an item made from the command table
 */
- (void)
run_command:(id)sender
{
    size_t n = 0;
    shared_command_run(window_commands(&n), n, self, sender);
}

/*
 * validateUserInterfaceItem: — enable the window's command items (the
 * menu bar's, the toolbar's and the ⋯ menu's) through the command table;
 * the certificate button, in a custom view, is enabled by update_security
 * instead.
 *
 * Inputs:
 *   item — an item sent up the responder chain
 *
 * Output:
 *   YES to enable.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    size_t n = 0;
    BOOL   handled = NO;
    BOOL   enabled = shared_command_validate(window_commands(&n), n, self, item, &handled);
    return handled ? enabled : YES;
}

/*
 * view_source — View Page Source: the page's HTML in a new tab.
 */
- (void)
view_source
{
    NSString *url = self.current_url;
    __weak browser_window *weak_self = self;
    [self.web_view evaluateJavaScript:@"document.documentElement.outerHTML" completionHandler:^(id result, NSError *error) {
        NSString *html = [result isKindOfClass:NSString.class] ? result : (error.localizedDescription ?: @"");
        NSString *page = [NSString stringWithFormat:
            @"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Source of %@</title>"
            @"<style>body{margin:0;color-scheme:light dark;background:Canvas;color:CanvasText}"
            @"pre{font:11px ui-monospace,Menlo,monospace;white-space:pre-wrap;word-break:break-all;padding:1em}</style>"
            @"</head><body><pre>%@</pre></body></html>", url, browser_html_escape(html)];
        [[weak_self add_tab:YES].web_view loadHTMLString:page baseURL:nil];
    }];
}

/*
 * save_page — Save Page As: a web archive where the user says.
 */
- (void)
save_page
{
    NSString *name = [(self.web_view.title.length > 0 ? self.web_view.title : @"page") stringByAppendingPathExtension:@"webarchive"];
    __weak browser_window *weak_self = self;
    shared_ui_pick_path(SharedPickSaveFile, @"Save the page as a web archive", @"Save",
                        @[UTTypeWebArchive], nil, name, ^(NSString *path) {
        if (path == nil) {
            return;
        }
        [weak_self.web_view createWebArchiveDataWithCompletionHandler:^(NSData *data, NSError *error) {
            if (data == nil || ![data writeToFile:path atomically:YES]) {
                shared_ui_notice(weak_self.window, @"Could not save the page", error.localizedDescription, nil);
            } else {
                [weak_self show_status:[NSString stringWithFormat:@"Saved %@", path.lastPathComponent]];
            }
        }];
    });
}

/*
 * print_page — Print: the system's print panel over the window.
 */
- (void)
print_page
{
    NSPrintInfo *info = [NSPrintInfo.sharedPrintInfo copy];
    info.horizontalPagination = NSPrintingPaginationModeFit;
    info.verticalPagination   = NSPrintingPaginationModeAutomatic;
    info.verticallyCentered   = NO;
    NSPrintOperation *operation = [self.web_view printOperationWithPrintInfo:info];
    operation.showsPrintPanel    = YES;
    operation.showsProgressPanel = YES;
    operation.view.frame = self.web_view.bounds;
    [operation runOperationModalForWindow:self.window delegate:nil didRunSelector:NULL contextInfo:NULL];
}

/* The handlers of the window's commands.                                   */

/*
 * run_new_tab — New Tab.
 */
static void
run_new_tab(id target, id sender)
{
    [(browser_window *)target open_tab_with_url:nil in_front:YES];
}

/*
 * run_close_tab — Close Tab.
 */
static void
run_close_tab(id target, id sender)
{
    [((browser_window *)target).window performClose:sender];
}

/*
 * run_open_location — Open Location.
 */
static void
run_open_location(id target, id sender)
{
    [(browser_window *)target focus_address];
}

/*
 * run_open_file — Open File: a local HTML file.
 */
static void
run_open_file(id target, id sender)
{
    __weak browser_window *window = target;
    shared_ui_pick_path(SharedPickOpenFile, @"Open a file", @"Open", nil, nil, nil, ^(NSString *path) {
        if (path != nil) {
            [window load_url:[NSURL fileURLWithPath:path]];
        }
    });
}

/*
 * run_save_page — Save Page As.
 */
static void
run_save_page(id target, id sender)
{
    [(browser_window *)target save_page];
}

/*
 * run_print — Print.
 */
static void
run_print(id target, id sender)
{
    [(browser_window *)target print_page];
}

/*
 * run_back — Back.
 */
static void
run_back(id target, id sender)
{
    [((browser_window *)target).web_view goBack];
}

/*
 * validate_back — Back is possible.
 */
static BOOL
validate_back(id target, id item, SharedCommandState *state)
{
    return ((browser_window *)target).web_view.canGoBack;
}

/*
 * run_forward — Forward.
 */
static void
run_forward(id target, id sender)
{
    [((browser_window *)target).web_view goForward];
}

/*
 * validate_forward — Forward is possible.
 */
static BOOL
validate_forward(id target, id item, SharedCommandState *state)
{
    return ((browser_window *)target).web_view.canGoForward;
}

/*
 * run_reload — Reload, or Stop while loading (one button, two faces).
 */
static void
run_reload(id target, id sender)
{
    browser_window *window = target;
    if (window.web_view.loading) {
        [window.web_view stopLoading];
    } else if (window.web_view.URL == nil) {
        [window show_home];
    } else {
        [window.web_view reload];
    }
}

/*
 * validate_reload — the button reads Stop while the page loads.
 */
static BOOL
validate_reload(id target, id item, SharedCommandState *state)
{
    if (((browser_window *)target).web_view.loading) {
        shared_command_state_set(state, @"Stop", @"xmark", NO);
        state.tooltip = @"Stop loading this page";
    }
    return YES;
}

/*
 * run_stop — Stop.
 */
static void
run_stop(id target, id sender)
{
    [((browser_window *)target).web_view stopLoading];
}

/*
 * validate_stop — only while loading.
 */
static BOOL
validate_stop(id target, id item, SharedCommandState *state)
{
    return ((browser_window *)target).web_view.loading;
}

/*
 * run_home — Home.
 */
static void
run_home(id target, id sender)
{
    [(browser_window *)target show_home];
}

/*
 * run_bookmark_page — Add Bookmark.
 */
static void
run_bookmark_page(id target, id sender)
{
    [(browser_window *)target bookmark_page];
}

/*
 * validate_bookmark_page — a filled bookmark for a bookmarked page.
 */
static BOOL
validate_bookmark_page(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    if (window.bookmarked) {
        shared_command_state_set(state, @"Remove Bookmark…", @"bookmark.fill", NO);
        state.tooltip = @"This page is bookmarked";
    }
    return window.current_url.length > 0;
}

/*
 * run_find — Find.
 */
static void
run_find(id target, id sender)
{
    [(browser_window *)target show_find];
}

/*
 * run_find_next — Find Next.
 */
static void
run_find_next(id target, id sender)
{
    [(browser_window *)target find_next:sender];
}

/*
 * run_find_previous — Find Previous.
 */
static void
run_find_previous(id target, id sender)
{
    [(browser_window *)target find_previous:sender];
}

/*
 * run_zoom_in — Zoom In.
 */
static void
run_zoom_in(id target, id sender)
{
    browser_window *window = target;
    [window set_zoom:window.web_view.pageZoom * 100.0 + browser_look_zoom_step];
}

/*
 * run_zoom_out — Zoom Out.
 */
static void
run_zoom_out(id target, id sender)
{
    browser_window *window = target;
    [window set_zoom:window.web_view.pageZoom * 100.0 - browser_look_zoom_step];
}

/*
 * run_zoom_actual — Actual Size.
 */
static void
run_zoom_actual(id target, id sender)
{
    [(browser_window *)target set_zoom:100.0];
}

/*
 * run_reader_mode — reader mode on or off: the page's script does it and
 * says which; the toolbar follows.
 */
static void
run_reader_mode(id target, id sender)
{
    browser_window *window = target;
    __weak browser_window *weak_window = window;
    [window.web_view evaluateJavaScript:browser_reader_toggle_js completionHandler:^(id result, NSError *error) {
        weak_window.reader_on = [result isKindOfClass:NSNumber.class] && [result boolValue];
        [weak_window.window.toolbar validateVisibleItems];
    }];
}

/*
 * validate_reader_mode — the other face while reader mode is on; disabled
 * without a page.
 */
static BOOL
validate_reader_mode(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    if (window.reader_on) {
        shared_command_state_set(state, @"Hide Reader", @"doc.plaintext.fill", NO);
        state.tooltip = @"Show the page as it is";
    }
    return window.current_url.length > 0;
}

/*
 * run_toggle_site_adblock — allow or block ads on the page's site.
 */
static void
run_toggle_site_adblock(id target, id sender)
{
    browser_window *window = target;
    if (window.current_host.length == 0) {
        return;
    }
    BOOL blocks = [window.context.adblock blocks_host:window.current_host];
    [window.context.adblock set_host:window.current_host blocks:!blocks];
    [window.web_view reload];
}

/*
 * validate_toggle_site_adblock — the other face while the site is allowed;
 * disabled without a site or with the blocker off.
 */
static BOOL
validate_toggle_site_adblock(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    if (!window.context.adblock.enabled) {
        shared_command_state_set(state, @"Content Blocker Is Off", @"shield.slash", NO);
        state.tooltip = @"The content blocker is switched off in Settings";
        return NO;
    }
    if (window.current_host.length == 0) {
        return NO;
    }
    if (![window.context.adblock blocks_host:window.current_host]) {
        shared_command_state_set(state, @"Block Ads on This Site", @"shield.slash", NO);
        state.tooltip = [NSString stringWithFormat:@"Ads are allowed on %@: switch the blocker back on", window.current_host];
    } else {
        state.tooltip = [NSString stringWithFormat:@"Blocking ads on %@: allow them", window.current_host];
    }
    return YES;
}

/*
 * run_view_source — View Page Source.
 */
static void
run_view_source(id target, id sender)
{
    [(browser_window *)target view_source];
}

/*
 * autofill_request:frame: — see the class extension.
 */
- (void)
autofill_request:(NSDictionary *)body frame:(WKFrameInfo *)frame
{
    BOOL forced = [body[@"forced"] boolValue];
    if (!forced && (!self.context.autofill.enabled || !frame.isMainFrame)) {
        return;
    }
    __weak browser_window *weak_self = self;
    NSMenu *menu = [self.context.autofill menu_for_request:body
                                                encrypted:![frame.securityOrigin.protocol isEqualToString:@"http"]
                                                     fill:^(NSString *script) {
        [weak_self.web_view evaluateJavaScript:script inFrame:frame inContentWorld:WKContentWorld.defaultClientWorld
                             completionHandler:nil];
    }];
    if (menu == nil) {
        return;
    }
    browser_autofill_locate(self.web_view, frame, body, ^(NSPoint at) {
        browser_window *window = weak_self;
        if (window != nil) {
            [menu popUpMenuPositioningItem:nil atLocation:at inView:window.web_view];
        }
    });
}

/*
 * run_fill_address — Fill Address: ask the page for the form around its
 * focused field.
 */
static void
run_fill_address(id target, id sender)
{
    browser_window *self = target;
    [self.web_view evaluateJavaScript:[browser_autofill request_script:browser_autofill_address] inFrame:nil
                       inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
}

/*
 * run_fill_card — Fill Payment Card.
 */
static void
run_fill_card(id target, id sender)
{
    browser_window *self = target;
    [self.web_view evaluateJavaScript:[browser_autofill request_script:browser_autofill_card] inFrame:nil
                       inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
}

/*
 * run_fill_vault — Fill from Vault.
 */
static void
run_fill_vault(id target, id sender)
{
    [((browser_window *)target).vault fill];
}

/*
 * validate_fill_vault — there while the integration is on in Settings:
 * off, the menu does not mention Vault.  Needs a page.
 */
static BOOL
validate_fill_vault(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    BOOL on = window.context.vault.enabled;
    if ([item isKindOfClass:NSMenuItem.class]) {
        ((NSMenuItem *)item).hidden = !on;
    }
    return on && window.current_url.length > 0;
}

/*
 * run_copy_url — Copy Page Address.
 */
static void
run_copy_url(id target, id sender)
{
    NSString *url = ((browser_window *)target).current_url;
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:url forType:NSPasteboardTypeString];
}

/*
 * validate_has_page — the command needs a page.
 */
static BOOL
validate_has_page(id target, id item, SharedCommandState *state)
{
    return ((browser_window *)target).current_url.length > 0;
}

/*
 * run_next_tab — Show Next Tab.
 */
static void
run_next_tab(id target, id sender)
{
    [((browser_window *)target).window selectNextTab:sender];
}

/*
 * run_previous_tab — Show Previous Tab.
 */
static void
run_previous_tab(id target, id sender)
{
    [((browser_window *)target).window selectPreviousTab:sender];
}

/*
 * validate_tabs — more than one tab.
 */
static BOOL
validate_tabs(id target, id item, SharedCommandState *state)
{
    return ((browser_window *)target).window.tabbedWindows.count > 1;
}

/*
 * tab_sort_key — what Sort Tabs orders a tab by: its page's host without
 * a leading "www." (so a site sorts the same however it names itself),
 * "" for a tab with no page or a local file.
 *
 * Inputs:
 *   tab — the tab's window
 *
 * Output:
 *   the key.
 */
static NSString *
tab_sort_key(NSWindow *tab)
{
    char *host = browser_url_host(((browser_window *)tab.windowController).current_url.UTF8String);
    NSString *key = browser_string(host);
    free(host);
    return [key hasPrefix:@"www."] ? [key substringFromIndex:4] : key;
}

/*
 * run_sort_tabs — Sort Tabs by Domain: this window's tab group A to Z by
 * tab_sort_key, ties by URL; the shown tab stays shown, and is never
 * touched, so its content is not laid out again (the flicker a re-added
 * window shows).  Every other tab is taken out of the group and added
 * back in its sorted place relative to a neighbour already in place: the
 * tabs after the shown one above it in order, the tabs before it below
 * it in reverse.  Only that redraws the bar on screen; NSWindowTabGroup's
 * insertWindow:atIndex: and a bare addTabbedWindow: reorder the window
 * list, leave the bar as it was, and hide the moved windows.  A re-added
 * tab is ordered in again when it is next picked.  With two tabs a
 * blank third one sits in the group while one is out, so the bar never
 * drops to one tab and hides, which would relayout the content twice.
 */
static void
run_sort_tabs(id target, id sender)
{
    NSWindow *shown = ((browser_window *)target).window;
    NSWindowTabGroup *group = shown.tabGroup;
    NSArray<NSWindow *> *sorted = [group.windows sortedArrayUsingComparator:^NSComparisonResult(NSWindow *a, NSWindow *b) {
        NSComparisonResult order = [tab_sort_key(a) localizedStandardCompare:tab_sort_key(b)];
        if (order == NSOrderedSame) {
            order = [((browser_window *)a.windowController).current_url compare:((browser_window *)b.windowController).current_url];
        }
        return order;
    }];
    if ([sorted isEqualToArray:group.windows]) {
        return;
    }
    NSWindow *keeper = nil;
    if (group.windows.count == 2) {
        keeper = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, browser_look_keeper_w, browser_look_keeper_w)
                                             styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        keeper.releasedWhenClosed = NO;   /* ARC owns it */
        keeper.tabbingMode        = NSWindowTabbingModePreferred;
        keeper.tabbingIdentifier  = shown.tabbingIdentifier;
        [shown addTabbedWindow:keeper ordered:NSWindowAbove];
    }
    NSUInteger at = [sorted indexOfObject:shown];
    for (NSUInteger i = at + 1; i < sorted.count; i++) {
        [group removeWindow:sorted[i]];
        [sorted[i - 1] addTabbedWindow:sorted[i] ordered:NSWindowAbove];
    }
    for (NSUInteger i = at; i-- > 0;) {
        [group removeWindow:sorted[i]];
        [sorted[i + 1] addTabbedWindow:sorted[i] ordered:NSWindowBelow];
    }
    if (keeper != nil) {
        [group removeWindow:keeper];
        [keeper close];
    }
    group.selectedWindow = shown;
    [shown makeKeyAndOrderFront:nil];
}

/*
 * show_popover — drop a popover from the first of some toolbar items the
 * toolbar holds (Settings ▸ Toolbar may have taken any of them out), or
 * from the toolbar's edge when it holds none or is hidden.
 *
 * Inputs:
 *   window  — the tab
 *   popover — the popover, built
 *   idents  — the toolbar items' identifiers, the most fitting first
 */
static void
show_popover(browser_window *window, NSPopover *popover, NSArray<NSString *> *idents)
{
    NSToolbarItem *button = nil;
    for (NSString *ident in idents) {
        for (NSToolbarItem *item in window.window.toolbar.items) {
            if (button == nil && [item.itemIdentifier isEqualToString:ident]) {
                button = item;
            }
        }
    }
    if (button != nil && window.window.toolbar.visible) {
        [popover showRelativeToToolbarItem:button];
        return;
    }
    /* A one-point strip along the content's top (the content view is not
     * flipped), the popover under it.  A zero-height rect ON the top edge
     * counts as outside the view, and AppKit then hangs the popover from
     * the window's bottom instead. */
    NSView *content = window.window.contentView;
    [popover showRelativeToRect:NSMakeRect(0, NSMaxY(content.bounds) - 1, NSWidth(content.bounds), 1)
                         ofView:content preferredEdge:NSRectEdgeMinY];
}

/*
 * toggle_popover_closed — the first half of a popover command's toggle:
 * close the popover when it is open.  A transient popover closes itself on
 * the mouse-down of a click outside it, and AppKit does not always count
 * a click on the toolbar button it hangs from as inside (while the
 * shield's badge is redrawn as a page loads, it does not): the button's
 * action, on the mouse-up of that same click, finds it closed already.
 * That counts as closing it too; reopening it would undo the click.
 *
 * Inputs:
 *   window  — the tab
 *   popover — the tab's popover for the command, or nil
 *
 * Output:
 *   YES when the command is done (the popover is, or was just, closed);
 *   NO when it is to open the popover.
 */
static BOOL
toggle_popover_closed(browser_window *window, NSPopover *popover)
{
    if (popover == nil) {
        return NO;
    }
    if (popover.shown) {
        [popover close];
        return YES;
    }
    NSEvent *event = NSApp.currentEvent;
    BOOL mouse     = event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeLeftMouseDown
                  || event.type == NSEventTypeRightMouseUp || event.type == NSEventTypeOtherMouseUp;
    return mouse && window.click_closed_popover == popover && window.click_closed_event == event.eventNumber;
}

/*
 * set_toolbar_badge — a toolbar button's red count badge (the shield's
 * items blocked, the Downloads button's new downloads), none at zero.
 * AppKit's own toolbar badge (NSItemBadge) is macOS 26's; earlier systems
 * show the count in the tooltip alone.
 *
 * Inputs:
 *   item  — the item being validated (only a toolbar item takes a badge)
 *   count — the count
 */
static void
set_toolbar_badge(id item, NSUInteger count)
{
    if (@available(macOS 26.0, *)) {
        if (![item isKindOfClass:NSToolbarItem.class]) {
            return;
        }
        NSToolbarItem *toolbar_item = item;
        NSString *want = count > 0 ? [NSItemBadge badgeWithCount:(NSInteger)count].text : nil;
        if (want != toolbar_item.badge.text && ![want isEqualToString:toolbar_item.badge.text]) {
            toolbar_item.badge = count > 0 ? [NSItemBadge badgeWithCount:(NSInteger)count] : nil;
        }
    }
}

/*
 * run_show_downloads — Show Downloads: the recent downloads in a popover
 * under the command's own toolbar button when Settings ▸ Toolbar shows
 * it, else under the ⋯ menu button, where the command lives; again while
 * it is open closes it.  Opening it clears the button's badge of new
 * downloads in every window.
 */
static void
run_show_downloads(id target, id sender)
{
    browser_window *window = target;
    if (toggle_popover_closed(window, window.downloads_popover)) {
        return;
    }
    window.downloads_popover = [[browser_downloads_popover alloc] init];
    show_popover(window, window.downloads_popover, @[@"show-downloads", overflow_item_ident]);
    window.context.unseen_downloads = 0;
    revalidate_all_toolbars();
}

/*
 * validate_show_downloads — the Downloads button's red badge counts the
 * downloads finished since Show Downloads was last opened, as does its
 * tooltip; none at zero.
 */
static BOOL
validate_show_downloads(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    NSUInteger unseen = window.context.unseen_downloads;
    set_toolbar_badge(item, unseen);
    if (unseen > 0) {
        state.tooltip = unseen == 1 ? @"1 new download"
                      : [NSString stringWithFormat:@"%lu new downloads", (unsigned long)unseen];
    }
    return YES;
}

/*
 * run_show_automation — Automation: the control socket's switch and this
 * session's requests in a popover under the toolbar's antenna
 * (automation_popover.h), or the toolbar's edge without it; again while it
 * is open closes it.
 */
static void
run_show_automation(id target, id sender)
{
    browser_window *window = target;
    if (toggle_popover_closed(window, window.automation_popover)) {
        return;
    }
    window.automation_popover = [[browser_automation_popover alloc] init_with_context:window.context window:window.window];
    show_popover(window, window.automation_popover, @[@"show-automation"]);
}

/*
 * validate_show_automation — the antenna is struck through while the
 * socket is closed, whole while it is open.
 */
static BOOL
validate_show_automation(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    if (window.context.control.enabled) {
        shared_command_state_set(state, nil, @"antenna.radiowaves.left.and.right", NO);
        state.tooltip = @"Automation is on: the switch for the control socket, and this session's requests";
    }
    return YES;
}

/*
 * run_content_blocker — Content Blocker: the page's report in a popover
 * under the toolbar's shield (blocker_popover.h); again while it is open
 * closes it.
 */
static void
run_content_blocker(id target, id sender)
{
    browser_window *window = target;
    if (toggle_popover_closed(window, window.blocker_popover)) {
        return;
    }
    window.blocker_popover = [[browser_blocker_popover alloc] init_with_tab:window];
    show_popover(window, window.blocker_popover, @[blocker_item_ident]);
}

/*
 * validate_content_blocker — the shield's glyph says what the blocker is
 * doing for the page: whole while it blocks, struck through while it is
 * off or the site is allowed; while it blocks, a red badge and the
 * tooltip give the page's count.  Disabled without a page.
 */
static BOOL
validate_content_blocker(id target, id item, SharedCommandState *state)
{
    browser_window *window = target;
    BOOL blocking = window.context.adblock.enabled
                 && (window.current_host.length == 0 || [window.context.adblock blocks_host:window.current_host]);
    set_toolbar_badge(item, blocking ? window.page_report.blocked : 0);
    if (!window.context.adblock.enabled) {
        shared_command_state_set(state, @"Content Blocker", @"shield.slash", NO);
        state.tooltip = @"The content blocker is switched off in Settings";
    } else if (window.current_host.length > 0 && ![window.context.adblock blocks_host:window.current_host]) {
        shared_command_state_set(state, @"Content Blocker", @"shield.slash", NO);
        state.tooltip = [NSString stringWithFormat:@"Ads are allowed on %@", window.current_host];
    } else {
        NSUInteger blocked = window.page_report.blocked;
        state.tooltip = blocked == 1 ? @"1 item blocked on this page"
                      : [NSString stringWithFormat:@"%lu items blocked on this page", (unsigned long)blocked];
    }
    return window.current_url.length > 0;
}

static const shared_command_handler_t handlers[] = {
    { @"new-tab",             run_new_tab,             NULL },
    { @"close-tab",           run_close_tab,           NULL },
    { @"open-location",       run_open_location,       NULL },
    { @"open-file",           run_open_file,           NULL },
    { @"save-page",           run_save_page,           validate_has_page },
    { @"print",               run_print,               validate_has_page },
    { @"back",                run_back,                validate_back },
    { @"forward",             run_forward,             validate_forward },
    { @"reload",              run_reload,              validate_reload },
    { @"stop",                run_stop,                validate_stop },
    { @"home",                run_home,                NULL },
    { @"bookmark-page",       run_bookmark_page,       validate_bookmark_page },
    { @"find",                run_find,                NULL },
    { @"find-next",           run_find_next,           NULL },
    { @"find-previous",       run_find_previous,       NULL },
    { @"zoom-in",             run_zoom_in,             NULL },
    { @"zoom-out",            run_zoom_out,            NULL },
    { @"zoom-actual",         run_zoom_actual,         NULL },
    { @"reader-mode",         run_reader_mode,         validate_reader_mode },
    { @"toggle-site-adblock", run_toggle_site_adblock, validate_toggle_site_adblock },
    { @"view-source",         run_view_source,         validate_has_page },
    { @"copy-url",            run_copy_url,            validate_has_page },
    { @"fill-address",        run_fill_address,        validate_has_page },
    { @"fill-card",           run_fill_card,           validate_has_page },
    { @"fill-vault",        run_fill_vault,        validate_fill_vault },
    { @"next-tab",            run_next_tab,            validate_tabs },
    { @"previous-tab",        run_previous_tab,        validate_tabs },
    { @"sort-tabs",           run_sort_tabs,           validate_tabs },
    { @"show-downloads",      run_show_downloads,      validate_show_downloads },
    { @"show-automation",     run_show_automation,     validate_show_automation },
    { @"content-blocker",     run_content_blocker,     validate_content_blocker },
};

/*
 * window_commands — the handler table.
 *
 * Inputs:
 *   n — receives how many
 *
 * Output:
 *   the table.
 */
static const shared_command_handler_t *
window_commands(size_t *n)
{
    *n = sizeof handlers / sizeof handlers[0];
    return handlers;
}

@end
