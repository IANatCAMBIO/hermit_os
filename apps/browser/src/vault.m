/*
 * vault.m — see vault.h.
 */

#import "vault.h"
#import "autofill.h"
#import "look.h"
#import "ui_util.h"

#include "vault_protocol.h"
#include "shared_db.h"

#include <ctype.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

/* ── The page script ────────────────────────────────────────────────────── */

/* Which fields are ours.  A field is a one-time code's when its
 * autocomplete or its name and label say so; a sign-in field when it is the
 * one password of its form, the text field before that password, or a
 * user-name field standing alone on a sign-in page (the password follows on
 * the next).  New-password fields and forms with several passwords (signing
 * up, changing a password) are left alone.  A code split over boxes of one
 * character is filled a character to a box.  It runs in every frame: a
 * sign-in form is often a frame of the site's own (client.schwab.com's is
 * sws-gateway-nr.schwab.com).  A field of ours posts whenever it takes
 * focus, saying whether it is empty, so the command knows which frame has
 * the keyboard; the panel is offered only for an empty one.  The command's
 * request answers 'frame' when the focus is in a frame.                  */
static NSString *const page_script =
    @"(function () {\n"
    @"  if (window.__browser_vault_fill) { return; }\n"
    @"  var set_value = window.__browser_autofill_set, hint_of = window.__browser_autofill_hint;\n"
    @"  var TEXT = ['text', 'email', 'tel', 'number'];\n"
    @"  var CODE = /totp|(^|[^a-z])otp([^a-z]|$)|one.?time|2fa|mfa|two.?factor|(verification|authenticat\\w*).{0,12}code|enter.?code/i;\n"
    @"  var USER = /user.?(name|id)|login|log.?in|sign.?in|identifier/i;\n"
    @"  var SIGN_IN_PAGE = /log.?in|sign.?in|auth|sso|session/i;\n"
    @"  var target = null;\n"
    @"  function type_of(el) { return (el.type || 'text').toLowerCase(); }\n"
    @"  function tokens_of(el) { return (el.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/); }\n"
    @"  function has(el, token) { return tokens_of(el).indexOf(token) >= 0; }\n"
    @"  function usable(el) {\n"
    @"    return el instanceof HTMLInputElement && !el.disabled && !el.readOnly && el.getClientRects().length > 0\n"
    @"      && (type_of(el) === 'password' || TEXT.indexOf(type_of(el)) >= 0);\n"
    @"  }\n"
    @"  function fields_around(el) {\n"
    @"    return Array.prototype.filter.call((el.form || document).querySelectorAll('input'), usable);\n"
    @"  }\n"
    @"  function is_code(el) { return has(el, 'one-time-code') || (!has(el, 'current-password') && CODE.test(hint_of(el))); }\n"
    @"  function login_of(el) {\n"
    @"    var all = fields_around(el).filter(function (f) { return !is_code(f); });\n"
    @"    var passwords = all.filter(function (f) { return type_of(f) === 'password' && !has(f, 'new-password'); });\n"
    @"    var marked = passwords.filter(function (f) { return has(f, 'current-password'); });\n"
    @"    var fresh = all.some(function (f) { return has(f, 'new-password'); });\n"
    @"    var password = marked.length === 1 ? marked[0] : (passwords.length === 1 && !fresh ? passwords[0] : null);\n"
    @"    var texts = all.filter(function (f) { return type_of(f) !== 'password'; });\n"
    @"    var user = texts.filter(function (f) { return has(f, 'username'); })[0] || null;\n"
    @"    if (password) {\n"
    @"      if (!user) { user = all.slice(0, all.indexOf(password)).filter(function (f) { return texts.indexOf(f) >= 0; }).pop() || null; }\n"
    @"    } else if (passwords.length || fresh) {\n"
    @"      return null;\n"
    @"    } else if (!user && texts.length === 1 && (USER.test(hint_of(texts[0]))\n"
    @"               || (type_of(texts[0]) === 'email' && SIGN_IN_PAGE.test(location.pathname)))) {\n"
    @"      user = texts[0];\n"
    @"    }\n"
    @"    return el === user || el === password ? { kind: 'login', username: user, password: password } : null;\n"
    @"  }\n"
    @"  function target_of(el) {\n"
    @"    if (!usable(el)) { return null; }\n"
    @"    if (!is_code(el)) { return login_of(el); }\n"
    @"    var boxes = [el];\n"
    @"    if (el.maxLength === 1) { boxes = fields_around(el).filter(function (f) { return f.maxLength === 1; }); }\n"
    @"    return { kind: 'otp', boxes: boxes };\n"
    @"  }\n"
    @"  function post(kind, el, forced) {\n"
    @"    var r = el ? el.getBoundingClientRect() : { left: 0, top: 0, width: 0, height: 0 };\n"
    @"    window.webkit.messageHandlers." VAULT_HANDLER ".postMessage({ kind: kind, forced: !!forced, empty: !(el && el.value),\n"
    @"      x: r.left, y: r.top, w: r.width, h: r.height });\n"
    @"  }\n"
    @"  function offer(el) {\n"
    @"    var t = el ? target_of(el) : null;\n"
    @"    if (t) { target = t; post(t.kind, el, false); }\n"
    @"  }\n"
    @"  function withdraw() { post('none', null, false); }\n"
    @"  document.addEventListener('focusin', function (e) { offer(e.target); }, true);\n"
    @"  document.addEventListener('focusout', withdraw, true);\n"
    @"  document.addEventListener('input', withdraw, true);\n"
    @"  window.addEventListener('scroll', withdraw, true);\n"
    @"  window.addEventListener('resize', withdraw, true);\n"
    @"  window.__browser_vault_request = function () {\n"
    @"    var el = document.activeElement, t = el ? target_of(el) : null;\n"
    @"    if (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) { return 'frame'; }\n"
    @"    if (!t) {\n"
    @"      var all = document.querySelectorAll('input');\n"
    @"      for (var i = 0; i < all.length && !t; i++) { el = all[i]; t = target_of(el); }\n"
    @"    }\n"
    @"    if (!t) { return false; }\n"
    @"    target = t;\n"
    @"    post(t.kind, el, true);\n"
    @"    return true;\n"
    @"  };\n"
    @"  window.__browser_vault_fill = function (origin, values) {\n"
    @"    var t = target, filled = 0;\n"
    @"    function put(el, value) { if (el && el.isConnected && usable(el) && value) { set_value(el, value); filled++; } }\n"
    @"    if (window.origin !== origin || !t) { return 0; }\n"
    @"    if (t.kind === 'login') {\n"
    @"      put(t.username, values.username);\n"
    @"      put(t.password, values.password);\n"
    @"    } else if (values.otp && t.boxes.length === values.otp.length) {\n"
    @"      t.boxes.forEach(function (box, i) { put(box, values.otp.charAt(i)); });\n"
    @"    } else {\n"
    @"      put(t.boxes[0], values.otp);\n"
    @"    }\n"
    @"    return filled;\n"
    @"  };\n"
    @"  offer(document.activeElement);\n"
    @"})();\n";

/* ── Talking to Vault ───────────────────────────────────────────────────── */

/*
 * exchange — send one request to the plugin and read its answer
 * (vault_protocol.h).  Blocks for up to VAULT_TIMEOUT_S: never on the
 * main thread.
 *
 * Inputs:
 *   request — the request, ready for JSON
 *   error   — out: why there is no answer, for the user
 *
 * Output:
 *   the answer, "ok" true, or nil.
 */
static NSDictionary *
exchange(NSDictionary *request, NSString **error)
{
    const char *given = getenv(VAULT_SOCKET_ENV);
    NSString   *path  = given != NULL ? @(given)
                        : [NSString pathWithComponents:@[NSHomeDirectory(), @SHARED_DB_DIR_RELATIVE, @VAULT_SOCKET_DIR, @VAULT_SOCKET_NAME]];
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    struct timeval     limit   = { .tv_sec = VAULT_TIMEOUT_S };
    int                on      = 1;
    int                fd      = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof address.sun_path) >= sizeof address.sun_path
        || connect(fd, (struct sockaddr *)&address, sizeof address) != 0) {
        if (fd >= 0) {
            close(fd);
        }
        *error = @"Vault is not running, or its Browser plugin is not installed";
        return nil;
    }
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit);
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);

    /* A request is far smaller than the socket's buffer: one write takes
     * it whole.  The plugin hangs up on a caller it does not trust, so a
     * failed write is left for the read to report. */
    NSData *sent = [NSJSONSerialization dataWithJSONObject:request options:0 error:NULL];
    (void)write(fd, sent.bytes, sent.length);
    shutdown(fd, SHUT_WR);
    NSMutableData *received = [NSMutableData data];
    uint8_t        buf[4096];
    ssize_t        n;
    while ((n = read(fd, buf, sizeof buf)) > 0 && received.length <= VAULT_MESSAGE_MAX) {
        [received appendBytes:buf length:(NSUInteger)n];
    }
    BOOL timed_out = n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK);
    close(fd);
    if (timed_out) {
        *error = @"Vault did not answer";
        return nil;
    }
    if (received.length == 0) {
        *error = @"Vault’s plugin does not recognise this copy of Browser: build and install both together";
        return nil;
    }
    NSDictionary *answer = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
    if (![answer isKindOfClass:NSDictionary.class] || ![answer[@"ok"] isEqual:@YES]) {
        NSString *why = [answer isKindOfClass:NSDictionary.class] ? answer[@"error"] : nil;
        *error = [why isKindOfClass:NSString.class] ? why : @"Vault gave an answer Browser does not understand";
        return nil;
    }
    return answer;
}

/*
 * ask — exchange, off the main thread.
 *
 * Inputs:
 *   request — the request
 *   then    — called on the main thread with the answer, or nil and why
 */
static void
ask(NSDictionary *request, void (^then)(NSDictionary *answer, NSString *error))
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString     *error  = nil;
        NSDictionary *answer = exchange(request, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            then(answer, error);
        });
    });
}

/* ── The setting ────────────────────────────────────────────────────────── */

@interface browser_vault ()
@property (nonatomic, assign) browser_store *store;
@end

@implementation browser_vault

/*
 * init_with_store: — see vault.h.
 */
- (instancetype)
init_with_store:(browser_store *)store
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store = store;
    char *value = browser_store_setting(store, BROWSER_SETTING_VAULT, "0");
    _enabled = strcmp(value, "1") == 0;
    free(value);
    return self;
}

/*
 * setEnabled: — the switch, remembered, and every tab told.
 *
 * Inputs:
 *   enabled — on or off
 */
- (void)
setEnabled:(BOOL)enabled
{
    _enabled = enabled;
    browser_store_set_setting(self.store, BROWSER_SETTING_VAULT, enabled ? "1" : "0", NULL);
    browser_store_touched();
}

/*
 * user_script — see vault.h.
 */
+ (WKUserScript *)
user_script
{
    return [[WKUserScript alloc] initWithSource:page_script injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                               forMainFrameOnly:NO inContentWorld:WKContentWorld.defaultClientWorld];
}

@end

/*
 * vault_offer — what a set of suggestions was made for.  Every row and
 * menu item carries its own, so one clicked after the page went elsewhere
 * still means the site it was offered on.
 */
@interface vault_offer : NSObject
@property (nonatomic, copy)   NSString *kind;     /* "login" or "otp" */
@property (nonatomic, copy)   NSString *host;     /* the site, the page's as WebKit reported it */
@property (nonatomic, assign) NSInteger port;
@property (nonatomic, copy)   NSString *entry_id;
@property (nonatomic, strong) WKFrameInfo *frame; /* the frame with the field */
@property (nonatomic, copy)   NSString *origin;   /* that frame's origin, which it must still have to be filled */
@end

@implementation vault_offer

/*
 * offer_for_entry: — this offer, for one entry.
 *
 * Inputs:
 *   entry — one of a "list" answer's entries
 *
 * Output:
 *   a new offer.
 */
- (vault_offer *)
offer_for_entry:(NSDictionary *)entry
{
    vault_offer *offer = [[vault_offer alloc] init];
    offer.kind     = self.kind;
    offer.host     = self.host;
    offer.port     = self.port;
    offer.entry_id = entry[@"id"];
    offer.frame    = self.frame;
    offer.origin   = self.origin;
    return offer;
}

@end

/* ── The panel ──────────────────────────────────────────────────────────── */

/*
 * vault_row — one entry in the panel: a button that takes its first
 * click, since the panel is never the key window.
 */
@interface vault_row : NSButton
@property (nonatomic, strong) vault_offer *offer;
@end

@implementation vault_row

/*
 * acceptsFirstMouse: — see the class.
 *
 * Inputs:
 *   event — the click (unused)
 *
 * Output:
 *   YES.
 */
- (BOOL)
acceptsFirstMouse:(NSEvent *)event
{
    return YES;
}

@end

/*
 * entry_label — how an entry is named to the user.
 *
 * Inputs:
 *   entry — one of a "list" answer's entries
 *
 * Output:
 *   "Title — user name", or the one there is.
 */
static NSString *
entry_label(NSDictionary *entry)
{
    NSString *title = entry[@"title"], *username = entry[@"username"];
    if (title.length == 0 || username.length == 0) {
        return title.length > 0 ? title : (username.length > 0 ? username : @"Untitled entry");
    }
    return [NSString stringWithFormat:@"%@ — %@", title, username];
}

/*
 * make_panel — the suggestions: a borderless panel that takes neither the
 * keyboard nor the app's activation, a row per entry.
 *
 * Inputs:
 *   entries — the entries to offer, at least one
 *   offer   — what they are offered for
 *   target  — told of a click ...
 *   action  — ... with this, the vault_row as sender
 *
 * Output:
 *   the panel, sized to its rows, not shown.
 */
static NSPanel *
make_panel(NSArray<NSDictionary *> *entries, vault_offer *offer, id target, SEL action)
{
    NSStackView *rows = [[NSStackView alloc] initWithFrame:NSZeroRect];
    rows.orientation = NSUserInterfaceLayoutOrientationVertical;
    rows.alignment   = NSLayoutAttributeLeading;
    rows.spacing     = browser_look_vault_gap;
    rows.edgeInsets  = NSEdgeInsetsMake(browser_look_vault_pad, browser_look_vault_pad, browser_look_vault_pad, browser_look_vault_pad);
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSDictionary *entry in entries) {
        if (rows.arrangedSubviews.count == browser_look_vault_rows) {
            break;
        }
        vault_row *row = [vault_row buttonWithTitle:entry_label(entry) image:shared_ui_symbol(@"key.fill", 0) target:target action:action];
        row.bordered      = NO;
        row.offer         = [offer offer_for_entry:entry];
        row.toolTip       = @"Fill from Vault";
        row.lineBreakMode = NSLineBreakByTruncatingTail;
        [row.widthAnchor constraintLessThanOrEqualToConstant:browser_look_vault_max_w].active = YES;
        [rows addArrangedSubview:row];
    }
    NSVisualEffectView *back = [[NSVisualEffectView alloc] initWithFrame:NSZeroRect];
    back.material            = NSVisualEffectMaterialMenu;
    back.state               = NSVisualEffectStateActive;
    back.wantsLayer          = YES;
    back.layer.cornerRadius  = browser_look_vault_radius;
    back.layer.masksToBounds = YES;
    [back addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.topAnchor constraintEqualToAnchor:back.topAnchor], [rows.bottomAnchor constraintEqualToAnchor:back.bottomAnchor],
        [rows.leadingAnchor constraintEqualToAnchor:back.leadingAnchor], [rows.trailingAnchor constraintEqualToAnchor:back.trailingAnchor]]];
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.opaque             = NO;
    panel.backgroundColor    = NSColor.clearColor;
    panel.hasShadow          = YES;
    panel.contentView        = back;
    [panel setContentSize:back.fittingSize];
    return panel;
}

/*
 * origin_text — a frame's origin as a page script spells location.origin.
 *
 * Inputs:
 *   origin — the frame's origin, as WebKit reported it
 *
 * Output:
 *   "https://host", with ":port" when it is not the protocol's default.
 */
static NSString *
origin_text(WKSecurityOrigin *origin)
{
    NSString *start = [NSString stringWithFormat:@"%@://%@", origin.protocol, origin.host];
    return origin.port == 0 ? start : [start stringByAppendingFormat:@":%ld", (long)origin.port];
}

/*
 * browser_vault_same_site — see vault.h.
 */
BOOL
browser_vault_same_site(NSString *a, NSString *b)
{
    a = a.lowercaseString;
    b = b.lowercaseString;
    if (a.length == 0 || b.length == 0) {
        return NO;
    }
    if ([a isEqualToString:b]) {
        return YES;
    }
    /* An IP address has no parent domains, though "0.1" ends "10.0.0.1";
     * WebKit gives an IPv6 one without its brackets. */
    for (NSString *host in @[a, b]) {
        if (isdigit([host characterAtIndex:host.length - 1]) || [host containsString:@":"]) {
            return NO;
        }
    }
    /* The longest domain both are, or are under, is the one that counts:
     * "com" for a.com and b.com, which nobody owns. */
    for (NSString *domain = a;;) {
        if ([b isEqualToString:domain] || [b hasSuffix:[@"." stringByAppendingString:domain]]) {
            return !vault_is_shared_suffix(domain.UTF8String);
        }
        NSRange dot = [domain rangeOfString:@"."];
        if (dot.location == NSNotFound) {
            return NO;
        }
        domain = [domain substringFromIndex:dot.location + 1];
    }
}

/* ── One tab ────────────────────────────────────────────────────────────── */

@interface browser_vault_tab ()
@property (nonatomic, strong) browser_vault *vault;
@property (nonatomic, weak)   WKWebView       *web_view;
@property (nonatomic, strong) NSPanel         *panel;
@property (nonatomic, assign) NSUInteger       turn;      /* counts offers: an answer to an older one is dropped */
@property (nonatomic, assign) NSPoint          at;        /* the field's lower-left corner in the web view */
@property (nonatomic, strong) WKFrameInfo     *focus_frame; /* the frame whose field of ours last took focus */
@end

@implementation browser_vault_tab

/*
 * init_with_vault:web_view: — see vault.h.
 */
- (instancetype)
init_with_vault:(browser_vault *)vault web_view:(WKWebView *)web_view
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _vault  = vault;
    _web_view = web_view;
    return self;
}

/*
 * dismiss — see vault.h.
 */
- (void)
dismiss
{
    self.turn++;
    [self.panel.parentWindow removeChildWindow:self.panel];
    [self.panel orderOut:nil];
    self.panel = nil;
}

/*
 * message:frame: — see vault.h.
 */
- (void)
message:(NSDictionary *)body frame:(WKFrameInfo *)frame
{
    [self dismiss];
    NSString *kind = body[@"kind"];
    if (!self.vault.enabled || !([kind isEqual:@"login"] || [kind isEqual:@"otp"])) {
        return;
    }
    self.focus_frame = frame;
    BOOL forced = [body[@"forced"] isEqual:@YES];
    if (!forced && ![body[@"empty"] isEqual:@YES]) {
        return;
    }
    /* The site asked about is the page's, as WebKit reports it: that is
     * the one the user sees and what an entry's URL is written for.  A
     * frame is served only when it is part of that site. */
    WKSecurityOrigin *origin = frame.securityOrigin;
    NSURL            *page   = self.web_view.URL;
    NSString         *note   = nil;
    if (![origin.protocol isEqualToString:@"https"] || ![page.scheme.lowercaseString isEqualToString:@"https"]) {
        note = @"Vault fills only pages opened over HTTPS";
    } else if (!frame.isMainFrame && !browser_vault_same_site(origin.host, page.host)) {
        note = [NSString stringWithFormat:@"Vault does not fill a frame from %@ on %@", origin.host, page.host];
    }
    vault_offer *offer = [[vault_offer alloc] init];
    offer.kind   = kind;
    offer.host   = frame.isMainFrame ? origin.host : page.host;
    offer.port   = frame.isMainFrame ? (origin.port != 0 ? origin.port : 443) : (page.port != nil ? page.port.integerValue : 443);
    offer.frame  = frame;
    offer.origin = origin_text(origin);
    NSUInteger turn = self.turn;
    __weak browser_vault_tab *weak_self = self;
    browser_autofill_locate(self.web_view, frame, body, ^(NSPoint at) {
        browser_vault_tab *tab = weak_self;
        if (tab == nil || tab.turn != turn) {
            return;
        }
        tab.at = at;
        if (note != nil) {
            if (forced) {
                [tab show_menu:@[] offer:nil note:note];
            }
            return;
        }
        [tab list_for:offer forced:forced];
    });
}

/*
 * list_for:forced: — ask Vault which entries are for the offer's site and
 * show them: in the panel for a field taking focus, in a menu for the
 * command, which also says why when there are none.
 *
 * Inputs:
 *   offer  — what is being offered for, its entry not yet chosen
 *   forced — whether the command asked
 */
- (void)
list_for:(vault_offer *)offer forced:(BOOL)forced
{
    NSUInteger turn = self.turn;
    __weak browser_vault_tab *weak_self = self;
    ask(@{ @"op": @"list", @"host": offer.host, @"port": @(offer.port) }, ^(NSDictionary *answer, NSString *error) {
        browser_vault_tab *tab = weak_self;
        if (tab == nil || tab.turn != turn) {
            return;
        }
        NSString *wanted = [offer.kind isEqualToString:@"otp"] ? @"otp" : @"password";
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
        for (NSDictionary *entry in answer[@"entries"]) {
            if ([entry[wanted] boolValue]) {
                [entries addObject:entry];
            }
        }
        if (!forced) {
            [tab show_panel:entries offer:offer];
            return;
        }
        NSString *none = [wanted isEqualToString:@"otp"] ? @"No Vault entry for %@ has a one-time code" : @"No Vault entry has the URL %@";
        [tab show_menu:entries offer:offer note:error ?: ([answer[@"locked"] boolValue] ? @"Vault is locked" : [NSString stringWithFormat:none, offer.host])];
    });
}

/*
 * show_panel:offer: — the suggestions under the field; nothing when there are
 * none or the tab is not the window in use.
 *
 * Inputs:
 *   entries — the entries
 *   offer   — what they are offered for
 */
- (void)
show_panel:(NSArray<NSDictionary *> *)entries offer:(vault_offer *)offer
{
    NSWindow *window = self.web_view.window;
    if (entries.count == 0 || !window.isKeyWindow) {
        return;
    }
    self.panel = make_panel(entries, offer, self, @selector(row_chosen:));
    NSPoint corner = [window convertPointToScreen:[self.web_view convertPoint:self.at toView:nil]];
    [self.panel setFrameTopLeftPoint:NSMakePoint(corner.x, corner.y - browser_look_vault_drop)];
    [window addChildWindow:self.panel ordered:NSWindowAbove];
}

/*
 * show_menu:offer:note: — the command's answer: the entries in a menu under the
 * field.
 *
 * Inputs:
 *   entries — the entries
 *   offer   — what they are offered for; nil when there are none
 *   note    — what to say instead when there are none
 */
- (void)
show_menu:(NSArray<NSDictionary *> *)entries offer:(vault_offer *)offer note:(NSString *)note
{
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    for (NSDictionary *entry in entries) {
        NSMenuItem *item = [menu addItemWithTitle:entry_label(entry) action:@selector(item_chosen:) keyEquivalent:@""];
        item.target            = self;
        item.image             = shared_ui_symbol(@"key.fill", 0);
        item.representedObject = [offer offer_for_entry:entry];
    }
    if (entries.count == 0) {
        [menu addItemWithTitle:note action:NULL keyEquivalent:@""].enabled = NO;
    }
    [menu popUpMenuPositioningItem:nil atLocation:self.at inView:self.web_view];
}

/*
 * row_chosen: — an entry was clicked in the panel.
 *
 * Inputs:
 *   sender — its row
 */
- (void)
row_chosen:(vault_row *)sender
{
    [self fill_offer:sender.offer];
}

/*
 * item_chosen: — an entry was chosen in the menu.
 *
 * Inputs:
 *   sender — its item
 */
- (void)
item_chosen:(NSMenuItem *)sender
{
    [self fill_offer:sender.representedObject];
}

/*
 * fill_offer: — fetch the chosen entry's values and put them in the field's
 * frame, if it is still the same site: the script compares the frame's
 * origin with the one the offer was made for at the moment it fills.
 *
 * Inputs:
 *   offer — the entry and what it was offered for
 */
- (void)
fill_offer:(vault_offer *)offer
{
    [self dismiss];
    __weak browser_vault_tab *weak_self = self;
    ask(@{ @"op": @"get", @"host": offer.host, @"port": @(offer.port), @"id": offer.entry_id, @"want": offer.kind },
        ^(NSDictionary *answer, NSString *error) {
        browser_vault_tab *tab = weak_self;
        if (answer == nil) {
            [tab show_menu:@[] offer:nil note:error];
            return;
        }
        [tab.web_view callAsyncJavaScript:@"return window.__browser_vault_fill(origin, values)"
                                arguments:@{ @"origin": offer.origin, @"values": answer } inFrame:offer.frame
                           inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
    });
}

/*
 * fill — see vault.h.
 */
- (void)
fill
{
    [self request_in:nil];
}

/*
 * request_in: — ask a frame's script to post its focused field, or its
 * first one of ours; when the page's focus is in a frame, ask the frame
 * whose field last took focus instead.  Says so when there is none.
 *
 * Inputs:
 *   frame — the frame; nil for the main frame
 */
- (void)
request_in:(WKFrameInfo *)frame
{
    __weak browser_vault_tab *weak_self = self;
    [self.web_view evaluateJavaScript:@"window.__browser_vault_request ? window.__browser_vault_request() : false" inFrame:frame
                       inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id found, NSError *error) {
        browser_vault_tab *tab = weak_self;
        if (tab == nil || [found isEqual:@YES]) {
            return;
        }
        WKFrameInfo *inner = tab.focus_frame;
        if (frame == nil && [found isEqual:@"frame"] && inner != nil && !inner.isMainFrame) {
            [tab request_in:inner];
            return;
        }
        tab.at = NSMakePoint(NSMidX(tab.web_view.bounds), NSMinY(tab.web_view.bounds));
        [tab show_menu:@[] offer:nil note:@"No sign-in or one-time code field on this page"];
    }];
}

@end
