/*
 * reader_mode.m — see reader_mode.h.
 */

#import "reader_mode.h"

NSString *const browser_reader_toggle_js = @"window.__browser_reader ? window.__browser_reader.toggle() : false";
NSString *const browser_reader_text_js   = @"window.__browser_reader ? window.__browser_reader.text() : ''";
NSString *const browser_reader_extract_js = @"window.__browser_reader ? window.__browser_reader.extract() : ''";

/* The script.  Kept as one literal so the whole of it reads top to bottom.  */
static NSString *const reader_script =
    @"(function () {\n"
    @"  if (window.__browser_reader) { return; }\n"
    @"  var overlay = null, saved_overflow = '';\n"
    @"  function text_len(el) { return (el.textContent || '').replace(/\\s+/g, ' ').trim().length; }\n"
    @"  function link_len(el) {\n"
    @"    var n = 0;\n"
    @"    el.querySelectorAll('a').forEach(function (a) { n += text_len(a); });\n"
    @"    return n;\n"
    @"  }\n"
    /* The container of the text: every paragraph (p, pre, blockquote) of
     * 25 characters or more credits its parent with its length and its
     * grandparent with half, and each candidate's total is scaled down
     * by the share of its text that is links (navigation and teaser
     * blocks are mostly links); the highest total is the paragraphs' own
     * container, not whichever ancestor holds the most text (a news
     * page's body is full of ticker and teaser paragraphs).  With no
     * paragraphs at all, the body. */
    @"  function pick() {\n"
    @"    var totals = new Map();\n"
    @"    document.querySelectorAll('p, pre, blockquote').forEach(function (p) {\n"
    @"      var l = text_len(p);\n"
    @"      if (l < 25) { return; }\n"
    @"      var parent = p.parentElement, grand = parent && parent.parentElement;\n"
    @"      if (parent) { totals.set(parent, (totals.get(parent) || 0) + l); }\n"
    @"      if (grand && grand !== document.documentElement) { totals.set(grand, (totals.get(grand) || 0) + l / 2); }\n"
    @"    });\n"
    @"    var best = document.body, best_score = 0;\n"
    @"    totals.forEach(function (total, el) {\n"
    @"      var all = text_len(el);\n"
    @"      var score = total * (1 - (all > 0 ? link_len(el) / all : 1));\n"
    @"      if (score > best_score) { best_score = score; best = el; }\n"
    @"    });\n"
    @"    return best;\n"
    @"  }\n"
    @"  var drop = 'script, style, noscript, template, nav, aside, footer, header, form, iframe, svg, canvas,"
    @" video, audio, picture, img, figure, button, input, select, textarea, [role=navigation], [role=banner],"
    @" [role=complementary], [role=contentinfo], [aria-hidden=true], [hidden]';\n"
    @"  var junk = /(^|[\\s_-])(nav|menu|share|sharing|social|comments?|related|sidebar|footer|promo|advert|ads?|"
    @"banner|cookie|newsletter|subscribe|breadcrumbs?|toolbar|widget|popup|modal|byline|meta)([\\s_-]|$)/i;\n"
    @"  var keep = { P: 1, H1: 1, H2: 1, H3: 1, H4: 1, H5: 1, H6: 1, UL: 1, OL: 1, LI: 1, BLOCKQUOTE: 1, PRE: 1,"
    @" CODE: 1, EM: 1, STRONG: 1, B: 1, I: 1, BR: 1, HR: 1, TABLE: 1, THEAD: 1, TBODY: 1, TR: 1, TD: 1, TH: 1,"
    @" DL: 1, DT: 1, DD: 1, SUP: 1, SUB: 1, DIV: 1, SECTION: 1, ARTICLE: 1, MAIN: 1 };\n"
    /* A copy of the container with the chrome out, every other element
     * unwrapped to its text, every attribute gone, empty blocks dropped.
     * The copy is detached, so "still in the copy" is copy.contains, not
     * isConnected. */
    @"  function clean(root) {\n"
    @"    var copy = root.cloneNode(true);\n"
    @"    copy.querySelectorAll(drop).forEach(function (el) { el.remove(); });\n"
    @"    copy.querySelectorAll('*').forEach(function (el) {\n"
    @"      if (!copy.contains(el)) { return; }\n"
    @"      var label = (typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '');\n"
    @"      if (junk.test(label)) { el.remove(); }\n"
    @"    });\n"
    @"    while (copy.attributes.length) { copy.removeAttribute(copy.attributes[0].name); }\n"
    @"    Array.prototype.slice.call(copy.querySelectorAll('*')).forEach(function (el) {\n"
    @"      if (!copy.contains(el)) { return; }\n"
    @"      if (!keep[el.tagName]) {\n"
    @"        while (el.firstChild) { el.parentNode.insertBefore(el.firstChild, el); }\n"
    @"        el.remove();\n"
    @"        return;\n"
    @"      }\n"
    @"      while (el.attributes.length) { el.removeAttribute(el.attributes[0].name); }\n"
    @"    });\n"
    @"    copy.querySelectorAll('p, div, section, article, main, li, blockquote, h1, h2, h3, h4, h5, h6')"
    @".forEach(function (el) { if (copy.contains(el) && text_len(el) === 0) { el.remove(); } });\n"
    @"    return copy;\n"
    @"  }\n"
      /* The cleaned copy as plain text: a line break around every block
     * (the copy keeps only the block and inline tags in `keep`), a pre's
     * own spacing kept, runs of blank lines folded to one. */
    @"  var inline = { EM: 1, STRONG: 1, B: 1, I: 1, CODE: 1, SUP: 1, SUB: 1 };\n"
    @"  function words(node) {\n"
    @"    var out = '';\n"
    @"    node.childNodes.forEach(function (n) {\n"
    @"      if (n.nodeType === 3) { out += node.tagName === 'PRE' ? n.data : n.data.replace(/\\s+/g, ' '); }\n"
    @"      else if (n.nodeType === 1) { out += inline[n.tagName] || n.tagName === 'BR' ? (n.tagName === 'BR' ? '\\n' : words(n)) : '\\n' + words(n) + '\\n'; }\n"
    @"    });\n"
    @"    return out;\n"
    @"  }\n"
    @"  function title() {\n"
    @"    var h = document.querySelector('h1');\n"
    @"    return h && text_len(h) > 0 ? h.textContent.replace(/\\s+/g, ' ').trim() : document.title;\n"
    @"  }\n"
    /* The page's own rules reach the host element (a page may fade or
     * hide every top-level div), so its geometry is set inline with
     * !important; the look is on the sheet inside, where no page rule
     * reaches. */
    @"  var host_css = 'all:initial!important;position:fixed!important;inset:0!important;"
    @"z-index:2147483647!important;display:block!important;opacity:1!important;visibility:visible!important;"
    @"transform:none!important;filter:none!important;pointer-events:auto!important';\n"
    @"  var css = '.sheet{position:absolute;inset:0;overflow:auto;background:#fdfdfb;color:#1d1d1f;"
    @"font:19px/1.6 -apple-system,system-ui,sans-serif;-webkit-font-smoothing:antialiased}'\n"
    @"    + '@media(prefers-color-scheme:dark){.sheet{background:#1c1c1e;color:#e8e8ed}}'\n"
    @"    + '.page{max-width:42em;margin:0 auto;padding:3em 1.5em 5em}'\n"
    @"    + 'h1{font-size:1.9em;line-height:1.2;margin:0 0 .8em}h2{font-size:1.4em;margin:1.4em 0 .5em}"
    @"h3,h4,h5,h6{font-size:1.15em;margin:1.2em 0 .4em}'\n"
    @"    + 'p,li,dd{margin:0 0 1em}blockquote{margin:1em 0;padding-left:1em;border-left:3px solid currentColor;opacity:.85}'\n"
    @"    + 'pre{font:.8em/1.5 ui-monospace,Menlo,monospace;white-space:pre-wrap;overflow-wrap:anywhere}"
    @"code{font-family:ui-monospace,Menlo,monospace;font-size:.9em}'\n"
    @"    + 'table{border-collapse:collapse;margin:1em 0}td,th{border:1px solid currentColor;padding:.3em .6em;"
    @"text-align:left;vertical-align:top}hr{border:0;border-top:1px solid currentColor;opacity:.3;margin:2em 0}';\n"
    @"  function show() {\n"
    @"    var content = clean(pick());\n"
    @"    overlay = document.createElement('div');\n"
    @"    overlay.id = '__browser_reader';\n"
    @"    overlay.style.cssText = host_css;\n"
    @"    var shadow = overlay.attachShadow({ mode: 'open' });\n"
    @"    var style = document.createElement('style');\n"
    @"    style.textContent = css;\n"
    @"    var sheet = document.createElement('div');\n"
    @"    sheet.className = 'sheet';\n"
    @"    var page = document.createElement('div');\n"
    @"    page.className = 'page';\n"
    @"    var heading = document.createElement('h1');\n"
    @"    heading.textContent = title();\n"
    @"    page.appendChild(heading);\n"
    @"    var first = content.querySelector('h1');\n"
    @"    if (first && first.textContent.replace(/\\s+/g, ' ').trim() === heading.textContent) { first.remove(); }\n"
    @"    page.appendChild(content);\n"
    @"    sheet.appendChild(page);\n"
    @"    shadow.appendChild(style);\n"
    @"    shadow.appendChild(sheet);\n"
    @"    saved_overflow = document.documentElement.style.overflow;\n"
    @"    document.documentElement.style.overflow = 'hidden';\n"
    @"    document.documentElement.appendChild(overlay);\n"
    @"  }\n"
    @"  function hide() {\n"
    @"    if (overlay) {\n"
    @"      overlay.remove();\n"
    @"      overlay = null;\n"
    @"      document.documentElement.style.overflow = saved_overflow;\n"
    @"    }\n"
    @"  }\n"
    @"  window.__browser_reader = {\n"
    @"    toggle: function () { if (overlay) { hide(); return false; } show(); return true; },\n"
    @"    on: function () { return overlay !== null; },\n"
    @"    text: function () { return overlay ? overlay.shadowRoot.querySelector('.page').textContent : ''; },\n"
    @"    extract: function () {\n"
    @"      return (title() + '\\n\\n' + words(clean(pick()))).replace(/[ \\t]+\\n/g, '\\n').replace(/\\n{3,}/g, '\\n\\n').trim();\n"
    @"    }\n"
    @"  };\n"
    @"})();\n";

/*
 * browser_reader_user_script — see reader_mode.h.
 */
WKUserScript *
browser_reader_user_script(void)
{
    return [[WKUserScript alloc] initWithSource:reader_script injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                               forMainFrameOnly:YES];
}
