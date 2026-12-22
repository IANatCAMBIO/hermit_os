/*
 * autofill.m — see autofill.h.
 */

#import "autofill.h"
#import "commands.h"
#import "ui_util.h"

#import <Security/Security.h>

NSString *const browser_autofill_changed = @"browser_autofill_changed";

/* The Keychain service card numbers are filed under; the account is the
 * card's id.                                                                */
static NSString *const keychain_service = @"io.camb.hermit.browser.card";

/* The field kinds the script recognises, as the HTML autocomplete tokens
 * they fill (the script's and values_for_*'s shared vocabulary).          */
static NSString *const kinds_address = @"name given-name family-name organization street-address address-line1"
                                        @" address-line2 address-level2 address-level1 postal-code country"
                                        @" country-name email tel";
static NSString *const kinds_card    = @"cc-number cc-name cc-exp cc-exp-month cc-exp-year cc-type";

/* The page script.  Field recognition: the autocomplete attribute's last
 * token when it is one of ours, else the field's name, id, placeholder,
 * aria-label and <label> text against a table of patterns.  Login fields
 * are never ours: a field whose autocomplete names a login token
 * (username, current-password, webauthn …) or any field of a sign-in form
 * (a password and at most one other text field) is left alone, so a sign-in
 * page's "Username or email" field opens no address menu that would take
 * the keystrokes typed into it (a password manager's auto-type).  A request is
 * posted once per form per document (a dismissed menu is not shown again
 * until the next load); window.__browser_autofill_request(kind) posts one
 * on demand for the Fill commands, and window.__browser_autofill_fill
 * writes values into the fields a request was for, dispatching the input
 * and change events frameworks listen for.  A request is for the visible
 * fields of one form: a page that hides more of them gets nothing it did
 * not show.  The fields are kept here, under a random name the page cannot
 * see, so an answer that comes after the page has gone fills nothing.  Its way of setting a field and
 * of gathering a field's names are there for Vault's script (vault.m)
 * as window.__browser_autofill_set and _hint.                             */
static NSString *const page_script =
    @"(function () {\n"
    @"  if (window.__browser_autofill_fill) { return; }\n"
    @"  var ADDRESS = 'name given-name family-name organization street-address address-line1 address-line2"
    @" address-level2 address-level1 postal-code country country-name email tel'.split(' ');\n"
    @"  var CARD = 'cc-number cc-name cc-exp cc-exp-month cc-exp-year cc-type'.split(' ');\n"
    @"  var PATTERNS = [\n"
    @"    ['cc-number', /card.?(number|no|num)|cc.?(number|num)|^cardnumber|^ccnum|^pan$|credit.?card/i],\n"
    @"    ['cc-exp-month', /exp.*month|cc.?month|^mm$|card.?month|expmonth/i],\n"
    @"    ['cc-exp-year', /exp.*year|cc.?year|^yy(yy)?$|card.?year|expyear/i],\n"
    @"    ['cc-exp', /exp(ir(y|ation|es))?.?(date)?$|cc.?exp|mm.?\\/.?yy/i],\n"
    @"    ['cc-name', /(card|cc).?(holder|name)|name.?on.?card|nameoncard/i],\n"
    @"    ['email', /e.?mail/i],\n"
    @"    ['tel', /phone|mobile|^tel|telephone/i],\n"
    @"    ['postal-code', /zip|post.?(al)?.?code|postcode/i],\n"
    @"    ['address-level1', /^state$|province|region|county|address.?level.?1/i],\n"
    @"    ['address-level2', /city|town|locality|address.?level.?2/i],\n"
    @"    ['country', /country/i],\n"
    @"    ['organization', /company|organi[sz]ation|employer/i],\n"
    @"    ['address-line2', /address.?(line)?.?2|apartment|suite|unit|addr2|address2/i],\n"
    @"    ['street-address', /street|address.?(line)?.?1|^addr(ess)?1?$|address/i],\n"
    @"    ['given-name', /first.?name|given.?name|forename|fname/i],\n"
    @"    ['family-name', /last.?name|family.?name|surname|lname/i],\n"
    @"    ['name', /^(full)?.?name$|your.?name|fullname|^name/i]\n"
    @"  ];\n"
    @"  function labelOf(el) {\n"
    @"    var t = '';\n"
    @"    if (el.labels) { for (var i = 0; i < el.labels.length; i++) { t += ' ' + el.labels[i].textContent; } }\n"
    @"    return t;\n"
    @"  }\n"
    @"  function hintOf(el) {\n"
    @"    return [el.name, el.id, el.placeholder, el.getAttribute('aria-label'), labelOf(el)].join(' | ');\n"
    @"  }\n"
    @"  var NOT_TEXT = ['hidden', 'password', 'submit', 'button', 'checkbox', 'radio', 'file', 'image', 'reset', 'search'];\n"
    @"  var LOGIN = ['username', 'current-password', 'new-password', 'one-time-code', 'webauthn'];\n"
    @"  function signInForm(form) {\n"
    @"    if (!form) { return false; }\n"
    @"    var all = form.querySelectorAll('input'), passwords = 0, others = 0;\n"
    @"    for (var i = 0; i < all.length; i++) {\n"
    @"      var t = (all[i].type || 'text').toLowerCase();\n"
    @"      if (t === 'password') { passwords++; } else if (NOT_TEXT.indexOf(t) < 0) { others++; }\n"
    @"    }\n"
    @"    return passwords > 0 && others <= 1;\n"
    @"  }\n"
    @"  function recognise(el) {\n"
    @"    if (!(el instanceof HTMLInputElement || el instanceof HTMLSelectElement)) { return null; }\n"
    @"    var type = (el.type || 'text').toLowerCase();\n"
    @"    if (NOT_TEXT.indexOf(type) >= 0) { return null; }\n"
    @"    var tokens = (el.getAttribute('autocomplete') || '').trim().toLowerCase().split(/\\s+/);\n"
    @"    for (var j = 0; j < tokens.length; j++) { if (LOGIN.indexOf(tokens[j]) >= 0) { return null; } }\n"
    @"    if (signInForm(el.form)) { return null; }\n"
    @"    var ac = tokens.pop();\n"
    @"    if (ac === 'off') { ac = ''; }\n"
    @"    if (ADDRESS.indexOf(ac) >= 0 || CARD.indexOf(ac) >= 0) { return ac; }\n"
    @"    if (type === 'email') { return 'email'; }\n"
    @"    if (type === 'tel') { return 'tel'; }\n"
    @"    var hint = hintOf(el);\n"
    @"    for (var i = 0; i < PATTERNS.length; i++) { if (PATTERNS[i][1].test(hint)) { return PATTERNS[i][0]; } }\n"
    @"    return null;\n"
    @"  }\n"
    @"  function kindOf(token) { return CARD.indexOf(token) >= 0 ? 'card' : 'address'; }\n"
    @"  function visible(el) {\n"
    @"    var r = el.getBoundingClientRect(), page = document.scrollingElement || document.documentElement;\n"
    @"    return r.width >= 8 && r.height >= 8\n"
    @"      && (!el.checkVisibility || el.checkVisibility({ opacityProperty: true, visibilityProperty: true }))\n"
    @"      && r.right + scrollX > 0 && r.bottom + scrollY > 0\n"
    @"      && r.left + scrollX < page.scrollWidth && r.top + scrollY < page.scrollHeight;\n"
    @"  }\n"
    @"  function fieldsOf(form, kind) {\n"
    @"    return Array.prototype.filter.call((form || document).querySelectorAll('input, select'), function (el) {\n"
    @"      var token = recognise(el);\n"
    @"      return token && kindOf(token) === kind && el.form === form && visible(el);\n"
    @"    });\n"
    @"  }\n"
    @"  var batches = {};\n"
    @"  var asked = [];\n"
    @"  function post(el, kind, forced) {\n"
    @"    var scope = el.form || document;\n"
    @"    if (!forced) { if (asked.indexOf(scope) >= 0) { return; } asked.push(scope); }\n"
    @"    var fields = fieldsOf(el.form, kind);\n"
    @"    if (!fields.length) { return; }\n"
    @"    var batch = Array.from(crypto.getRandomValues(new Uint32Array(4))).join('-');\n"
    @"    batches[batch] = fields;\n"
    @"    var r = el.getBoundingClientRect();\n"
    @"    window.webkit.messageHandlers.browser_autofill.postMessage({ kind: kind, batch: batch, tokens: fields.map(recognise),\n"
    @"      x: r.left, y: r.top, w: r.width, h: r.height, forced: !!forced });\n"
    @"  }\n"
    @"  document.addEventListener('focusin', function (e) {\n"
    @"    var el = e.target, token = recognise(el);\n"
    @"    if (token && !el.value) { post(el, kindOf(token), false); }\n"
    @"  }, true);\n"
    @"  window.__browser_autofill_request = function (kind) {\n"
    @"    var el = document.activeElement;\n"
    @"    if (!el || !recognise(el) || kindOf(recognise(el)) !== kind) {\n"
    @"      var all = document.querySelectorAll('input, select');\n"
    @"      el = null;\n"
    @"      for (var i = 0; i < all.length && !el; i++) { var t = recognise(all[i]); if (t && kindOf(t) === kind) { el = all[i]; } }\n"
    @"      if (!el) { return false; }\n"
    @"    }\n"
    @"    post(el, kind, true);\n"
    @"    return true;\n"
    @"  };\n"
    @"  function setValue(el, value) {\n"
    @"    if (el.tagName === 'SELECT') {\n"
    @"      var v = String(value).toLowerCase();\n"
    @"      for (var i = 0; i < el.options.length; i++) {\n"
    @"        var o = el.options[i];\n"
    @"        if (o.value.toLowerCase() === v || o.text.trim().toLowerCase() === v) { el.selectedIndex = i; break; }\n"
    @"      }\n"
    @"    } else {\n"
    @"      var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;\n"
    @"      setter.call(el, value);\n"
    @"    }\n"
    @"    el.dispatchEvent(new Event('input', { bubbles: true }));\n"
    @"    el.dispatchEvent(new Event('change', { bubbles: true }));\n"
    @"  }\n"
    @"  window.__browser_autofill_fill = function (values, batch) {\n"
    @"    var filled = 0;\n"
    @"    var all = batches[batch] || [];\n"
    @"    for (var i = 0; i < all.length; i++) {\n"
    @"      var el = all[i], token = recognise(el);\n"
    @"      if (!token || !visible(el)) { continue; }\n"
    @"      var value = values[token];\n"
    @"      if (el.tagName === 'SELECT' && token === 'cc-exp-year' && value) {\n"
    @"        var two = String(value).slice(-2);\n"
    @"        var found = false;\n"
    @"        for (var j = 0; j < el.options.length; j++) { if (el.options[j].value === String(value)) { found = true; } }\n"
    @"        if (!found) { value = two; }\n"
    @"      }\n"
    @"      if (value !== undefined && value !== '') { setValue(el, value); filled++; }\n"
    @"    }\n"
    @"    return filled;\n"
    @"  };\n"
    @"  window.__browser_autofill_set = setValue;\n"
    @"  window.__browser_autofill_hint = hintOf;\n"
    @"})();\n";

/*
 * field_point — a field's lower-left corner in the web view.
 *
 * Inputs:
 *   view — the web view
 *   body — "x", "y" and "h" in the main frame's viewport, CSS pixels; nil
 *          when the place is not known
 *
 * Output:
 *   the corner, or the middle of the view's top edge when that is not known
 *   or out of sight.
 */
static NSPoint
field_point(WKWebView *view, NSDictionary *body)
{
    CGFloat scale = view.pageZoom * view.magnification;
    NSPoint at    = NSMakePoint([body[@"x"] doubleValue] * scale, ([body[@"y"] doubleValue] + [body[@"h"] doubleValue]) * scale);
    return body != nil && NSPointInRect(at, view.bounds) ? at : NSMakePoint(NSMidX(view.bounds), NSMinY(view.bounds) + 2);
}

/* Where a frame's content starts in the page's viewport: its element's
 * box, inside border and padding.  Run in the main frame, client world.   */
static NSString *const frame_offset_script =
    @"var hits = Array.prototype.filter.call(document.querySelectorAll('iframe, frame'), function (f) {\n"
    @"  var u;\n"
    @"  try { u = new URL(f.src, document.baseURI); } catch (e) { return false; }\n"
    @"  return u.protocol === protocol + ':' && u.hostname === host && Number(u.port || 0) === port\n"
    @"    && f.getClientRects().length > 0;\n"
    @"});\n"
    @"if (hits.length !== 1) { return null; }\n"
    @"var f = hits[0], r = f.getBoundingClientRect(), style = getComputedStyle(f);\n"
    @"return { x: r.left + f.clientLeft + parseFloat(style.paddingLeft), y: r.top + f.clientTop + parseFloat(style.paddingTop) };\n";

/* browser_autofill_locate — see autofill.h.                                */
void
browser_autofill_locate(WKWebView *view, WKFrameInfo *frame, NSDictionary *body, void (^then)(NSPoint at))
{
    if (frame == nil || frame.isMainFrame) {
        then(field_point(view, body));
        return;
    }
    WKSecurityOrigin *origin = frame.securityOrigin;
    __weak WKWebView *weak_view = view;
    [view callAsyncJavaScript:frame_offset_script
                    arguments:@{ @"protocol": origin.protocol ?: @"", @"host": origin.host ?: @"", @"port": @(origin.port) }
                      inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id offset, NSError *error) {
        WKWebView *page = weak_view;
        if (page == nil) {
            return;
        }
        if (![offset isKindOfClass:NSDictionary.class]) {
            then(field_point(page, nil));
            return;
        }
        NSMutableDictionary *moved = [body mutableCopy];
        moved[@"x"] = @([body[@"x"] doubleValue] + [offset[@"x"] doubleValue]);
        moved[@"y"] = @([body[@"y"] doubleValue] + [offset[@"y"] doubleValue]);
        then(field_point(page, moved));
    }];
}

@interface browser_autofill ()
@property (nonatomic, assign) browser_store *store;
@property (nonatomic, copy)   void (^pending_fill)(NSString *script);   /* the menu's answer, until an item is chosen */
@end

@implementation browser_autofill

/*
 * init_with_store: — see autofill.h.
 */
- (instancetype)
init_with_store:(browser_store *)store
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store = store;
    char *flag = browser_store_setting(store, BROWSER_SETTING_AUTOFILL, "1");
    _enabled = strcmp(flag, "0") != 0;
    free(flag);
    return self;
}

/*
 * setEnabled: — the switch, remembered.
 *
 * Inputs:
 *   enabled — on or off
 */
- (void)
setEnabled:(BOOL)enabled
{
    _enabled = enabled;
    browser_store_set_setting(self.store, BROWSER_SETTING_AUTOFILL, enabled ? "1" : "0", NULL);
}

/*
 * user_script — see autofill.h.
 */
+ (WKUserScript *)
user_script
{
    return [[WKUserScript alloc] initWithSource:page_script injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                               forMainFrameOnly:NO inContentWorld:WKContentWorld.defaultClientWorld];
}

/*
 * request_script: — see autofill.h.
 */
+ (NSString *)
request_script:(browser_autofill_kind)kind
{
    return [NSString stringWithFormat:@"window.__browser_autofill_request && window.__browser_autofill_request('%@')",
                                      kind == browser_autofill_card ? @"card" : @"address"];
}

/*
 * join — the non-empty parts of a line, separated.
 *
 * Inputs:
 *   parts     — C strings, NULL or '' left out
 *   count     — how many
 *   separator — between them
 *
 * Output:
 *   the line.
 */
static NSString *
join(const char *const *parts, size_t count, NSString *separator)
{
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        if (parts[i] != NULL && parts[i][0] != '\0') {
            [kept addObject:browser_string(parts[i])];
        }
    }
    return [kept componentsJoinedByString:separator];
}

/*
 * address_summary: — see autofill.h.
 */
+ (NSString *)
address_summary:(const browser_address *)a
{
    const char *const name[] = { a->given_name, a->family_name };
    NSString *who = join(name, 2, @" ");
    if (who.length == 0) {
        who = browser_string(a->organization);
    }
    if (who.length == 0) {
        who = browser_string(a->email);
    }
    NSString *street = [browser_string(a->street) componentsSeparatedByString:@"\n"].firstObject ?: @"";
    const char *const rest[] = { who.UTF8String, street.UTF8String, a->city };
    return join(rest, 3, @", ");
}

/*
 * card_summary: — see autofill.h.
 */
+ (NSString *)
card_summary:(const browser_card *)c
{
    NSString *holder = browser_string(c->holder);
    return [NSString stringWithFormat:@"Card ending %s — %@%02d/%d", c->last4,
                                      holder.length > 0 ? [holder stringByAppendingString:@", "] : @"",
                                      c->exp_month, c->exp_year];
}

/*
 * values_for_address: — the autocomplete tokens an address fills.
 *
 * Inputs:
 *   a — the address
 *
 * Output:
 *   token → value.
 */
static NSDictionary<NSString *, NSString *> *
values_for_address(const browser_address *a)
{
    NSArray<NSString *> *lines = [browser_string(a->street) componentsSeparatedByString:@"\n"];
    const char *const name[] = { a->given_name, a->family_name };
    return @{
        @"name":           join(name, 2, @" "),
        @"given-name":     browser_string(a->given_name),
        @"family-name":    browser_string(a->family_name),
        @"organization":   browser_string(a->organization),
        @"street-address": [lines componentsJoinedByString:@", "],
        @"address-line1":  lines.firstObject ?: @"",
        @"address-line2":  lines.count > 1 ? [[lines subarrayWithRange:NSMakeRange(1, lines.count - 1)] componentsJoinedByString:@", "] : @"",
        @"address-level2": browser_string(a->city),
        @"address-level1": browser_string(a->region),
        @"postal-code":    browser_string(a->postal_code),
        @"country":        browser_string(a->country),
        @"country-name":   browser_string(a->country),
        @"email":          browser_string(a->email),
        @"tel":            browser_string(a->phone),
    };
}

/*
 * values_for_card: — the autocomplete tokens a card's record fills; the
 * number is added by the caller, from the Keychain, when it is needed.
 *
 * Inputs:
 *   c — the card
 *
 * Output:
 *   token → value.
 */
static NSDictionary<NSString *, NSString *> *
values_for_card(const browser_card *c)
{
    return @{
        @"cc-name":      browser_string(c->holder),
        @"cc-exp-month": [NSString stringWithFormat:@"%02d", c->exp_month],
        @"cc-exp-year":  [NSString stringWithFormat:@"%d", c->exp_year],
        @"cc-exp":       [NSString stringWithFormat:@"%02d/%02d", c->exp_month, c->exp_year % 100],
    };
}

/*
 * fill_script — the JavaScript that fills a request's fields with values.
 *
 * Inputs:
 *   values — token → value
 *   batch  — the request's name for its fields
 *
 * Output:
 *   the JavaScript.
 */
static NSString *
fill_script(NSDictionary<NSString *, NSString *> *values, NSString *batch)
{
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[values, batch] options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"window.__browser_autofill_fill && window.__browser_autofill_fill(...%@)", text];
}

/*
 * menu_for_request:encrypted:fill: — see autofill.h.
 */
- (NSMenu *)
menu_for_request:(NSDictionary *)body encrypted:(BOOL)encrypted fill:(void (^)(NSString *script))fill
{
    NSString *kind = [body[@"kind"] isKindOfClass:NSString.class] ? body[@"kind"] : nil;
    NSString *batch = [body[@"batch"] isKindOfClass:NSString.class] ? body[@"batch"] : nil;
    if (batch == nil || (![kind isEqualToString:@"address"] && ![kind isEqualToString:@"card"])) {
        return nil;
    }
    BOOL card = [kind isEqualToString:@"card"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    if (card) {
        browser_card_list list = { 0 };
        browser_store_cards(self.store, &list, NULL);
        if (!encrypted && list.count > 0) {
            NSMenuItem *warning = [menu addItemWithTitle:@"This page is not encrypted: others can read a card sent from it"
                                                  action:NULL keyEquivalent:@""];
            warning.enabled = NO;
            warning.image   = shared_ui_symbol(@"exclamationmark.triangle", 0);
        }
        for (size_t i = 0; i < list.count; i++) {
            NSMenuItem *item = [menu addItemWithTitle:[browser_autofill card_summary:&list.items[i]] action:@selector(fill_chosen:) keyEquivalent:@""];
            item.target = self;
            item.image  = shared_ui_symbol(@"creditcard", 0);
            /* The number comes out of the Keychain only when the card is
             * chosen, into a dictionary of the moment: the menu keeps the
             * other values, never the number. */
            int64_t id = list.items[i].id;
            NSDictionary<NSString *, NSString *> *values = values_for_card(&list.items[i]);
            item.representedObject = ^NSString *(void) {
                NSMutableDictionary<NSString *, NSString *> *with_number = [values mutableCopy];
                with_number[@"cc-number"] = [browser_autofill card_number:id] ?: @"";
                return fill_script(with_number, batch);
            };
        }
        browser_card_list_free(&list);
    } else {
        browser_address_list list = { 0 };
        browser_store_addresses(self.store, &list, NULL);
        for (size_t i = 0; i < list.count; i++) {
            NSMenuItem *item = [menu addItemWithTitle:[browser_autofill address_summary:&list.items[i]] action:@selector(fill_chosen:) keyEquivalent:@""];
            item.target = self;
            item.image  = shared_ui_symbol(@"person.crop.rectangle", 0);
            NSString *script = fill_script(values_for_address(&list.items[i]), batch);
            item.representedObject = ^NSString *(void) { return script; };
        }
        browser_address_list_free(&list);
    }
    if (menu.numberOfItems == 0) {
        NSMenuItem *none = [menu addItemWithTitle:card ? @"No saved cards" : @"No saved addresses" action:NULL keyEquivalent:@""];
        none.enabled = NO;
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *edit = shared_command_menu_item(@"settings", nil);
    edit.title = @"Edit Autofill…";
    [menu addItem:edit];
    self.pending_fill = fill;
    return menu;
}

/*
 * fill_chosen: — a menu item: run its fill script.
 *
 * Inputs:
 *   sender — the item; its representedObject makes the script
 */
- (void)
fill_chosen:(NSMenuItem *)sender
{
    NSString *(^make)(void) = sender.representedObject;
    void (^fill)(NSString *) = self.pending_fill;
    self.pending_fill = nil;
    if (make != nil && fill != nil) {
        fill(make());
    }
}

/* ── The Keychain ───────────────────────────────────────────────────────── */

/*
 * keychain_query — the attributes naming a card's item.
 *
 * Inputs:
 *   card — the card's id
 *
 * Output:
 *   the query dictionary.
 */
static NSMutableDictionary *
keychain_query(int64_t card)
{
    return [@{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: keychain_service,
        (__bridge id)kSecAttrAccount: [NSString stringWithFormat:@"%lld", (long long)card],
    } mutableCopy];
}

/*
 * card_number: — see autofill.h.
 */
+ (NSString *)
card_number:(int64_t)card
{
    NSMutableDictionary *query = keychain_query(card);
    query[(__bridge id)kSecReturnData] = @YES;
    query[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef data = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &data) != errSecSuccess || data == NULL) {
        return nil;
    }
    NSString *number = [[NSString alloc] initWithData:(__bridge_transfer NSData *)data encoding:NSUTF8StringEncoding];
    return number;
}

/*
 * set_card_number:for_card: — see autofill.h.
 */
+ (BOOL)
set_card_number:(NSString *)number for_card:(int64_t)card
{
    NSDictionary *values = @{
        (__bridge id)kSecValueData:      [number dataUsingEncoding:NSUTF8StringEncoding],
        (__bridge id)kSecAttrLabel:      [NSString stringWithFormat:@"Browser card ending %@", number.length >= 4 ? [number substringFromIndex:number.length - 4] : number],
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    };
    /* Changed in place, so a refusal leaves the number that is there. */
    NSMutableDictionary *item = keychain_query(card);
    OSStatus status = SecItemUpdate((__bridge CFDictionaryRef)item, (__bridge CFDictionaryRef)values);
    if (status == errSecItemNotFound) {
        [item addEntriesFromDictionary:values];
        status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    }
    return status == errSecSuccess;
}

/*
 * remove_card_number: — see autofill.h.
 */
+ (void)
remove_card_number:(int64_t)card
{
    SecItemDelete((__bridge CFDictionaryRef)keychain_query(card));
}

/*
 * card_number_valid: — see autofill.h.
 */
+ (NSString *)
card_number_valid:(NSString *)number
{
    NSString *digits = [[number componentsSeparatedByCharactersInSet:[NSCharacterSet.decimalDigitCharacterSet invertedSet]]
                        componentsJoinedByString:@""];
    NSString *stripped = [number stringByReplacingOccurrencesOfString:@" " withString:@""];
    stripped = [stripped stringByReplacingOccurrencesOfString:@"-" withString:@""];
    if (digits.length < 12 || digits.length > 19 || ![stripped isEqualToString:digits]) {
        return nil;
    }
    int sum = 0, alternate = 0;
    for (NSInteger i = (NSInteger)digits.length - 1; i >= 0; i--) {
        int d = [digits characterAtIndex:(NSUInteger)i] - '0';
        if (alternate) {
            d *= 2;
            if (d > 9) {
                d -= 9;
            }
        }
        sum += d;
        alternate = !alternate;
    }
    return sum % 10 == 0 ? digits : nil;
}

/* ── Firefox ────────────────────────────────────────────────────────────── */

/*
 * import_firefox_addresses:added:error: — see autofill.h.
 */
- (BOOL)
import_firefox_addresses:(NSString *)profile added:(NSUInteger *)added error:(NSString **)error
{
    *added = 0;
    *error = nil;
    NSString *path = [profile stringByAppendingPathComponent:@"autofill-profiles.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) {
        return YES;                                  /* Firefox saved none */
    }
    NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:NSDictionary.class] || ![root[@"addresses"] isKindOfClass:NSArray.class]) {
        *error = @"autofill-profiles.json is not in Firefox's shape";
        return NO;
    }
    browser_address_list existing = { 0 };
    browser_store_addresses(self.store, &existing, NULL);
    NSString *(^text)(NSDictionary *, NSString *) = ^NSString *(NSDictionary *record, NSString *key) {
        id value = record[key];
        return [value isKindOfClass:NSString.class] ? [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";
    };
    for (NSDictionary *record in root[@"addresses"]) {
        if (![record isKindOfClass:NSDictionary.class] || [record[@"deleted"] boolValue]) {
            continue;
        }
        NSString *given  = text(record, @"given-name");
        NSString *family = text(record, @"family-name");
        if (given.length == 0 && family.length == 0) {
            NSArray<NSString *> *parts = [text(record, @"name") componentsSeparatedByString:@" "];
            given  = parts.firstObject ?: @"";
            family = parts.count > 1 ? [[parts subarrayWithRange:NSMakeRange(1, parts.count - 1)] componentsJoinedByString:@" "] : @"";
        }
        NSString *street = text(record, @"street-address");
        NSString *postal = text(record, @"postal-code");
        BOOL dup = NO;
        for (size_t i = 0; i < existing.count && !dup; i++) {
            dup = [browser_string(existing.items[i].given_name) isEqualToString:given]
                  && [browser_string(existing.items[i].family_name) isEqualToString:family]
                  && [browser_string(existing.items[i].street) isEqualToString:street]
                  && [browser_string(existing.items[i].postal_code) isEqualToString:postal];
        }
        if (dup) {
            continue;
        }
        NSString *country = text(record, @"country");
        if (country.length == 0) {
            country = text(record, @"country-name");
        }
        browser_address a = {
            .given_name   = (char *)given.UTF8String,
            .family_name  = (char *)family.UTF8String,
            .organization = (char *)text(record, @"organization").UTF8String,
            .street       = (char *)street.UTF8String,
            .city         = (char *)text(record, @"address-level2").UTF8String,
            .region       = (char *)text(record, @"address-level1").UTF8String,
            .postal_code  = (char *)postal.UTF8String,
            .country      = (char *)country.UTF8String,
            .email        = (char *)text(record, @"email").UTF8String,
            .phone        = (char *)text(record, @"tel").UTF8String,
            .created_at   = [record[@"timeCreated"] isKindOfClass:NSNumber.class] ? [record[@"timeCreated"] longLongValue] / 1000 : time(NULL),
        };
        char *why = NULL;
        if (browser_store_address_add(self.store, &a, &why) < 0) {
            if (why != NULL) {                        /* an empty record is just skipped */
                free(why);
            }
            continue;
        }
        (*added)++;
    }
    browser_address_list_free(&existing);
    if (*added > 0) {
        [NSNotificationCenter.defaultCenter postNotificationName:browser_autofill_changed object:self];
    }
    return YES;
}

@end
