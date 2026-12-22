/*
 * control.m — see control.h.
 */

#import "control.h"
#import "browser_window.h"
#import "look.h"
#import "reader_mode.h"
#import "ui_util.h"

#include "browser_paths.h"
#include "downloads.h"
#include "http.h"
#include "identity.h"

#include <errno.h>
#include <libproc.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

NSString *const browser_console_handler = @"browser_console";
NSNotificationName const browser_control_log_changed = @"browser_control_log_changed";

/* The answer to one request: a status, a Content-Type and the body.         */
typedef void (^control_reply)(NSInteger status, NSString *type, NSData *body);

static NSString *const type_json = @"application/json";
static NSString *const type_text = @"text/plain; charset=utf-8";
static NSString *const type_html = @"text/html; charset=utf-8";

/*
 * control_request — one request, in Foundation terms, with what the route
 * resolved: the tab a /tabs/{id} route names, the row id of a /history or
 * /bookmarks one, the last path segment (the operation of an action).
 */
@interface control_request : NSObject
@property (nonatomic, copy)   NSString *method;
@property (nonatomic, copy)   NSString *path;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *query;
@property (nonatomic, strong) NSDictionary<NSString *, id> *body;      /* the JSON object sent, or nil */
@property (nonatomic, strong) browser_window *tab;
@property (nonatomic, assign) int64_t row_id;
@property (nonatomic, copy)   NSString *op;
@property (nonatomic, copy)   NSString *agent;    /* who sent it, as a tab's automation notice names it (client_identity) */
@property (nonatomic, strong) NSDate   *time;     /* when it arrived                                                     */
@end

@implementation control_request
@end

@interface browser_control_entry ()
@property (nonatomic, strong) NSDate    *time;
@property (nonatomic, copy)   NSString  *agent;
@property (nonatomic, copy)   NSString  *method;
@property (nonatomic, copy)   NSString  *path;
@property (nonatomic, assign) NSUInteger tab_id;
@property (nonatomic, assign) NSInteger  status;
@end

@implementation browser_control_entry

/*
 * log_line — see control.h.
 */
- (NSString *)
log_line
{
    static NSISO8601DateFormatter *format;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        format = [[NSISO8601DateFormatter alloc] init];
        format.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
        format.timeZone      = NSTimeZone.localTimeZone;
    });
    NSString *tab = self.tab_id > 0 ? [NSString stringWithFormat:@" (tab %lu)", (unsigned long)self.tab_id] : @"";
    return [NSString stringWithFormat:@"%@ %@: %@ %@ -> %ld%@", [format stringFromDate:self.time], self.agent,
            self.method, self.path, (long)self.status, tab];
}

@end

@interface browser_control ()
@property (nonatomic, weak)   browser_context *context;
@property (nonatomic, strong) dispatch_source_t source;     /* the listening socket's readability */
@property (nonatomic, copy)   NSString *socket_path;
@property (nonatomic, strong) NSMutableArray<browser_control_entry *> *log;   /* session_log */
@property (nonatomic, assign) NSUInteger shown_from;   /* log's first index shown_log has: Clear moves it to the end */
- (void)serve:(int)client;
- (void)note_request:(control_request *)req status:(NSInteger)status;
- (void)route:(control_request *)req then:(control_reply)done;
@end

/* The page-side script (the client world): the outline, and every action
 * by reference or selector.  One literal, read top to bottom.             */
static NSString *const control_script =
    @"(function () {\n"
    @"  if (window.__browser_control) { return; }\n"
    @"  var refs = [], ref_of = new Map();\n"
    @"  function ref_for(el) { var r = ref_of.get(el); if (r === undefined) { r = refs.push(el); ref_of.set(el, r); } return r; }\n"
    @"  function squeeze(s) { return (s || '').replace(/\\s+/g, ' ').trim(); }\n"
    @"  function clip(s, n) { s = squeeze(s); return s.length > n ? s.slice(0, n - 1) + '…' : s; }\n"
    @"  function hidden(el) {\n"
    @"    if (el.hidden || el.getAttribute('aria-hidden') === 'true') { return true; }\n"
    @"    var cs = getComputedStyle(el);\n"
    @"    return cs.display === 'none' || cs.visibility === 'hidden';\n"
    @"  }\n"
    @"  var SKIP = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, HEAD: 1, META: 1, LINK: 1, TITLE: 1, OPTION: 1, BR: 1, WBR: 1 };\n"
    @"  var SECTION = { NAV: 'nav', MAIN: 'main', HEADER: 'header', FOOTER: 'footer', SECTION: 'section', ARTICLE: 'article',\n"
    @"    ASIDE: 'aside', FORM: 'form', UL: 'list', OL: 'list', LI: 'listitem', TABLE: 'table', TR: 'row', DIALOG: 'dialog',\n"
    @"    DETAILS: 'details', FIELDSET: 'group', BLOCKQUOTE: 'quote', PRE: 'pre' };\n"
    @"  var INTERACTIVE = /^(link|button|checkbox|radio|slider|textbox|searchbox|combobox|listbox|option|tab|menuitem|menuitemcheckbox|menuitemradio|switch|spinbutton|treeitem|clickable|file)$/;\n"
    @"  var LEAF = /^(img|heading|iframe|video|audio)$/;\n"
    @"  function role_of(el) {\n"
    @"    var tag = el.tagName, type = (el.getAttribute('type') || 'text').toLowerCase(), r = el.getAttribute('role');\n"
    @"    if (r) { return r.split(' ')[0].toLowerCase(); }\n"
    @"    if (tag === 'A') { return el.hasAttribute('href') ? 'link' : ''; }\n"
    @"    if (tag === 'BUTTON' || tag === 'SUMMARY') { return 'button'; }\n"
    @"    if (tag === 'INPUT') {\n"
    @"      if (type === 'hidden') { return 'skip'; }\n"
    @"      if (type === 'button' || type === 'submit' || type === 'reset' || type === 'image') { return 'button'; }\n"
    @"      if (type === 'checkbox') { return 'checkbox'; }\n"
    @"      if (type === 'radio') { return 'radio'; }\n"
    @"      if (type === 'range') { return 'slider'; }\n"
    @"      if (type === 'file') { return 'file'; }\n"
    @"      return 'textbox';\n"
    @"    }\n"
    @"    if (tag === 'TEXTAREA') { return 'textbox'; }\n"
    @"    if (tag === 'SELECT') { return 'combobox'; }\n"
    @"    if (tag === 'IMG' || tag === 'svg') { return 'img'; }\n"
    @"    if (tag === 'IFRAME' || tag === 'FRAME') { return 'iframe'; }\n"
    @"    if (tag === 'VIDEO' || tag === 'AUDIO') { return tag.toLowerCase(); }\n"
    @"    if (/^H[1-6]$/.test(tag)) { return 'heading'; }\n"
    @"    if (el.isContentEditable && !(el.parentElement && el.parentElement.isContentEditable)) { return 'textbox'; }\n"
    @"    if (el.hasAttribute('onclick') || (el.hasAttribute('tabindex') && el.tabIndex >= 0)) { return 'clickable'; }\n"
    @"    return '';\n"
    @"  }\n"
    @"  function labelled_by(el) {\n"
    @"    var ids = el.getAttribute('aria-labelledby');\n"
    @"    if (!ids) { return ''; }\n"
    @"    return ids.split(/\\s+/).map(function (id) { var t = document.getElementById(id); return t ? t.textContent : ''; }).join(' ');\n"
    @"  }\n"
    @"  function name_of(el, role) {\n"
    @"    var n = el.getAttribute('aria-label') || labelled_by(el) || el.getAttribute('alt') || el.getAttribute('title');\n"
    @"    if (!n && el.labels && el.labels.length) { n = el.labels[0].textContent; }\n"
    @"    if (!n) { n = el.getAttribute('placeholder'); }\n"
    @"    if (!n && el.tagName === 'INPUT' && role === 'button') { n = el.value; }\n"
    @"    if (!n && role !== 'textbox' && role !== 'combobox' && role !== 'img' && role !== 'iframe') { n = el.textContent; }\n"
    @"    return clip(n, 200);\n"
    @"  }\n"
    @"  function attrs(el, role) {\n"
    @"    var a = {};\n"
    @"    if (role === 'heading') { a.level = parseInt(el.getAttribute('aria-level') || el.tagName.slice(1), 10) || 1; }\n"
    @"    if (role === 'link') { a.href = clip(el.href, 300); }\n"
    @"    if (role === 'img' && el.tagName === 'IMG') { a.src = clip(el.currentSrc || el.src, 300); }\n"
    @"    if (role === 'iframe') { a.src = clip(el.src, 300); }\n"
    @"    if (role === 'textbox' || role === 'searchbox' || role === 'spinbutton') {\n"
    @"      var type = (el.getAttribute('type') || 'text').toLowerCase();\n"
    @"      if (type !== 'text') { a.type = type; }\n"
    @"      var v = el.tagName === 'INPUT' || el.tagName === 'TEXTAREA' ? el.value : el.textContent;\n"
    @"      a.value = type === 'password' ? (v ? '•••' : '') : clip(v, 200);\n"
    @"    }\n"
    @"    if (role === 'checkbox' || role === 'radio' || role === 'switch' || role === 'menuitemcheckbox') {\n"
    @"      a.checked = el.checked !== undefined ? !!el.checked : el.getAttribute('aria-checked') === 'true';\n"
    @"    }\n"
    @"    if (role === 'combobox' && el.tagName === 'SELECT') {\n"
    @"      var o = el.selectedOptions[0];\n"
    @"      a.value = o ? clip(o.textContent, 100) : '';\n"
    @"      a.options = Array.prototype.slice.call(el.options, 0, 30).map(function (x) { return clip(x.textContent, 60); });\n"
    @"    }\n"
    @"    if (role === 'slider') { a.value = el.value; }\n"
    @"    if (el.disabled || el.getAttribute('aria-disabled') === 'true') { a.disabled = true; }\n"
    @"    return a;\n"
    @"  }\n"
    @"  var PLAIN = 'a[href],button,input,select,textarea,img,svg,iframe,frame,video,audio,summary,[role],[onclick],[tabindex],'\n"
    @"    + '[contenteditable],nav,main,header,footer,section,article,aside,form,ul,ol,table,dialog,details,fieldset,'\n"
    @"    + 'h1,h2,h3,h4,h5,h6,blockquote,pre';\n"
    @"  function outline(cmd) {\n"
    @"    var root = cmd.selector ? document.querySelector(cmd.selector) : document.body;\n"
    @"    if (!root) { return { ok: false, error: 'no element matches ' + cmd.selector }; }\n"
    @"    var nodes = [], size = 0, max = cmd.max || 200000, truncated = false;\n"
    @"    function push(node) {\n"
    @"      if (truncated) { return; }\n"
    @"      size += (node.name || '').length + (node.href || '').length + (node.src || '').length + (node.value || '').length + 20;\n"
    @"      if (size > max) { truncated = true; return; }\n"
    @"      var last = nodes[nodes.length - 1];\n"
    @"      if (node.role === 'text' && last && last.role === 'text' && last.depth === node.depth) {\n"
    @"        last.name = clip(last.name + ' ' + node.name, 2000);\n"
    @"        return;\n"
    @"      }\n"
    @"      nodes.push(node);\n"
    @"    }\n"
    @"    function plain_text(el, role, depth) {\n"
    @"      var t = squeeze(el.textContent);\n"
    @"      if (t) { push({ role: role, name: clip(t, 2000), depth: depth }); }\n"
    @"    }\n"
    @"    function walk(node, depth) {\n"
    @"      var children = node.childNodes;\n"
    @"      for (var i = 0; i < children.length && !truncated; i++) {\n"
    @"        var c = children[i];\n"
    @"        if (c.nodeType === 3) {\n"
    @"          var t = squeeze(c.data);\n"
    @"          if (t && !cmd.interactive) { push({ role: 'text', name: clip(t, 2000), depth: depth }); }\n"
    @"          continue;\n"
    @"        }\n"
    @"        if (c.nodeType !== 1 || SKIP[c.tagName] || hidden(c)) { continue; }\n"
    @"        var role = role_of(c);\n"
    @"        if (role === 'skip') { continue; }\n"
    @"        if (role) {\n"
    @"          var n = { role: role, name: name_of(c, role), depth: depth };\n"
    @"          if (INTERACTIVE.test(role)) { n.ref = ref_for(c); }\n"
    @"          Object.assign(n, attrs(c, role));\n"
    @"          var container = !INTERACTIVE.test(role) && !LEAF.test(role) || role === 'clickable';\n"
    @"          if (cmd.interactive) {\n"
    @"            if (n.ref) { push(n); }\n"
    @"            if (container) { walk(c, depth); }\n"
    @"            continue;\n"
    @"          }\n"
    @"          if (role === 'img' && !n.name && !n.src) { continue; }\n"
    @"          push(n);\n"
    @"          if (container) { walk(c, depth + 1); }\n"
    @"          continue;\n"
    @"        }\n"
    @"        var section = SECTION[c.tagName];\n"
    @"        if (cmd.interactive) { walk(c, depth); continue; }\n"
    @"        if (!c.querySelector(PLAIN)) { plain_text(c, section || 'text', depth); continue; }\n"
    @"        if (section) { push({ role: section, depth: depth }); }\n"
    @"        walk(c, depth + (section ? 1 : 0));\n"
    @"      }\n"
    @"    }\n"
    @"    walk(root, 0);\n"
    @"    var lines = nodes.map(function (n) {\n"
    @"      var s = '  '.repeat(n.depth) + '- ' + n.role;\n"
    @"      if (n.ref) { s += ' @' + n.ref; }\n"
    @"      if (n.name) { s += ' ' + JSON.stringify(n.name); }\n"
    @"      ['level', 'type', 'value', 'checked', 'disabled', 'href', 'src'].forEach(function (k) {\n"
    @"        if (n[k] !== undefined) { s += ' ' + k + '=' + (typeof n[k] === 'string' ? JSON.stringify(n[k]) : n[k]); }\n"
    @"      });\n"
    @"      if (n.options) { s += ' options=' + JSON.stringify(n.options); }\n"
    @"      return s;\n"
    @"    });\n"
    @"    return { ok: true, text: lines.join('\\n'), nodes: nodes, truncated: truncated, url: location.href, title: document.title };\n"
    @"  }\n"
    @"  function target(cmd) {\n"
    @"    if (cmd.ref) {\n"
    @"      var el = refs[cmd.ref - 1];\n"
    @"      if (!el) { return { error: 'no element @' + cmd.ref + ': take an outline first' }; }\n"
    @"      if (!el.isConnected) { return { error: '@' + cmd.ref + ' is no longer in the page: take a new outline' }; }\n"
    @"      return { el: el };\n"
    @"    }\n"
    @"    if (cmd.selector) {\n"
    @"      var found = document.querySelector(cmd.selector);\n"
    @"      return found ? { el: found } : { error: 'no element matches ' + cmd.selector };\n"
    @"    }\n"
    @"    return { error: 'ref or selector required' };\n"
    @"  }\n"
    @"  function fire(el, type, init) {\n"
    @"    var E = /^key/.test(type) ? KeyboardEvent : /^pointer/.test(type) ? PointerEvent : /^(mouse|click|dblclick)/.test(type) ? MouseEvent\n"
    @"      : type === 'input' ? InputEvent : Event;\n"
    @"    return el.dispatchEvent(new E(type, Object.assign({ bubbles: true, cancelable: true, composed: true, view: window }, init || {})));\n"
    @"  }\n"
    @"  function centre(el) { var r = el.getBoundingClientRect(); return { clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 }; }\n"
    @"  function click(cmd) {\n"
    @"    var t = target(cmd);\n"
    @"    if (t.error) { return { ok: false, error: t.error }; }\n"
    @"    var el = t.el, count = cmd.count || 1;\n"
    @"    el.scrollIntoView({ block: 'center', inline: 'nearest' });\n"
    @"    var at = centre(el);\n"
    @"    if (el.focus) { el.focus(); }\n"
    @"    fire(el, 'pointerdown', at);\n"
    @"    fire(el, 'mousedown', Object.assign({ button: 0, buttons: 1 }, at));\n"
    @"    fire(el, 'pointerup', at);\n"
    @"    fire(el, 'mouseup', Object.assign({ button: 0 }, at));\n"
    @"    if (typeof el.click === 'function') { el.click(); } else { fire(el, 'click', at); }\n"
    @"    if (count === 2) { fire(el, 'dblclick', Object.assign({ detail: 2 }, at)); }\n"
    @"    return { ok: true, name: name_of(el, role_of(el)) };\n"
    @"  }\n"
    @"  function set_value(el, text) {\n"
    @"    var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : el.tagName === 'SELECT' ? HTMLSelectElement.prototype : HTMLInputElement.prototype;\n"
    @"    var d = Object.getOwnPropertyDescriptor(proto, 'value');\n"
    @"    if (d && d.set) { d.set.call(el, text); } else { el.value = text; }\n"
    @"  }\n"
    @"  var KEYS = { Enter: 13, Tab: 9, Escape: 27, Backspace: 8, Delete: 46, ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39,\n"
    @"    Home: 36, End: 35, PageUp: 33, PageDown: 34, ' ': 32 };\n"
    @"  function press_key(el, key) {\n"
    @"    var code = KEYS[key] || (key.length === 1 ? key.toUpperCase().charCodeAt(0) : 0);\n"
    @"    var init = { key: key, code: KEYS[key] ? (key === ' ' ? 'Space' : key) : 'Key' + key.toUpperCase(), keyCode: code, which: code };\n"
    @"    var go = fire(el, 'keydown', init);\n"
    @"    if (go && key.length === 1) {\n"
    @"      fire(el, 'keypress', init);\n"
    @"      if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') { set_value(el, el.value + key); fire(el, 'input', { inputType: 'insertText', data: key }); }\n"
    @"    }\n"
    @"    fire(el, 'keyup', init);\n"
    @"    if (go && key === 'Enter' && el.tagName === 'INPUT' && el.form) {\n"
    @"      if (el.form.requestSubmit) { el.form.requestSubmit(); } else { el.form.submit(); }\n"
    @"    }\n"
    @"    return go;\n"
    @"  }\n"
    @"  function type(cmd) {\n"
    @"    var t = target(cmd);\n"
    @"    if (t.error) { return { ok: false, error: t.error }; }\n"
    @"    var el = t.el, text = cmd.text === undefined ? '' : String(cmd.text);\n"
    @"    el.scrollIntoView({ block: 'center' });\n"
    @"    if (el.focus) { el.focus(); }\n"
    @"    if (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA') {\n"
    @"      set_value(el, cmd.clear === false ? el.value + text : text);\n"
    @"      fire(el, 'input', { inputType: 'insertText', data: text });\n"
    @"      fire(el, 'change');\n"
    @"    } else if (el.isContentEditable) {\n"
    @"      if (cmd.clear !== false) { el.textContent = ''; }\n"
    @"      if (!document.execCommand('insertText', false, text)) { el.textContent += text; }\n"
    @"      fire(el, 'input', { inputType: 'insertText', data: text });\n"
    @"    } else {\n"
    @"      return { ok: false, error: 'not a field' };\n"
    @"    }\n"
    @"    if (cmd.submit) { press_key(el, 'Enter'); }\n"
    @"    return { ok: true, value: el.value !== undefined ? clip(el.value, 200) : clip(el.textContent, 200) };\n"
    @"  }\n"
    @"  function press(cmd) {\n"
    @"    var el = document.activeElement || document.body;\n"
    @"    if (cmd.ref || cmd.selector) {\n"
    @"      var t = target(cmd);\n"
    @"      if (t.error) { return { ok: false, error: t.error }; }\n"
    @"      el = t.el;\n"
    @"      if (el.focus) { el.focus(); }\n"
    @"    }\n"
    @"    if (!cmd.key) { return { ok: false, error: 'key required' }; }\n"
    @"    return { ok: true, default_prevented: !press_key(el, String(cmd.key)) };\n"
    @"  }\n"
    @"  function select(cmd) {\n"
    @"    var t = target(cmd);\n"
    @"    if (t.error) { return { ok: false, error: t.error }; }\n"
    @"    var el = t.el;\n"
    @"    if (el.tagName !== 'SELECT') { return { ok: false, error: 'not a select' }; }\n"
    @"    var want = cmd.value !== undefined ? String(cmd.value) : null, label = cmd.label !== undefined ? squeeze(String(cmd.label)) : null, hit = null;\n"
    @"    for (var i = 0; i < el.options.length && !hit; i++) {\n"
    @"      var o = el.options[i];\n"
    @"      if ((want !== null && o.value === want) || (label !== null && squeeze(o.textContent) === label)) { hit = o; }\n"
    @"    }\n"
    @"    if (!hit) { return { ok: false, error: 'no such option' }; }\n"
    @"    set_value(el, hit.value);\n"
    @"    fire(el, 'input');\n"
    @"    fire(el, 'change');\n"
    @"    return { ok: true, value: hit.value, label: squeeze(hit.textContent) };\n"
    @"  }\n"
    @"  function scroll(cmd) {\n"
    @"    if (cmd.ref || cmd.selector) {\n"
    @"      var t = target(cmd);\n"
    @"      if (t.error) { return { ok: false, error: t.error }; }\n"
    @"      t.el.scrollIntoView({ block: cmd.block || 'center' });\n"
    @"    } else if (cmd.to === 'top') {\n"
    @"      window.scrollTo(0, 0);\n"
    @"    } else if (cmd.to === 'bottom') {\n"
    @"      window.scrollTo(0, document.documentElement.scrollHeight);\n"
    @"    } else {\n"
    @"      window.scrollBy(cmd.x || 0, cmd.y === undefined ? window.innerHeight * 0.8 : cmd.y);\n"
    @"    }\n"
    @"    return { ok: true, x: window.scrollX, y: window.scrollY, height: document.documentElement.scrollHeight, viewport: window.innerHeight };\n"
    @"  }\n"
    @"  function rect(cmd) {\n"
    @"    var t = target(cmd);\n"
    @"    if (t.error) { return { ok: false, error: t.error }; }\n"
    @"    t.el.scrollIntoView({ block: 'center', inline: 'nearest' });\n"
    @"    var r = t.el.getBoundingClientRect();\n"
    @"    return { ok: true, x: r.left, y: r.top, width: r.width, height: r.height };\n"
    @"  }\n"
    @"  window.__browser_control = {\n"
    @"    act: function (cmd) {\n"
    @"      try {\n"
    @"        switch (cmd.op) {\n"
    @"        case 'outline': return outline(cmd);\n"
    @"        case 'click': return click(cmd);\n"
    @"        case 'type': return type(cmd);\n"
    @"        case 'press': return press(cmd);\n"
    @"        case 'select': return select(cmd);\n"
    @"        case 'scroll': return scroll(cmd);\n"
    @"        case 'rect': return rect(cmd);\n"
    @"        case 'text': return { ok: true, text: document.body ? document.body.innerText : '' };\n"
    @"        default: return { ok: false, error: 'unknown op ' + cmd.op };\n"
    @"        }\n"
    @"      } catch (e) {\n"
    @"        return { ok: false, error: String(e && e.message || e) };\n"
    @"      }\n"
    @"    },\n"
    @"    fetch_bytes: function (url) {\n"
    @"      return fetch(url, { credentials: 'include' }).then(function (r) {\n"
    @"        return r.arrayBuffer().then(function (buf) {\n"
    @"          var bytes = new Uint8Array(buf), s = '';\n"
    @"          for (var i = 0; i < bytes.length; i += 0x8000) { s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000)); }\n"
    @"          return { ok: true, status: r.status, type: r.headers.get('content-type') || 'application/octet-stream', base64: btoa(s) };\n"
    @"        });\n"
    @"      }).catch(function (e) { return { ok: false, error: String(e && e.message || e) }; });\n"
    @"    }\n"
    @"  };\n"
    @"})();\n";
/* The console script (the page's world, the main frame): the page's
 * console lines and uncaught errors, posted to the window.  Not in
 * subframes: ad and embed iframes log heavily, and each line costs a
 * JSON.stringify and a message to the app.                                 */
static NSString *const console_script =
    @"(function () {\n"
    @"  if (window.__browser_console_hooked) { return; }\n"
    @"  window.__browser_console_hooked = true;\n"
    @"  function post(level, text, source, line) {\n"
    @"    try { window.webkit.messageHandlers.browser_console.postMessage({ level: level, text: String(text).slice(0, 4000), source: source || '', line: line || 0 }); } catch (e) {}\n"
    @"  }\n"
    @"  function format(args) {\n"
    @"    return Array.prototype.map.call(args, function (a) {\n"
    @"      if (typeof a === 'string') { return a; }\n"
    @"      try { return JSON.stringify(a); } catch (e) { return String(a); }\n"
    @"    }).join(' ');\n"
    @"  }\n"
    @"  ['log', 'info', 'warn', 'error', 'debug'].forEach(function (level) {\n"
    @"    var original = console[level];\n"
    @"    console[level] = function () { post(level, format(arguments)); return original.apply(console, arguments); };\n"
    @"  });\n"
    @"  window.addEventListener('error', function (e) { post('error', e.message, e.filename, e.lineno); }, true);\n"
    @"  window.addEventListener('unhandledrejection', function (e) { post('error', 'Unhandled promise rejection: ' + (e.reason && e.reason.message || e.reason)); });\n"
    @"})();\n";
/* ── Answers ────────────────────────────────────────────────────────────── */

/*
 * json_data — an object as JSON bytes, keys sorted, a newline at the end.
 *
 * Inputs:
 *   object — a dictionary or array of JSON-safe values
 *
 * Output:
 *   the bytes.
 */
static NSData *
json_data(id object)
{
    NSMutableData *out = [NSMutableData dataWithData:
        [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys error:NULL] ?: [NSData data]];
    [out appendBytes:"\n" length:1];
    return out;
}

/*
 * json_safe — a value as JSON can carry it: nil becomes null, anything
 * JSON cannot hold (a date, say) its description.
 *
 * Inputs:
 *   value — the value, nil allowed
 *
 * Output:
 *   a JSON-safe value.
 */
static id
json_safe(id value)
{
    if (value == nil) {
        return NSNull.null;
    }
    return [NSJSONSerialization isValidJSONObject:@[value]] ? value : [value description];
}

/*
 * reply_json — answer with an object.
 */
static void
reply_json(control_reply done, NSInteger status, id object)
{
    done(status, type_json, json_data(object));
}

/*
 * reply_error — answer with {"error": message}.
 */
static void
reply_error(control_reply done, NSInteger status, NSString *message)
{
    reply_json(done, status, @{ @"error": message ?: @"failed" });
}

/*
 * reply_text — answer 200 with text of a type.
 */
static void
reply_text(control_reply done, NSString *type, NSString *text)
{
    done(200, type, [text ?: @"" dataUsingEncoding:NSUTF8StringEncoding]);
}

/*
 * js_error — what a JavaScript evaluation's error says: the exception's
 * message when there was one, else WebKit's description.
 *
 * Inputs:
 *   error — the error, nil allowed
 *
 * Output:
 *   the text, or nil for no error.
 */
static NSString *
js_error(NSError *error)
{
    if (error == nil) {
        return nil;
    }
    NSString *message = error.userInfo[@"WKJavaScriptExceptionMessage"];
    return [message isKindOfClass:NSString.class] ? message : error.localizedDescription;
}

/* ── Parameters ─────────────────────────────────────────────────────────── */

/*
 * param — a parameter from the body, else the query string.
 *
 * Inputs:
 *   req — the request
 *   key — the parameter
 *
 * Output:
 *   the body's value (any JSON type), the query's string, or nil.
 */
static id
param(control_request *req, NSString *key)
{
    return req.body[key] ?: req.query[key];
}

/*
 * param_string — a string parameter.
 *
 * Output:
 *   the string, or nil when absent or not a string.
 */
static NSString *
param_string(control_request *req, NSString *key)
{
    id value = param(req, key);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

/*
 * param_bool — a boolean parameter: JSON true/false, or the strings
 * 1/0, true/false, yes/no.
 *
 * Output:
 *   the value, or `fallback` when absent.
 */
static BOOL
param_bool(control_request *req, NSString *key, BOOL fallback)
{
    id value = param(req, key);
    if ([value isKindOfClass:NSNumber.class]) {
        return [value boolValue];
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *text = [value lowercaseString];
        return !([text isEqualToString:@"0"] || [text isEqualToString:@"false"] || [text isEqualToString:@"no"]);
    }
    return fallback;
}

/*
 * param_number — a numeric parameter.
 *
 * Output:
 *   the number, or `fallback` when absent or not numeric.
 */
static double
param_number(control_request *req, NSString *key, double fallback)
{
    id value = param(req, key);
    if ([value isKindOfClass:NSNumber.class]) {
        return [value doubleValue];
    }
    if ([value isKindOfClass:NSString.class] && [value length] > 0) {
        return [value doubleValue];
    }
    return fallback;
}

/* ── Tabs ───────────────────────────────────────────────────────────────── */

/*
 * group_id — the number that names a tab's window: the lowest tab number
 * in its tab group.
 *
 * Inputs:
 *   tab — the tab
 *
 * Output:
 *   the number.
 */
static NSUInteger
group_id(browser_window *tab)
{
    NSUInteger lowest = tab.tab_id;
    for (NSWindow *window in tab.window.tabGroup.windows) {
        if ([window.windowController isKindOfClass:browser_window.class]) {
            lowest = MIN(lowest, ((browser_window *)window.windowController).tab_id);
        }
    }
    return lowest;
}

/*
 * tab_info — a tab as the API describes it.
 *
 * Inputs:
 *   tab — the tab
 *
 * Output:
 *   id, url, title, loading, private, group, key, can_go_back,
 *   can_go_forward, reader, dialog (the pending one, or null).
 */
static NSDictionary *
tab_info(browser_window *tab)
{
    WKWebView *view = tab.web_view;
    return @{
        @"id":             @(tab.tab_id),
        @"url":            tab.current_url ?: @"",
        @"title":          view.title ?: @"",
        @"loading":        @(view.loading),
        @"private":        @(tab.is_private),
        @"group":          @(group_id(tab)),
        @"key":            @(tab.window.isKeyWindow),
        @"can_go_back":    @(view.canGoBack),
        @"can_go_forward": @(view.canGoForward),
        @"reader":         @(tab.reader_on),
        @"dialog":         tab.pending_dialog ?: NSNull.null,
    };
}

/*
 * settle_title — the page's title arrives a moment after its load
 * finishes: give it that moment (browser_look_control_settle_s at most,
 * in a few looks) before describing the tab.
 *
 * Inputs:
 *   tab  — the tab
 *   done — called when the title is there, or the moment is up
 */
static void
settle_title(browser_window *tab, void (^done)(void))
{
    __block int looks = browser_look_control_settle_looks;
    __weak browser_window *weak_tab = tab;
    __block void (^look)(void) = nil;
    void (^look_once)(void) = ^{
        browser_window *t = weak_tab;
        if (t == nil || t.web_view.title.length > 0 || --looks <= 0) {
            look = nil;
            done();
            return;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(browser_look_control_settle_s / browser_look_control_settle_looks * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), look);
    };
    look = look_once;
    look();
}

/*
 * wait_loaded — wait for the tab's pending load to end (the page or the
 * error page finishing, a cancelled load), or, when nothing is pending
 * after a moment (an action that started no navigation), answer then; the
 * timeout is browser_look_control_load_s.  A finished page's title is
 * given a moment to arrive.
 *
 * Inputs:
 *   tab  — the tab
 *   done — takes whether a load finished and whether the wait timed out
 */
static void
wait_loaded(browser_window *tab, void (^done)(BOOL loaded, BOOL timed_out))
{
    __block BOOL answered = NO;
    void (^finish)(BOOL, BOOL) = ^(BOOL loaded, BOOL timed_out) {
        if (!answered) {
            answered = YES;
            done(loaded, timed_out);
        }
    };
    [tab when_loaded:^(BOOL ok) {
        settle_title(tab, ^{
            finish(YES, NO);
        });
    }];
    __weak browser_window *weak_tab = tab;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        browser_window *t = weak_tab;
        if (t != nil && !t.load_pending) {
            finish(YES, NO);
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(browser_look_control_load_s * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        finish(NO, YES);
    });
}

/*
 * answer_tab — answer with the tab's description, after its load when the
 * request asks to wait (the default): the description then carries
 * "loaded" and "timed_out".
 *
 * Inputs:
 *   tab  — the tab
 *   req  — the request ("wait")
 *   done — the reply
 */
static void
answer_tab(browser_window *tab, control_request *req, control_reply done)
{
    if (!param_bool(req, @"wait", YES)) {
        reply_json(done, 200, tab_info(tab));
        return;
    }
    __weak browser_window *weak_tab = tab;
    wait_loaded(tab, ^(BOOL loaded, BOOL timed_out) {
        browser_window *t = weak_tab;
        if (t == nil || t.web_view == nil) {
            reply_error(done, 409, @"the tab closed");
            return;
        }
        NSMutableDictionary *info = [tab_info(t) mutableCopy];
        info[@"loaded"]    = @(loaded);
        info[@"timed_out"] = @(timed_out);
        reply_json(done, 200, info);
    });
}

/*
 * act — run one operation of the page script (the client world) and take
 * its answer apart.
 *
 * Inputs:
 *   tab  — the tab
 *   cmd  — the operation: "op" and its parameters
 *   done — takes the script's result, or what went wrong
 */
static void
act(browser_window *tab, NSDictionary *cmd, void (^done)(NSDictionary *result, NSString *error))
{
    NSData   *json = [NSJSONSerialization dataWithJSONObject:cmd options:0 error:NULL];
    NSString *js   = [NSString stringWithFormat:@"window.__browser_control ? window.__browser_control.act(%@) : { ok: false, error: 'no page' }",
                      [[NSString alloc] initWithData:json ?: [NSData data] encoding:NSUTF8StringEncoding]];
    [tab.web_view evaluateJavaScript:js inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                   completionHandler:^(id result, NSError *error) {
        if (![result isKindOfClass:NSDictionary.class]) {
            done(nil, js_error(error) ?: @"the page gave no answer");
            return;
        }
        if (![result[@"ok"] boolValue]) {
            done(nil, [result[@"error"] isKindOfClass:NSString.class] ? result[@"error"] : @"failed");
            return;
        }
        done(result, nil);
    }];
}

/*
 * action_command — the page-script command an action request stands for:
 * the body's parameters, the operation from the path, a numeric ref.
 *
 * Inputs:
 *   req — the request
 *
 * Output:
 *   the command.
 */
static NSDictionary *
action_command(control_request *req)
{
    NSMutableDictionary *cmd = [NSMutableDictionary dictionary];
    [req.query enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        cmd[key] = value;
    }];
    [cmd addEntriesFromDictionary:req.body ?: @{}];
    if ([cmd[@"ref"] isKindOfClass:NSString.class]) {
        cmd[@"ref"] = @([[cmd[@"ref"] stringByReplacingOccurrencesOfString:@"@" withString:@""] integerValue]);
    }
    cmd[@"op"] = req.op;
    return cmd;
}

/*
 * png_data — an image as PNG bytes.
 *
 * Inputs:
 *   image — the image
 *
 * Output:
 *   the bytes, or nil when it cannot be encoded.
 */
static NSData *
png_data(NSImage *image)
{
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

/*
 * take_snapshot — picture the tab's web view, or a part of it.
 *
 * Inputs:
 *   tab   — the tab
 *   rect  — the part, in the view's points; an empty rect for the whole
 *   scale — pixels per point
 *   done  — the reply: image/png
 */
static void
take_snapshot(browser_window *tab, NSRect rect, double scale, control_reply done)
{
    WKSnapshotConfiguration *config = [[WKSnapshotConfiguration alloc] init];
    config.afterScreenUpdates = YES;
    if (!NSIsEmptyRect(rect)) {
        config.rect = rect;
    }
    CGFloat width = NSIsEmptyRect(rect) ? tab.web_view.bounds.size.width : rect.size.width;
    config.snapshotWidth = @(width * scale);
    [tab.web_view takeSnapshotWithConfiguration:config completionHandler:^(NSImage *image, NSError *error) {
        NSData *png = image != nil ? png_data(image) : nil;
        if (png == nil) {
            reply_error(done, 500, error.localizedDescription ?: @"the page could not be pictured");
            return;
        }
        done(200, @"image/png", png);
    }];
}

/* ── Cookies ────────────────────────────────────────────────────────────── */

/*
 * cookie_json — a cookie as the API describes it.
 */
static NSDictionary *
cookie_json(NSHTTPCookie *cookie)
{
    return @{
        @"name":      cookie.name,
        @"value":     cookie.value,
        @"domain":    cookie.domain,
        @"path":      cookie.path,
        @"expires":   cookie.expiresDate != nil ? @((int64_t)cookie.expiresDate.timeIntervalSince1970) : NSNull.null,
        @"secure":    @(cookie.secure),
        @"http_only": @(cookie.HTTPOnly),
        @"session":   @(cookie.sessionOnly),
        @"same_site": cookie.sameSitePolicy ?: NSNull.null,
    };
}

/*
 * domain_matches — is a cookie's domain the one asked for, or a parent or
 * child of it?  Leading dots are ignored.
 */
static BOOL
domain_matches(NSString *cookie_domain, NSString *wanted)
{
    NSString *c = [cookie_domain hasPrefix:@"."] ? [cookie_domain substringFromIndex:1] : cookie_domain;
    NSString *w = [wanted hasPrefix:@"."] ? [wanted substringFromIndex:1] : wanted;
    return [c caseInsensitiveCompare:w] == NSOrderedSame
        || [c.lowercaseString hasSuffix:[@"." stringByAppendingString:w.lowercaseString]]
        || [w.lowercaseString hasSuffix:[@"." stringByAppendingString:c.lowercaseString]];
}

/*
 * cookie_store — the cookies a request is about: the tab's data store's
 * (a private group's own), else the default store's.
 */
static WKHTTPCookieStore *
cookie_store(control_request *req)
{
    WKWebsiteDataStore *store = req.tab != nil ? req.tab.web_view.configuration.websiteDataStore : WKWebsiteDataStore.defaultDataStore;
    return store.httpCookieStore;
}

/*
 * matching_cookies — the store's cookies for a request's domain and name
 * filters (either may be nil).
 */
static void
matching_cookies(control_request *req, void (^done)(NSArray<NSHTTPCookie *> *cookies))
{
    NSString *domain = param_string(req, @"domain");
    NSString *name   = param_string(req, @"name");
    [cookie_store(req) getAllCookies:^(NSArray<NSHTTPCookie *> *all) {
        NSMutableArray<NSHTTPCookie *> *hits = [NSMutableArray array];
        for (NSHTTPCookie *cookie in all) {
            if ((domain == nil || domain_matches(cookie.domain, domain)) && (name == nil || [cookie.name isEqualToString:name])) {
                [hits addObject:cookie];
            }
        }
        done(hits);
    }];
}

/* ── The store's rows ───────────────────────────────────────────────────── */

/*
 * history_json — the history rows matching a search, newest first.
 */
static NSArray *
history_json(browser_store *store, NSString *search, size_t limit, char **err)
{
    browser_visit_list list;
    if (browser_store_history(store, search.UTF8String, limit, &list, err) != 0) {
        return nil;
    }
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:list.count];
    for (size_t i = 0; i < list.count; i++) {
        browser_visit *v = &list.items[i];
        [rows addObject:@{ @"id": @(v->id), @"url": browser_string(v->url), @"title": browser_string(v->title),
                           @"visits": @(v->visits), @"first_visit": @(v->first_visit), @"last_visit": @(v->last_visit) }];
    }
    browser_visit_list_free(&list);
    return rows;
}

/*
 * bookmarks_json — the bookmark rows (folders included) matching a search,
 * each with the path of the folder it is in.
 */
static NSArray *
bookmarks_json(browser_store *store, NSString *search, char **err)
{
    browser_bookmark_list all, hits;
    if (browser_store_bookmarks(store, NULL, &all, err) != 0) {
        return nil;
    }
    if (browser_store_bookmarks(store, search.UTF8String, &hits, err) != 0) {
        browser_bookmark_list_free(&all);
        return nil;
    }
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:hits.count];
    for (size_t i = 0; i < hits.count; i++) {
        browser_bookmark *b = &hits.items[i];
        char *path = browser_bookmark_list_path(&all, b->parent_id);
        [rows addObject:@{ @"id": @(b->id), @"title": browser_string(b->title),
                           @"url": browser_bookmark_is_folder(b) ? NSNull.null : browser_string(b->url),
                           @"is_folder": @(browser_bookmark_is_folder(b)), @"folder": browser_string(path),
                           @"position": @(b->position), @"created_at": @(b->created_at) }];
        free(path);
    }
    browser_bookmark_list_free(&hits);
    browser_bookmark_list_free(&all);
    return rows;
}

/*
 * reply_store_error — a store call failed: 500 with its words.
 */
static void
reply_store_error(control_reply done, char *err)
{
    reply_error(done, 500, browser_string(err != NULL ? err : "the store refused"));
    free(err);
}

/* ── Handlers ───────────────────────────────────────────────────────────── */
/* Each takes the controller, the request (its tab resolved for a
 * /tabs/{id} route) and the reply, which it calls exactly once, now or
 * later.  The table at the end maps routes to them.                        */

/*
 * h_status — GET /: the app, its version and process, how many tabs, and
 * who the caller is taken to be (the name its tabs' notices show).
 */
static void
h_status(browser_control *c, control_request *req, control_reply done)
{
    reply_json(done, 200, @{
        @"app":     @BROWSER_APP_NAME,
        @"version": NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"",
        @"pid":     @(getpid()),
        @"tabs":    @([browser_window all_windows].count),
        @"socket":  c.socket_path,
        @"agent":   req.agent,
    });
}

/*
 * h_tabs — GET /tabs: every open tab.
 */
static void
h_tabs(browser_control *c, control_request *req, control_reply done)
{
    NSMutableArray *tabs = [NSMutableArray array];
    for (browser_window *tab in [browser_window all_windows]) {
        if (tab.web_view != nil) {
            [tabs addObject:tab_info(tab)];
        }
    }
    reply_json(done, 200, tabs);
}

/*
 * navigate — load what a request names ("url", or "input" as typed in the
 * address field), then answer with the tab.
 */
static void
navigate(browser_window *tab, control_request *req, control_reply done)
{
    NSString *url   = param_string(req, @"url");
    NSString *input = param_string(req, @"input");
    if (url != nil) {
        NSURL *parsed = [NSURL URLWithString:url];
        if (parsed == nil || parsed.scheme.length == 0) {
            reply_error(done, 400, @"url: not an absolute URL (use \"input\" for an address as typed)");
            return;
        }
        [tab load_url:parsed];
    } else if (input != nil) {
        [tab load_input:input];
    }
    answer_tab(tab, req, done);
}

/*
 * h_open — POST /tabs: a new tab.  "beside": a tab number to open next to
 * (in its window and privacy), else a new window ("private" for a private
 * one); "front" to make the new tab the key one; "url" or "input" to load.
 */
static void
h_open(browser_control *c, control_request *req, control_reply done)
{
    browser_context *context = c.context;
    if (context == nil) {
        reply_error(done, 500, @"the app is shutting down");
        return;
    }
    browser_window *tab = nil;
    if (param(req, @"beside") != nil) {
        NSInteger       beside    = (NSInteger)param_number(req, @"beside", 0);
        browser_window *neighbour = [browser_window window_with_id:(NSUInteger)beside];
        if (neighbour == nil) {
            reply_error(done, 404, [NSString stringWithFormat:@"no tab %ld", (long)beside]);
            return;
        }
        tab = [neighbour add_tab:param_bool(req, @"front", NO)];
    } else {
        tab = [browser_window open_window_with_context:context private:param_bool(req, @"private", NO)];
    }
    tab.automation_agent = req.agent;
    req.tab = tab;                       /* the session log names the tab it opened */
    navigate(tab, req, done);
}

/*
 * h_tab — GET /tabs/{id}: one tab.
 */
static void
h_tab(browser_control *c, control_request *req, control_reply done)
{
    reply_json(done, 200, tab_info(req.tab));
}

/*
 * h_close — DELETE /tabs/{id}: close it.
 */
static void
h_close(browser_control *c, control_request *req, control_reply done)
{
    NSUInteger tab_id = req.tab.tab_id;
    [req.tab.window close];
    reply_json(done, 200, @{ @"closed": @(tab_id) });
}

/*
 * h_activate — POST /tabs/{id}/activate: bring the tab and the app to the
 * front.
 */
static void
h_activate(browser_control *c, control_request *req, control_reply done)
{
    [req.tab.window makeKeyAndOrderFront:nil];
    [NSApp activate];
    reply_json(done, 200, tab_info(req.tab));
}

/*
 * h_go — POST /tabs/{id}/go: load "url" or "input"; answers when loaded
 * unless "wait" is false.
 */
static void
h_go(browser_control *c, control_request *req, control_reply done)
{
    if (param_string(req, @"url") == nil && param_string(req, @"input") == nil) {
        reply_error(done, 400, @"url or input required");
        return;
    }
    navigate(req.tab, req, done);
}

/*
 * h_back — POST /tabs/{id}/back.
 */
static void
h_back(browser_control *c, control_request *req, control_reply done)
{
    if (!req.tab.web_view.canGoBack) {
        reply_error(done, 409, @"nothing to go back to");
        return;
    }
    [req.tab.web_view goBack];
    answer_tab(req.tab, req, done);
}

/*
 * h_forward — POST /tabs/{id}/forward.
 */
static void
h_forward(browser_control *c, control_request *req, control_reply done)
{
    if (!req.tab.web_view.canGoForward) {
        reply_error(done, 409, @"nothing to go forward to");
        return;
    }
    [req.tab.web_view goForward];
    answer_tab(req.tab, req, done);
}

/*
 * h_reload — POST /tabs/{id}/reload.
 */
static void
h_reload(browser_control *c, control_request *req, control_reply done)
{
    [req.tab.web_view reload];
    answer_tab(req.tab, req, done);
}

/*
 * h_stop — POST /tabs/{id}/stop: stop the load under way.
 */
static void
h_stop(browser_control *c, control_request *req, control_reply done)
{
    [req.tab.web_view stopLoading];
    reply_json(done, 200, tab_info(req.tab));
}

/*
 * h_wait — GET /tabs/{id}/wait: answer when the load under way ends.
 */
static void
h_wait(browser_control *c, control_request *req, control_reply done)
{
    __weak browser_window *weak_tab = req.tab;
    wait_loaded(req.tab, ^(BOOL loaded, BOOL timed_out) {
        browser_window *tab = weak_tab;
        if (tab == nil || tab.web_view == nil) {
            reply_error(done, 409, @"the tab closed");
            return;
        }
        NSMutableDictionary *info = [tab_info(tab) mutableCopy];
        info[@"loaded"]    = @(loaded);
        info[@"timed_out"] = @(timed_out);
        reply_json(done, 200, info);
    });
}

/*
 * h_text — GET /tabs/{id}/text: the page's main text as reader mode finds
 * it; with "full", everything the page shows (innerText).
 */
static void
h_text(browser_control *c, control_request *req, control_reply done)
{
    if (param_bool(req, @"full", NO)) {
        act(req.tab, @{ @"op": @"text" }, ^(NSDictionary *result, NSString *error) {
            if (error != nil) {
                reply_error(done, 409, error);
                return;
            }
            reply_text(done, type_text, result[@"text"]);
        });
        return;
    }
    [req.tab.web_view evaluateJavaScript:browser_reader_extract_js completionHandler:^(id result, NSError *error) {
        if (![result isKindOfClass:NSString.class]) {
            reply_error(done, 409, js_error(error) ?: @"no page");
            return;
        }
        reply_text(done, type_text, result);
    }];
}

/*
 * h_html — GET /tabs/{id}/html: the document as it stands (outerHTML).
 */
static void
h_html(browser_control *c, control_request *req, control_reply done)
{
    [req.tab.web_view evaluateJavaScript:@"document.documentElement.outerHTML" completionHandler:^(id result, NSError *error) {
        if (![result isKindOfClass:NSString.class]) {
            reply_error(done, 409, js_error(error) ?: @"no page");
            return;
        }
        reply_text(done, type_html, result);
    }];
}

/*
 * h_outline — GET /tabs/{id}/outline: the page's structure as a text
 * outline (headings, text, links, controls with @refs), or JSON nodes
 * with "format=json".  "selector" roots it at an element, "interactive"
 * keeps only what can be acted on.
 */
static void
h_outline(browser_control *c, control_request *req, control_reply done)
{
    NSMutableDictionary *cmd = [NSMutableDictionary dictionaryWithDictionary:@{ @"op": @"outline", @"max": @(browser_look_control_outline) }];
    if (param_string(req, @"selector") != nil) {
        cmd[@"selector"] = param_string(req, @"selector");
    }
    cmd[@"interactive"] = @(param_bool(req, @"interactive", NO));
    BOOL as_json = [param_string(req, @"format") isEqualToString:@"json"];
    act(req.tab, cmd, ^(NSDictionary *result, NSString *error) {
        if (error != nil) {
            reply_error(done, 409, error);
            return;
        }
        if (as_json) {
            reply_json(done, 200, @{ @"url": json_safe(result[@"url"]), @"title": json_safe(result[@"title"]),
                                     @"nodes": result[@"nodes"] ?: @[], @"truncated": result[@"truncated"] ?: @NO });
            return;
        }
        NSString *text = [result[@"text"] isKindOfClass:NSString.class] ? result[@"text"] : @"";
        if ([result[@"truncated"] boolValue]) {
            text = [text stringByAppendingFormat:@"\n[outline cut at %ld characters: use selector= to look at one part]", browser_look_control_outline];
        }
        reply_text(done, type_text, text);
    });
}

/*
 * h_console — GET /tabs/{id}/console: what the page wrote to the console
 * and the errors it raised since its load; "clear" forgets them after.
 */
static void
h_console(browser_control *c, control_request *req, control_reply done)
{
    NSArray *entries = req.tab.console_entries;
    if (param_bool(req, @"clear", NO)) {
        [req.tab clear_console];
    }
    reply_json(done, 200, entries);
}

/*
 * h_screenshot — GET /tabs/{id}/screenshot: the visible page as PNG, or
 * one element's rectangle ("ref" or "selector", scrolled into view);
 * "scale" pixels per point (1).
 */
static void
h_screenshot(browser_control *c, control_request *req, control_reply done)
{
    double scale = param_number(req, @"scale", 1.0);
    if (scale <= 0 || scale > 4) {
        reply_error(done, 400, @"scale: between 0 and 4");
        return;
    }
    if (param(req, @"ref") == nil && param(req, @"selector") == nil) {
        take_snapshot(req.tab, NSZeroRect, scale, done);
        return;
    }
    NSMutableDictionary *cmd = [action_command(req) mutableCopy];
    cmd[@"op"] = @"rect";
    browser_window *tab = req.tab;
    act(tab, cmd, ^(NSDictionary *result, NSString *error) {
        if (error != nil) {
            reply_error(done, 409, error);
            return;
        }
        CGFloat zoom = tab.web_view.pageZoom;
        NSRect rect = NSMakeRect([result[@"x"] doubleValue] * zoom, [result[@"y"] doubleValue] * zoom,
                                 [result[@"width"] doubleValue] * zoom, [result[@"height"] doubleValue] * zoom);
        rect = NSIntersectionRect(rect, tab.web_view.bounds);
        if (NSIsEmptyRect(rect)) {
            reply_error(done, 409, @"the element has no visible area");
            return;
        }
        take_snapshot(tab, rect, scale, done);
    });
}

/*
 * h_fetch — GET /tabs/{id}/fetch?url=: a resource fetched by the page,
 * with its cookies (an image, a file behind a login); answered as the
 * bytes with their Content-Type.
 */
static void
h_fetch(browser_control *c, control_request *req, control_reply done)
{
    NSString *url = param_string(req, @"url");
    if (url == nil) {
        reply_error(done, 400, @"url required");
        return;
    }
    [req.tab.web_view callAsyncJavaScript:@"return await window.__browser_control.fetch_bytes(url)" arguments:@{ @"url": url }
                                  inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                        completionHandler:^(id result, NSError *error) {
        if (![result isKindOfClass:NSDictionary.class]) {
            reply_error(done, 502, js_error(error) ?: @"the page could not fetch it");
            return;
        }
        if (![result[@"ok"] boolValue]) {
            reply_error(done, 502, result[@"error"]);
            return;
        }
        NSInteger status = [result[@"status"] integerValue];
        NSData *bytes = [[NSData alloc] initWithBase64EncodedString:result[@"base64"] ?: @"" options:0];
        if (status < 200 || status >= 300 || bytes == nil) {
            reply_json(done, 502, @{ @"error": [NSString stringWithFormat:@"the site answered %ld", (long)status], @"status": @(status) });
            return;
        }
        done(200, [result[@"type"] isKindOfClass:NSString.class] ? result[@"type"] : @"application/octet-stream", bytes);
    }];
}

/*
 * h_eval — POST /tabs/{id}/eval: run "js" in the page as the body of an
 * async function (return what you want back; await is allowed); answers
 * {"value": …}.
 */
static void
h_eval(browser_control *c, control_request *req, control_reply done)
{
    NSString *js = param_string(req, @"js");
    if (js == nil) {
        reply_error(done, 400, @"js required: the body of an async function; return a value");
        return;
    }
    [req.tab.web_view callAsyncJavaScript:js arguments:@{} inFrame:nil inContentWorld:WKContentWorld.pageWorld
                        completionHandler:^(id result, NSError *error) {
        if (error != nil) {
            reply_error(done, 400, js_error(error));
            return;
        }
        reply_json(done, 200, @{ @"value": json_safe(result) });
    }];
}

/*
 * h_act — POST /tabs/{id}/click, /type, /press, /select, /scroll: the
 * operation named by the path, on "ref" (from the outline) or "selector",
 * with the body's parameters; with "wait", the answer is the tab after
 * the load the action started.
 */
static void
h_act(browser_control *c, control_request *req, control_reply done)
{
    browser_window *tab = req.tab;
    act(tab, action_command(req), ^(NSDictionary *result, NSString *error) {
        if (error != nil) {
            reply_error(done, 400, error);
            return;
        }
        if (param_bool(req, @"wait", NO)) {
            answer_tab(tab, req, done);
            return;
        }
        reply_json(done, 200, result);
    });
}

/*
 * h_dialog — GET /tabs/{id}/dialog: the dialog the page has up, or null.
 */
static void
h_dialog(browser_control *c, control_request *req, control_reply done)
{
    reply_json(done, 200, @{ @"dialog": req.tab.pending_dialog ?: NSNull.null });
}

/*
 * h_answer — POST /tabs/{id}/dialog: answer it ("accept", "text",
 * "user", "password", "remember").
 */
static void
h_answer(browser_control *c, control_request *req, control_reply done)
{
    if (![req.tab answer_dialog:req.body ?: @{ @"accept": @YES }]) {
        reply_error(done, 409, @"no dialog is pending");
        return;
    }
    reply_json(done, 200, @{ @"answered": @YES });
}

/*
 * h_cookies — GET /cookies, /tabs/{id}/cookies: the cookies, optionally
 * for a "domain" (and its parents and subdomains) and a "name".
 */
static void
h_cookies(browser_control *c, control_request *req, control_reply done)
{
    matching_cookies(req, ^(NSArray<NSHTTPCookie *> *cookies) {
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:cookies.count];
        for (NSHTTPCookie *cookie in cookies) {
            [rows addObject:cookie_json(cookie)];
        }
        reply_json(done, 200, rows);
    });
}

/*
 * h_cookie_set — POST /cookies, /tabs/{id}/cookies: set one ("name",
 * "value", "domain", optional "path", "expires" as unix seconds,
 * "secure", "http_only", "same_site" lax | strict).
 */
static void
h_cookie_set(browser_control *c, control_request *req, control_reply done)
{
    NSString *name = param_string(req, @"name"), *value = param_string(req, @"value"), *domain = param_string(req, @"domain");
    if (name == nil || value == nil || domain == nil) {
        reply_error(done, 400, @"name, value and domain required");
        return;
    }
    NSMutableDictionary<NSHTTPCookiePropertyKey, id> *props = [NSMutableDictionary dictionary];
    props[NSHTTPCookieName]   = name;
    props[NSHTTPCookieValue]  = value;
    props[NSHTTPCookieDomain] = domain;
    props[NSHTTPCookiePath]   = param_string(req, @"path") ?: @"/";
    if (param(req, @"expires") != nil) {
        props[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:param_number(req, @"expires", 0)];
    }
    if (param_bool(req, @"secure", NO)) {
        props[NSHTTPCookieSecure] = @YES;
    }
    if (param_bool(req, @"http_only", NO)) {
        props[@"HttpOnly"] = @YES;
    }
    NSString *same_site = param_string(req, @"same_site").lowercaseString;
    if ([same_site isEqualToString:@"lax"]) {
        props[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteLax;
    } else if ([same_site isEqualToString:@"strict"]) {
        props[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteStrict;
    }
    NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:props];
    if (cookie == nil) {
        reply_error(done, 400, @"not a valid cookie");
        return;
    }
    [cookie_store(req) setCookie:cookie completionHandler:^{
        reply_json(done, 200, cookie_json(cookie));
    }];
}

/*
 * h_cookie_delete — DELETE /cookies, /tabs/{id}/cookies: delete the
 * cookies matching "domain" and/or "name" (one of them required).
 */
static void
h_cookie_delete(browser_control *c, control_request *req, control_reply done)
{
    if (param_string(req, @"domain") == nil && param_string(req, @"name") == nil) {
        reply_error(done, 400, @"domain or name required");
        return;
    }
    WKHTTPCookieStore *store = cookie_store(req);
    matching_cookies(req, ^(NSArray<NSHTTPCookie *> *cookies) {
        if (cookies.count == 0) {
            reply_json(done, 200, @{ @"deleted": @0 });
            return;
        }
        __block NSUInteger pending = cookies.count;
        for (NSHTTPCookie *cookie in cookies) {
            [store deleteCookie:cookie completionHandler:^{
                if (--pending == 0) {
                    reply_json(done, 200, @{ @"deleted": @(cookies.count) });
                }
            }];
        }
    });
}

/*
 * h_history — GET /history: the most recent pages, newest first; "q"
 * searches URLs and titles, "limit" caps the rows (100).
 */
static void
h_history(browser_control *c, control_request *req, control_reply done)
{
    char *err = NULL;
    NSArray *rows = history_json(c.context.store, param_string(req, @"q"), (size_t)param_number(req, @"limit", 100), &err);
    if (rows == nil) {
        reply_store_error(done, err);
        return;
    }
    reply_json(done, 200, rows);
}

/*
 * h_history_clear — DELETE /history: forget the pages last visited since
 * "since" (unix seconds; 0, the default, means all).
 */
static void
h_history_clear(browser_control *c, control_request *req, control_reply done)
{
    char *err = NULL;
    if (browser_store_history_clear(c.context.store, (time_t)param_number(req, @"since", 0), &err) != 0) {
        reply_store_error(done, err);
        return;
    }
    browser_store_touched();
    reply_json(done, 200, @{ @"cleared": @YES });
}

/*
 * h_history_remove — DELETE /history/{id}: forget one page.
 */
static void
h_history_remove(browser_control *c, control_request *req, control_reply done)
{
    char *err = NULL;
    if (browser_store_history_remove(c.context.store, req.row_id, &err) != 0) {
        reply_store_error(done, err);
        return;
    }
    browser_store_touched();
    reply_json(done, 200, @{ @"removed": @(req.row_id) });
}

/*
 * h_bookmarks — GET /bookmarks: every bookmark and folder in outline
 * order, each with its folder's path; "q" searches titles and URLs.
 */
static void
h_bookmarks(browser_control *c, control_request *req, control_reply done)
{
    char *err = NULL;
    NSArray *rows = bookmarks_json(c.context.store, param_string(req, @"q"), &err);
    if (rows == nil) {
        reply_store_error(done, err);
        return;
    }
    reply_json(done, 200, rows);
}

/*
 * h_bookmark_add — POST /bookmarks: add one ("url", "title", "folder" as
 * a path such as "Work / Clients", made when missing; "" is the top
 * level).
 */
static void
h_bookmark_add(browser_control *c, control_request *req, control_reply done)
{
    NSString *url = param_string(req, @"url");
    if (url.length == 0) {
        reply_error(done, 400, @"url required");
        return;
    }
    char   *err    = NULL;
    int64_t folder = 0;
    if (browser_store_folder_by_path(c.context.store, (param_string(req, @"folder") ?: @"").UTF8String, 1, &folder, &err) < 0) {
        reply_store_error(done, err);
        return;
    }
    int64_t id = browser_store_bookmark_add(c.context.store, (param_string(req, @"title") ?: url).UTF8String, url.UTF8String,
                                            folder, time(NULL), &err);
    if (id < 0) {
        reply_store_error(done, err);
        return;
    }
    browser_store_touched();
    reply_json(done, 200, @{ @"id": @(id), @"folder_id": @(folder) });
}

/*
 * h_bookmark_remove — DELETE /bookmarks/{id}: remove a bookmark, or a
 * folder with everything in it.
 */
static void
h_bookmark_remove(browser_control *c, control_request *req, control_reply done)
{
    char *err = NULL;
    if (browser_store_bookmark_remove(c.context.store, req.row_id, &err) != 0) {
        reply_store_error(done, err);
        return;
    }
    browser_store_touched();
    reply_json(done, 200, @{ @"removed": @(req.row_id) });
}

/*
 * h_downloads — GET /downloads: the recent downloads whose files still
 * exist, newest first.
 */
static void
h_downloads(browser_control *c, control_request *req, control_reply done)
{
    size_t count = 0;
    browser_download_record *records = browser_downloads_recent(&count);
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) {
        [rows addObject:@{ @"path": browser_string(records[i].path), @"time": @(records[i].time) }];
    }
    browser_downloads_free(records, count);
    reply_json(done, 200, rows);
}

/* ── Routes ─────────────────────────────────────────────────────────────── */

typedef void (*route_handler)(browser_control *c, control_request *req, control_reply done);

/* One route: the method, the path pattern ({id} stands for a number) and
 * the handler.                                                              */
typedef struct {
    const char   *method;
    const char   *pattern;
    route_handler handler;
} route;

static const route routes[] = {
    { "GET",    "/",                     h_status },
    { "GET",    "/tabs",                 h_tabs },
    { "POST",   "/tabs",                 h_open },
    { "GET",    "/tabs/{id}",            h_tab },
    { "DELETE", "/tabs/{id}",            h_close },
    { "POST",   "/tabs/{id}/activate",   h_activate },
    { "POST",   "/tabs/{id}/go",         h_go },
    { "POST",   "/tabs/{id}/back",       h_back },
    { "POST",   "/tabs/{id}/forward",    h_forward },
    { "POST",   "/tabs/{id}/reload",     h_reload },
    { "POST",   "/tabs/{id}/stop",       h_stop },
    { "GET",    "/tabs/{id}/wait",       h_wait },
    { "GET",    "/tabs/{id}/text",       h_text },
    { "GET",    "/tabs/{id}/html",       h_html },
    { "GET",    "/tabs/{id}/outline",    h_outline },
    { "GET",    "/tabs/{id}/console",    h_console },
    { "GET",    "/tabs/{id}/screenshot", h_screenshot },
    { "GET",    "/tabs/{id}/fetch",      h_fetch },
    { "POST",   "/tabs/{id}/eval",       h_eval },
    { "POST",   "/tabs/{id}/click",      h_act },
    { "POST",   "/tabs/{id}/type",       h_act },
    { "POST",   "/tabs/{id}/press",      h_act },
    { "POST",   "/tabs/{id}/select",     h_act },
    { "POST",   "/tabs/{id}/scroll",     h_act },
    { "GET",    "/tabs/{id}/dialog",     h_dialog },
    { "POST",   "/tabs/{id}/dialog",     h_answer },
    { "GET",    "/tabs/{id}/cookies",    h_cookies },
    { "POST",   "/tabs/{id}/cookies",    h_cookie_set },
    { "DELETE", "/tabs/{id}/cookies",    h_cookie_delete },
    { "GET",    "/cookies",              h_cookies },
    { "POST",   "/cookies",              h_cookie_set },
    { "DELETE", "/cookies",              h_cookie_delete },
    { "GET",    "/history",              h_history },
    { "DELETE", "/history",              h_history_clear },
    { "DELETE", "/history/{id}",         h_history_remove },
    { "GET",    "/bookmarks",            h_bookmarks },
    { "POST",   "/bookmarks",            h_bookmark_add },
    { "DELETE", "/bookmarks/{id}",       h_bookmark_remove },
    { "GET",    "/downloads",            h_downloads },
};

/*
 * split_path — a path's segments, empty ones dropped ("/" has none).
 */
static NSArray<NSString *> *
split_path(NSString *path)
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (part.length > 0) {
            [parts addObject:part];
        }
    }
    return parts;
}

/*
 * match_route — does a path match a pattern?  "{id}" matches a run of
 * digits and yields the number.
 *
 * Inputs:
 *   pattern — the route's pattern
 *   parts   — the path's segments
 *   id      — out: the number matched, when the pattern has {id}
 *
 * Output:
 *   YES on a match.
 */
static BOOL
match_route(const char *pattern, NSArray<NSString *> *parts, int64_t *id)
{
    NSArray<NSString *> *want = split_path(@(pattern));
    if (want.count != parts.count) {
        return NO;
    }
    for (NSUInteger i = 0; i < want.count; i++) {
        if ([want[i] isEqualToString:@"{id}"]) {
            NSString *digits = parts[i];
            if (digits.length == 0 || [digits rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
                return NO;
            }
            *id = digits.longLongValue;
        } else if (![want[i] isEqualToString:parts[i]]) {
            return NO;
        }
    }
    return YES;
}

/* ── The socket ─────────────────────────────────────────────────────────── */

/*
 * io_queue — the queue requests are read on and answers written from, so
 * the main thread never waits on a client; concurrent, so neither does
 * another client.
 */
static dispatch_queue_t
io_queue(void)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("io.camb.hermit.browser.control", DISPATCH_QUEUE_CONCURRENT);
    });
    return queue;
}

/*
 * send_response — write a whole response to a client and close it.  On
 * the I/O queue.
 *
 * Inputs:
 *   client — the connection
 *   status — the status
 *   type   — the Content-Type
 *   body   — the body
 */
static void
send_response(int client, NSInteger status, NSString *type, NSData *body)
{
    size_t len = 0;
    char  *bytes = browser_http_response((int)status, type.UTF8String, body.bytes, body.length, &len);
    for (size_t sent = 0; bytes != NULL && sent < len; ) {
        ssize_t n = write(client, bytes + sent, len - sent);
        if (n <= 0) {
            break;
        }
        sent += (size_t)n;
    }
    free(bytes);
    close(client);
}

/*
 * set_timeout — limit how long one read or write on a connection waits.
 *
 * Inputs:
 *   client  — the connection
 *   which   — SO_RCVTIMEO or SO_SNDTIMEO
 *   seconds — the limit, above 0
 */
static void
set_timeout(int client, int which, CFTimeInterval seconds)
{
    /* Zero would mean no limit at all. */
    struct timeval limit = { .tv_sec = (time_t)seconds, .tv_usec = (suseconds_t)(fmod(seconds, 1.0) * 999999) + 1 };
    setsockopt(client, SOL_SOCKET, which, &limit, sizeof limit);
}

/*
 * query_dict — a raw query string as a dictionary of decoded values.
 */
static NSDictionary<NSString *, NSString *> *
query_dict(const char *query)
{
    NSMutableDictionary<NSString *, NSString *> *out = [NSMutableDictionary dictionary];
    for (NSString *pair in [browser_string(query) componentsSeparatedByString:@"&"]) {
        if (pair.length == 0) {
            continue;
        }
        NSRange eq = [pair rangeOfString:@"="];
        NSString *key   = eq.location == NSNotFound ? pair : [pair substringToIndex:eq.location];
        NSString *value = eq.location == NSNotFound ? @"" : [pair substringFromIndex:eq.location + 1];
        char *k = strdup(key.UTF8String), *v = strdup(value.UTF8String);
        if (k != NULL && v != NULL) {
            out[browser_string(browser_http_decode(k, 1))] = browser_string(browser_http_decode(v, 1));
        }
        free(k);
        free(v);
    }
    return out;
}

/*
 * pass_through — the programs a request passes through on its way from
 * the agent (the HTTP client, the shells and wrappers that ran it):
 * client_process looks past them to the program that started them.
 *
 * Inputs:
 *   name — a process's name
 *
 * Output:
 *   YES for one of them.
 */
static BOOL
pass_through(const char *name)
{
    static const char *const names[] = {
        "curl", "wget", "sh", "bash", "zsh", "dash", "ksh", "fish", "csh", "tcsh",
        "env", "xargs", "timeout", "nohup", "nice", "login",
    };
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        if (strcmp(name, names[i]) == 0) {
            return YES;
        }
    }
    return NO;
}

/*
 * client_process — the program behind a connection, found by the kernel
 * rather than taken from the client's word: the peer's process
 * (LOCAL_PEERPID), then its parents, up to the first that is not
 * pass_through — for Claude Code's curl, the claude process whose shell
 * ran it.  The pid lets the user check it in Activity Monitor or ps.
 *
 * Inputs:
 *   client — the accepted connection, its peer still connected
 *
 * Output:
 *   "name, pid N", the last process looked at when every one passes
 *   through, or nil when the peer cannot be read.
 */
static NSString *
client_process(int client)
{
    pid_t     pid = 0;
    socklen_t len = sizeof pid;
    if (getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &pid, &len) != 0 || pid <= 0) {
        return nil;
    }
    NSString *found = nil;
    for (int depth = 0; pid > 1 && depth < browser_look_control_ancestry; depth++) {
        struct proc_bsdinfo info;
        if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) != (int)sizeof info) {
            break;
        }
        char name[sizeof info.pbi_name + 1];
        const char *source = info.pbi_name[0] != '\0' ? info.pbi_name : info.pbi_comm;
        size_t      cap    = info.pbi_name[0] != '\0' ? sizeof info.pbi_name : sizeof info.pbi_comm;
        size_t      n      = strnlen(source, cap);
        memcpy(name, source, n);
        name[n] = '\0';
        found = [NSString stringWithFormat:@"%@, pid %d", browser_string(name), (int)pid];
        if (!pass_through(name)) {
            break;
        }
        pid = (pid_t)info.pbi_ppid;
    }
    return found;
}

/*
 * client_identity — who sent a request, for the automation notice
 * (browser_window.h automation_agent): the name the client gave in its
 * X-Agent header (Claude Code's skill sends "Claude Code" and its session),
 * its control characters dropped and its length capped, then, in
 * brackets, the program client_process found.  The name is the client's
 * claim; the program and pid are not.
 *
 * Inputs:
 *   declared — the X-Agent header's value, or NULL
 *   process  — client_process's answer, or nil
 *
 * Output:
 *   e.g. "Claude Code c544c7d9 (claude, pid 47526)"; "an unnamed program"
 *   when neither is known.
 */
static NSString *
client_identity(const char *declared, NSString *process)
{
    NSString *name = [[browser_string(declared) componentsSeparatedByCharactersInSet:NSCharacterSet.controlCharacterSet]
                      componentsJoinedByString:@""];
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (name.length > (NSUInteger)browser_look_control_agent_max) {
        NSRange whole = [name rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, (NSUInteger)browser_look_control_agent_max)];
        name = [[name substringToIndex:MIN(whole.length, name.length)] stringByAppendingString:@"…"];
    }
    if (name.length > 0 && process != nil) {
        return [NSString stringWithFormat:@"%@ (%@)", name, process];
    }
    if (name.length > 0) {
        return [NSString stringWithFormat:@"%@ (process unknown)", name];
    }
    return process ?: @"an unnamed program";
}

@implementation browser_control

/*
 * init_with_context: — see control.h.
 */
- (instancetype)
init_with_context:(browser_context *)context
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _context = context;
    char *dir = browser_run_dir();
    NSString *path = dir != NULL ? [browser_string(dir) stringByAppendingPathComponent:@BROWSER_CONTROL_SOCKET] : @"";
    if (strlen(path.fileSystemRepresentation) >= sizeof ((struct sockaddr_un *)NULL)->sun_path) {
        /* A Unix socket's path is at most 103 bytes.  A data directory too
         * deep for that (a test sandbox) gets its socket in the user's
         * temporary folder instead, named after the directory. */
        path = [NSTemporaryDirectory() stringByAppendingFormat:@"%@-%lx.sock", @BROWSER_BUNDLE_ID, (unsigned long)[path hash]];
    }
    _socket_path = path;
    _log         = [NSMutableArray array];
    free(dir);
    return self;
}

/*
 * dealloc — the socket goes with the controller.
 */
- (void)
dealloc
{
    [self stop];
}

/*
 * user_scripts — see control.h.
 */
+ (NSArray<WKUserScript *> *)
user_scripts
{
    return @[
        [[WKUserScript alloc] initWithSource:control_script injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                            forMainFrameOnly:YES inContentWorld:WKContentWorld.defaultClientWorld],
        [[WKUserScript alloc] initWithSource:console_script injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                            forMainFrameOnly:YES],
    ];
}

/*
 * inject_into: — see control.h.
 */
+ (void)
inject_into:(WKWebView *)view
{
    [view evaluateJavaScript:control_script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:nil];
    [view evaluateJavaScript:console_script inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}

/*
 * enabled — see control.h.
 */
- (BOOL)
enabled
{
    char *value = browser_store_setting(self.context.store, BROWSER_SETTING_CONTROL, "0");
    BOOL  on    = strcmp(value, "1") == 0;
    free(value);
    return on;
}

/*
 * setEnabled: — see control.h.
 */
- (void)
setEnabled:(BOOL)enabled
{
    browser_store_set_setting(self.context.store, BROWSER_SETTING_CONTROL, enabled ? "1" : "0", NULL);
    if (enabled) {
        [self listen];
    } else {
        [self stop];
    }
    browser_store_touched();
}

/*
 * session_log — see control.h.
 */
- (NSArray<browser_control_entry *> *)
session_log
{
    return [self.log copy];
}

/*
 * shown_log — see control.h.
 */
- (NSArray<browser_control_entry *> *)
shown_log
{
    return [self.log subarrayWithRange:NSMakeRange(self.shown_from, self.log.count - self.shown_from)];
}

/*
 * clear_shown_log — see control.h.
 */
- (void)
clear_shown_log
{
    self.shown_from = self.log.count;
    [NSNotificationCenter.defaultCenter postNotificationName:browser_control_log_changed object:self];
}

/*
 * log_text — see control.h.
 */
- (NSString *)
log_text
{
    NSMutableString *text = [NSMutableString string];
    for (browser_control_entry *entry in self.log) {
        [text appendFormat:@"%@\n", [entry log_line]];
    }
    return text;
}

/*
 * note_request:status: — add an answered request to the session log.  On
 * the main thread, as every reply is made.
 *
 * Inputs:
 *   req    — the request
 *   status — the status it was answered with
 */
- (void)
note_request:(control_request *)req status:(NSInteger)status
{
    browser_control_entry *entry = [[browser_control_entry alloc] init];
    entry.time   = req.time;
    entry.agent  = req.agent;
    entry.method = req.method;
    entry.path   = req.path;
    entry.tab_id = req.tab.tab_id;
    entry.status = status;
    [self.log addObject:entry];
    [NSNotificationCenter.defaultCenter postNotificationName:browser_control_log_changed object:self];
}

/*
 * listening — see control.h.
 */
- (BOOL)
listening
{
    return self.source != nil;
}

/*
 * start — see control.h.
 */
- (void)
start
{
    if (self.enabled) {
        [self listen];
    }
}

/*
 * listen — bind the socket, owner-only, and accept connections on the main
 * queue.  A stale socket file from a crashed run is removed first.
 */
- (void)
listen
{
    if (self.source != nil || self.socket_path.length == 0) {
        return;
    }
    const char *path = self.socket_path.fileSystemRepresentation;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof addr);
    addr.sun_family = AF_UNIX;
    strlcpy(addr.sun_path, path, sizeof addr.sun_path);      /* fits: init_with_context: saw to it */
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) {
        NSLog(@"[control] socket: %s", strerror(errno));
        return;
    }
    unlink(path);
    mode_t was   = umask(0077);
    int    bound = bind(fd, (struct sockaddr *)&addr, sizeof addr);
    umask(was);
    if (bound != 0 || listen(fd, 16) != 0) {
        NSLog(@"[control] cannot listen on %s: %s", path, strerror(errno));
        close(fd);
        return;
    }
    chmod(path, 0600);
    __weak browser_control *weak_self = self;
    NSString *socket_path = self.socket_path;
    self.source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(self.source, ^{
        int client = accept(fd, NULL, NULL);
        if (client >= 0) {
            [weak_self serve:client];
        }
    });
    dispatch_source_set_cancel_handler(self.source, ^{
        close(fd);
        unlink(socket_path.fileSystemRepresentation);
    });
    dispatch_resume(self.source);
    NSLog(@"[control] listening on %@", self.socket_path);
}

/*
 * stop — see control.h.
 */
- (void)
stop
{
    if (self.source != nil) {
        unlink(self.socket_path.fileSystemRepresentation);   /* gone at once; the cancel handler closes the descriptor */
        dispatch_source_cancel(self.source);
        self.source = nil;
    }
}

/*
 * serve: — one connection: read the request on the I/O queue, route it
 * on the main thread, write the answer from the I/O queue.  A request
 * that does not arrive whole in time, is too large or is not HTTP is
 * answered with its status and the connection closed.
 *
 * Inputs:
 *   client — the accepted connection
 */
- (void)
serve:(int)client
{
    int one = 1;
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
    set_timeout(client, SO_SNDTIMEO, browser_look_control_write_s);
    __weak browser_control *weak_self = self;
    dispatch_async(io_queue(), ^{
        NSString            *process = client_process(client);   /* while the peer is surely connected */
        NSMutableData       *buf = [NSMutableData data];
        browser_http_request parsed;
        char                 chunk[16384];
        int                  state = 0;
        CFAbsoluteTime       deadline = CFAbsoluteTimeGetCurrent() + browser_look_control_read_s;
        memset(&parsed, 0, sizeof parsed);
        while (state == 0) {
            CFTimeInterval left = deadline - CFAbsoluteTimeGetCurrent();
            if (left <= 0) {
                break;
            }
            set_timeout(client, SO_RCVTIMEO, left);
            ssize_t n = read(client, chunk, sizeof chunk);
            if (n <= 0) {
                break;
            }
            [buf appendBytes:chunk length:(NSUInteger)n];
            state = browser_http_parse(buf.bytes, buf.length, &parsed);
            if (state == 0 && buf.length > (NSUInteger)browser_look_control_max_body) {
                state = -2;
            }
        }
        if (state != 1) {
            NSInteger status = state == -2 ? 413 : state == -1 ? 400 : 408;
            send_response(client, status, type_json, json_data(@{ @"error": browser_string(browser_http_reason((int)status)) }));
            return;
        }
        control_request *req = [[control_request alloc] init];
        req.method = browser_string(parsed.method);
        req.path   = browser_string(parsed.path);
        req.query  = query_dict(parsed.query);
        req.agent  = client_identity(parsed.agent, process);
        req.time   = [NSDate date];
        NSString *bad = nil;
        if (parsed.body_len > 0) {
            NSError *error = nil;
            id body = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:parsed.body length:parsed.body_len]
                                                      options:0 error:&error];
            if (![body isKindOfClass:NSDictionary.class]) {
                bad = [NSString stringWithFormat:@"the body must be a JSON object: %@", error.localizedDescription ?: @"it is not one"];
            }
            req.body = bad == nil ? body : nil;
        }
        browser_http_request_free(&parsed);
        if (bad != nil) {
            send_response(client, 400, type_json, json_data(@{ @"error": bad }));
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __block BOOL sent = NO;
            control_reply done = ^(NSInteger status, NSString *type, NSData *body) {
                if (sent) {
                    return;
                }
                sent = YES;
                [weak_self note_request:req status:status];
                dispatch_async(io_queue(), ^{
                    send_response(client, status, type, body);
                });
            };
            browser_control *self = weak_self;
            if (self == nil) {
                reply_error(done, 500, @"the app is shutting down");
                return;
            }
            [self route:req then:done];
        });
    });
}

/*
 * route:then: — find the request's handler and run it.  A path no route
 * has is 404; one whose routes take other methods, 405; a /tabs/{id}
 * route names a tab that must be open, else 404.  A tab's status bar
 * shows what automation asked of it, and the automation notice naming
 * the agent (automation_agent) from then on.  A route that is no tab's
 * (cookies, history, bookmarks, the tab list) is shown instead as a
 * passing message, with the agent, in the front window's status bar.
 *
 * Inputs:
 *   req  — the request
 *   done — the reply
 */
- (void)
route:(control_request *)req then:(control_reply)done
{
    NSArray<NSString *> *parts = split_path(req.path);
    BOOL path_known = NO;
    for (size_t i = 0; i < sizeof routes / sizeof *routes; i++) {
        int64_t id_value = 0;
        if (!match_route(routes[i].pattern, parts, &id_value)) {
            continue;
        }
        path_known = YES;
        if (strcmp(routes[i].method, req.method.UTF8String) != 0) {
            continue;
        }
        req.row_id = id_value;
        req.op     = parts.lastObject;
        if (strncmp(routes[i].pattern, "/tabs/{id}", 10) == 0) {
            req.tab = [browser_window window_with_id:(NSUInteger)id_value];
            if (req.tab == nil || req.tab.web_view == nil) {
                reply_error(done, 404, [NSString stringWithFormat:@"no tab %lld", id_value]);
                return;
            }
            req.tab.automation_agent = req.agent;
            [req.tab show_status:[NSString stringWithFormat:@"Automation: %@ %@", req.method, req.path]];
        } else {
            [[browser_window front_window] show_passing_status:[NSString stringWithFormat:@"Automation: %@ %@ — %@",
                                                                req.method, req.path, req.agent]];
        }
        if (self.context == nil) {
            reply_error(done, 500, @"the app is shutting down");
            return;
        }
        routes[i].handler(self, req, done);
        return;
    }
    reply_error(done, path_known ? 405 : 404, path_known ? @"that method is not allowed here" : @"no such route");
}

@end
