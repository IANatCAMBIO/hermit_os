/*
 * vault.m — see vault.h.
 */

#import "vault.h"
#import "autofill.h"
#import "ui_util.h"

#include "vault_protocol.h"
#include "shared_db.h"

#include <ctype.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

/* ── The page script ────────────────────────────────────────────────────── */

/* Stands in page_script for the button's icon, a PNG in base64.           */
#define ICON_MARK "@vault_icon@"

/* Which fields are ours.  A field is a one-time code's when its
 * autocomplete or its name and label say so; a sign-in field when it is the
 * one password of its form, the text field before that password, or a
 * user-name field standing alone on a sign-in page (the password follows on
 * the next).  New-password fields and forms with several passwords (signing
 * up, changing a password) are left alone.  A code split over boxes of one
 * character is filled a character to a box.  It runs in every frame: a
 * sign-in form is often a frame of the site's own (client.schwab.com's is
 * sws-gateway-nr.schwab.com).
 *
 * Each field of ours on an HTTPS page has a fill button: just right of it,
 * or inside its right end where the window ends or another control is in
 * the way.  A button is a host element in a closed shadow root, fixed over
 * the page beside the field, so it moves nothing in the page's layout; in
 * an open dialog it is the dialog's child, as everything outside one is
 * inert.  scan() finds the fields again after the page changes, at most
 * every SCAN_MS; place() moves the buttons on every scroll and resize.
 * Styles are set through the CSSOM, which a page's content security policy
 * does not stop.  Only a real click counts, and not on a button the page
 * has faded out: a script in the page can have nothing filled.
 *
 * A field of ours also posts 'focus' when it takes focus, so the command
 * knows which frame has the keyboard.  The command's request answers
 * 'frame' when the focus is in a frame.                                    */
static NSString *const page_script =
    @"(function () {\n"
    @"  if (window.__browser_vault_show) { window.__browser_vault_show(true); return; }\n"
    @"  var set_value = window.__browser_autofill_set, hint_of = window.__browser_autofill_hint;\n"
    @"  var TEXT = ['text', 'email', 'tel', 'number'];\n"
    @"  var CODE = /totp|(^|[^a-z])otp([^a-z]|$)|one.?time|2fa|mfa|two.?factor|(verification|authenticat\\w*).{0,12}code|enter.?code/i;\n"
    @"  var USER = /user.?(name|id)|login|log.?in|sign.?in|identifier/i;\n"
    @"  var SIGN_IN_PAGE = /log.?in|sign.?in|auth|sso|session/i;\n"
    @"  var TITLES = { username: 'Fill user name from Vault', password: 'Fill password from Vault', otp: 'Fill one-time code from Vault' };\n"
    @"  var ICON = '" ICON_MARK "', icon = null;\n"
    @"  var SIZE = 20, GAP = 4, SCAN_MS = 150;\n"
    @"  var target = null, shown = true, timer = 0, frame = 0, buttons = new Map();\n"
    @"  function type_of(el) { return (el.type || 'text').toLowerCase(); }\n"
    @"  function tokens_of(el) { return (el.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/); }\n"
    @"  function has(el, token) { return tokens_of(el).indexOf(token) >= 0; }\n"
    @"  function usable(el) {\n"
    @"    return el instanceof HTMLInputElement && !el.disabled && !el.readOnly && el.getClientRects().length > 0\n"
    @"      && (type_of(el) === 'password' || TEXT.indexOf(type_of(el)) >= 0);\n"
    @"  }\n"
    @"  function scope_of(el) { return el.form || document; }\n"
    @"  function fields_in(scope) { return Array.prototype.filter.call(scope.querySelectorAll('input'), usable); }\n"
    @"  function is_code(el) { return has(el, 'one-time-code') || (!has(el, 'current-password') && CODE.test(hint_of(el))); }\n"
    @"  function login_among(all) {\n"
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
    @"    return user || password ? { kind: 'login', username: user, password: password } : null;\n"
    @"  }\n"
    /* The fields of ours in a form, or outside any (the document): a list
     * of { el, field, target }, in the order the command prefers them. */
    @"  function ours_in(scope) {\n"
    @"    var codes = [], others = [], out = [];\n"
    @"    fields_in(scope).forEach(function (f) { (is_code(f) ? codes : others).push(f); });\n"
    @"    function add(el, field, t) { if (el && scope_of(el) === scope) { out.push({ el: el, field: field, target: t }); } }\n"
    @"    var login = login_among(others);\n"
    @"    if (login) { add(login.username, 'username', login); add(login.password, 'password', login); }\n"
    @"    var boxes = codes.filter(function (f) { return f.maxLength === 1; });\n"
    @"    codes.forEach(function (f) { add(f, 'otp', { kind: 'otp', boxes: f.maxLength === 1 ? boxes : [f] }); });\n"
    @"    return out;\n"
    @"  }\n"
    @"  function ours(el) {\n"
    @"    return usable(el) ? ours_in(scope_of(el)).filter(function (o) { return o.el === el; })[0] || null : null;\n"
    @"  }\n"
    @"  function all_ours() {\n"
    @"    var out = [];\n"
    @"    new Set(fields_in(document).map(scope_of)).forEach(function (scope) { out = out.concat(ours_in(scope)); });\n"
    @"    return out;\n"
    @"  }\n"
    /* field: the button's one field, or 'all' for the command. */
    @"  function post(kind, field, r) {\n"
    @"    window.webkit.messageHandlers." VAULT_HANDLER ".postMessage({ kind: kind, field: field,\n"
    @"      x: r.left, y: r.top, w: r.width, h: r.height });\n"
    @"  }\n"
    @"  function report_focus(el) { if (ours(el)) { post('focus', '', el.getBoundingClientRect()); } }\n"
    @"  function faded(el) {\n"
    @"    for (; el; el = el.parentElement) { if (Number(getComputedStyle(el).opacity) < 0.9) { return true; } }\n"
    @"    return false;\n"
    @"  }\n"
    /* Important, as the reset in make_button is, which keeps the page's own
     * rules off the host. */
    @"  function move(b) {\n"
    @"    b.host.style.setProperty('left', b.x + 'px', 'important');\n"
    @"    b.host.style.setProperty('top', b.y + 'px', 'important');\n"
    @"  }\n"
    /* Drawn, not an <img>: a page's content security policy may refuse one. */
    @"  function draw_icon(canvas) {\n"
    @"    icon = icon || createImageBitmap(new Blob([Uint8Array.from(atob(ICON), function (c) { return c.charCodeAt(0); })], { type: 'image/png' }));\n"
    @"    icon.then(function (image) {\n"
    @"      canvas.width = image.width;\n"
    @"      canvas.height = image.height;\n"
    @"      canvas.getContext('2d').drawImage(image, 0, 0);\n"
    @"    }, function () {});\n"
    @"  }\n"
    @"  function make_button(field) {\n"
    @"    var host = document.createElement('div'), button = document.createElement('button'), canvas = document.createElement('canvas');\n"
    @"    var made = { host: host, x: 0, y: 0, ours: null };\n"
    @"    host.style.cssText = 'all:initial!important;position:fixed!important;width:' + SIZE + 'px!important;height:' + SIZE\n"
    @"      + 'px!important;z-index:2147483647!important';\n"
    @"    button.type = 'button';\n"
    @"    button.tabIndex = -1;\n"
    @"    button.title = TITLES[field];\n"
    @"    button.setAttribute('aria-label', TITLES[field]);\n"
    @"    button.style.cssText = 'all:unset;display:block;width:100%;height:100%;cursor:pointer';\n"
    @"    canvas.style.cssText = 'display:block;width:100%;height:100%';\n"
    @"    draw_icon(canvas);\n"
    @"    button.appendChild(canvas);\n"
    @"    host.attachShadow({ mode: 'closed' }).appendChild(button);\n"
    @"    move(made);\n"
    /* The field keeps the focus, and a press is no click outside to a
     * dialog that closes on one. */
    @"    ['pointerdown', 'mousedown', 'pointerup', 'mouseup'].forEach(function (name) {\n"
    @"      button.addEventListener(name, function (e) { e.preventDefault(); e.stopPropagation(); });\n"
    @"    });\n"
    @"    button.addEventListener('click', function (e) {\n"
    @"      e.preventDefault();\n"
    @"      e.stopPropagation();\n"
    @"      if (!e.isTrusted || faded(host)) { return; }\n"
    @"      target = made.ours.target;\n"
    @"      post(target.kind, made.ours.field, host.getBoundingClientRect());\n"
    @"    });\n"
    @"    return made;\n"
    @"  }\n"
    /* A button's spot, or null while its field is out of sight: scrolled
     * away, clipped by what holds it, or faded out.  A moved ancestor (a
     * dialog with a transform) shifts what 'fixed' means, so a button is
     * moved by how far it is from where it should be. */
    @"  function spot_for(el) {\n"
    @"    var r = el.getBoundingClientRect(), y = r.top + r.height / 2, x = r.right + GAP;\n"
    @"    if (r.width < SIZE * 2 && !(el.maxLength === 1) || document.elementsFromPoint(r.right - GAP, y).indexOf(el) < 0 || faded(el)) { return null; }\n"
    @"    var taken = document.elementsFromPoint(x + SIZE / 2, y).some(function (e) { return e !== el && /^(INPUT|BUTTON|SELECT|A)$/.test(e.tagName); });\n"
    @"    if (taken || x + SIZE > document.documentElement.clientWidth) { x = r.right - SIZE - GAP; }\n"
    @"    return { x: x, y: y - SIZE / 2 };\n"
    @"  }\n"
    @"  function place() {\n"
    @"    frame = 0;\n"
    @"    buttons.forEach(function (b, el) {\n"
    @"      var spot = spot_for(el), r = b.host.getBoundingClientRect();\n"
    @"      b.host.style.setProperty('visibility', spot ? 'visible' : 'hidden', 'important');\n"
    @"      if (!spot) { return; }\n"
    @"      b.x += spot.x - r.left;\n"
    @"      b.y += spot.y - r.top;\n"
    @"      move(b);\n"
    @"    });\n"
    /* Our own changes are not the page's: without this every scan would
     * bring on the next. */
    @"    changes.takeRecords();\n"
    @"  }\n"
    @"  function scan() {\n"
    @"    timer = 0;\n"
    @"    var found = new Map();\n"
    @"    if (shown && window.origin.indexOf('https://') === 0) {\n"
    @"      all_ours().forEach(function (o) {\n"
    /* A split code has one button, after its last box. */
    @"        if (o.field !== 'otp' || o.target.boxes[o.target.boxes.length - 1] === o.el) { found.set(o.el, o); }\n"
    @"      });\n"
    @"    }\n"
    @"    buttons.forEach(function (b, el) {\n"
    @"      var o = found.get(el);\n"
    @"      if (!o || o.field !== b.ours.field) { b.host.remove(); sizes.unobserve(el); buttons.delete(el); }\n"
    @"    });\n"
    @"    found.forEach(function (o, el) {\n"
    @"      var b = buttons.get(el), parent = el.closest('dialog, [popover]') || document.documentElement;\n"
    @"      if (!b) { b = make_button(o.field); buttons.set(el, b); sizes.observe(el); }\n"
    @"      b.ours = o;\n"
    @"      if (b.host.parentNode !== parent) { parent.appendChild(b.host); }\n"
    @"    });\n"
    @"    place();\n"
    @"  }\n"
    @"  function scan_soon() { if (!timer) { timer = setTimeout(scan, SCAN_MS); } }\n"
    @"  function place_soon() { if (!frame && buttons.size) { frame = requestAnimationFrame(place); } }\n"
    @"  var changes = new MutationObserver(scan_soon), sizes = new ResizeObserver(place_soon);\n"
    @"  changes.observe(document, { childList: true, subtree: true, attributes: true,\n"
    @"    attributeFilter: ['type', 'class', 'style', 'hidden', 'disabled', 'readonly', 'autocomplete', 'open'] });\n"
    @"  sizes.observe(document.documentElement);\n"
    @"  window.addEventListener('scroll', place_soon, true);\n"
    @"  window.addEventListener('resize', place_soon);\n"
    @"  ['load', 'transitionend', 'animationend'].forEach(function (name) { window.addEventListener(name, scan_soon, true); });\n"
    @"  document.addEventListener('focusin', function (e) { report_focus(e.target); }, true);\n"
    @"  window.__browser_vault_show = function (on) { shown = on; scan(); };\n"
    @"  window.__browser_vault_request = function () {\n"
    @"    var el = document.activeElement;\n"
    @"    if (el && (el.tagName === 'IFRAME' || el.tagName === 'FRAME')) { return 'frame'; }\n"
    @"    var o = ours(el) || all_ours()[0];\n"
    @"    if (!o) { return false; }\n"
    @"    target = o.target;\n"
    @"    post(target.kind, 'all', o.el.getBoundingClientRect());\n"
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
    @"  report_focus(document.activeElement);\n"
    @"  scan();\n"
    @"})();\n";

/* Takes the fill buttons out of a frame that has the script, which stays
 * in it, idle; page_script run again brings them back.                    */
static NSString *const hide_script = @"window.__browser_vault_show && window.__browser_vault_show(false); 0";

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
    static NSString       *source;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL    *url  = [NSBundle.mainBundle URLForResource:@"vault_icon" withExtension:@"png"];
        NSString *icon = url != nil ? [[NSData dataWithContentsOfURL:url] base64EncodedStringWithOptions:0] : nil;
        source = [page_script stringByReplacingOccurrencesOfString:@ICON_MARK withString:icon ?: @""];
    });
    return [[WKUserScript alloc] initWithSource:source injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                               forMainFrameOnly:NO inContentWorld:WKContentWorld.defaultClientWorld];
}

@end

/*
 * vault_offer — what a set of entries was offered for.  Every menu item
 * carries its own, so one clicked after the page went elsewhere
 * still means the site it was offered on.
 */
@interface vault_offer : NSObject
@property (nonatomic, copy)   NSString *kind;     /* "login" or "otp" */
@property (nonatomic, copy)   NSString *field;    /* the one to fill: "username", "password" or "otp"; "all" for the command */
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
    offer.field    = self.field;
    offer.host     = self.host;
    offer.port     = self.port;
    offer.entry_id = entry[@"id"];
    offer.frame    = self.frame;
    offer.origin   = self.origin;
    return offer;
}

@end

/* ── One tab ────────────────────────────────────────────────────────────── */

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

@interface browser_vault_tab ()
@property (nonatomic, strong) browser_vault *vault;
@property (nonatomic, weak)   WKWebView       *web_view;
@property (nonatomic, assign) NSUInteger       turn;      /* counts offers: an answer to an older one is dropped */
@property (nonatomic, assign) NSPoint          at;        /* the button's or field's lower-left corner in the web view */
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
 * cancel — see vault.h.
 */
- (void)
cancel
{
    self.turn++;
}

/*
 * setting_changed — see vault.h.
 */
- (void)
setting_changed
{
    [self cancel];
    [self.web_view evaluateJavaScript:self.vault.enabled ? [browser_vault user_script].source : hide_script inFrame:nil
                       inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
}

/*
 * message:frame: — see vault.h.
 */
- (void)
message:(NSDictionary *)body frame:(WKFrameInfo *)frame
{
    if (!self.vault.enabled) {
        /* Switched off since this frame loaded; setting_changed reaches
         * only the main one. */
        [self.web_view evaluateJavaScript:hide_script inFrame:frame inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
        return;
    }
    self.focus_frame = frame;
    NSString *kind = body[@"kind"];
    if (!([kind isEqual:@"login"] || [kind isEqual:@"otp"])) {
        return;
    }
    [self cancel];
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
    offer.field  = body[@"field"];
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
            [tab show_menu:@[] offer:nil note:note];
            return;
        }
        [tab list_for:offer];
    });
}

/*
 * list_for: — ask Vault which entries are for the offer's site and have
 * what it wants.  A button with one entry to its name fills at once;
 * otherwise they are shown in a menu, which also says why when there are
 * none.
 *
 * Inputs:
 *   offer — what is being offered for, its entry not yet chosen
 */
- (void)
list_for:(vault_offer *)offer
{
    NSUInteger turn = self.turn;
    __weak browser_vault_tab *weak_self = self;
    ask(@{ @"op": @"list", @"host": offer.host, @"port": @(offer.port) }, ^(NSDictionary *answer, NSString *error) {
        browser_vault_tab *tab = weak_self;
        if (tab == nil || tab.turn != turn) {
            return;
        }
        BOOL otp = [offer.kind isEqualToString:@"otp"], username = [offer.field isEqual:@"username"];
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
        for (NSDictionary *entry in answer[@"entries"]) {
            if (username ? [entry[@"username"] length] > 0 : [entry[otp ? @"otp" : @"password"] boolValue]) {
                [entries addObject:entry];
            }
        }
        if (entries.count == 1 && ![offer.field isEqual:@"all"]) {
            [tab fill_offer:[offer offer_for_entry:entries.firstObject]];
            return;
        }
        NSString *none = otp ? @"No Vault entry for %@ has a one-time code"
                             : (username ? @"No Vault entry for %@ has a user name" : @"No Vault entry for %@ has a password");
        if ([answer[@"entries"] count] == 0) {
            none = @"No Vault entry has the URL %@";
        }
        [tab show_menu:entries offer:offer note:error ?: ([answer[@"locked"] boolValue] ? @"Vault is locked" : [NSString stringWithFormat:none, offer.host])];
    });
}

/*
 * show_menu:offer:note: — the entries in a menu under the button or field.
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
 * origin with the one the offer was made for at the moment it fills.  A
 * button's page is given the one value it asked for.
 *
 * Inputs:
 *   offer — the entry and what it was offered for
 */
- (void)
fill_offer:(vault_offer *)offer
{
    [self cancel];
    __weak browser_vault_tab *weak_self = self;
    ask(@{ @"op": @"get", @"host": offer.host, @"port": @(offer.port), @"id": offer.entry_id, @"want": offer.kind },
        ^(NSDictionary *answer, NSString *error) {
        browser_vault_tab *tab = weak_self;
        if (answer == nil) {
            [tab show_menu:@[] offer:nil note:error];
            return;
        }
        NSString     *value  = answer[offer.field];
        NSDictionary *values = [offer.field isEqual:@"all"] ? answer : (value != nil ? @{ offer.field: value } : @{});
        [tab.web_view callAsyncJavaScript:@"return window.__browser_vault_fill(origin, values)"
                                arguments:@{ @"origin": offer.origin, @"values": values } inFrame:offer.frame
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
