/*
 * viewer.js — the script of viewer.html: draws a markdown file into the page.
 */
var last_args = null;

/*
 * set_font — override the body font, or fall back to the stylesheet's
 * default when no font has been chosen. Code blocks keep their monospace
 * stack, sized in em, so they follow the chosen size.
 *
 * Inputs:
 *   family — font family name, or null for the default
 *   size   — body size in px; ignored when family is null
 */
function set_font(family, size) {
    var style = document.documentElement.style;
    if (family === null) {
        style.removeProperty("--body_font");
        style.removeProperty("--body_size");
        return;
    }
    style.setProperty("--body_font", JSON.stringify(family));
    style.setProperty("--body_size", size + "px");
}

/*
 * slugify — GitHub-style heading anchor for a heading's text.
 */
function slugify(text) {
    return text.toLowerCase().trim().replace(/[^\w\- ]+/g, "").replace(/ /g, "-");
}

/* What a document may use, as on GitHub: any other element gives way to its
 * content, and one of dropped_elements goes with its content. */
var allowed_elements = new Set(("a abbr b bdo blockquote br caption cite code dd del details dfn div dl dt " +
    "em figcaption figure h1 h2 h3 h4 h5 h6 hr i img input ins kbd li mark ol p picture pre q s samp small " +
    "span strike strong sub summary sup table tbody td tfoot th thead time tr tt u ul var wbr").split(" "));
var dropped_elements = new Set(("script style template iframe frame frameset object embed applet noscript " +
    "svg math title textarea select audio video").split(" "));
var allowed_attributes = new Set(("align alt checked class colspan datetime dir disabled height href id lang " +
    "open rowspan scope span src start title type valign value width").split(" "));

/*
 * sanitize — make parsed HTML safe to show: only allowed elements and
 * attributes are left, no javascript: addresses, and an <input> only as a
 * task list's checkbox.
 *
 * Inputs:
 *   root — parsed content that is not in the page yet; changed in place
 */
function sanitize(root) {
    root.querySelectorAll("*").forEach(function (element) {
        var name = element.localName;
        if (dropped_elements.has(name) || (name === "input" && element.type !== "checkbox")) {
            element.remove();
            return;
        }
        if (!allowed_elements.has(name)) {
            element.replaceWith(...element.childNodes);
            return;
        }
        Array.from(element.attributes).forEach(function (attribute) {
            var is_script = /^(href|src)$/.test(attribute.name) &&
                /^(javascript|vbscript):/i.test(attribute.value.replace(/[\u0000-\u0020]/g, ""));
            if (!allowed_attributes.has(attribute.name) || is_script) {
                element.removeAttribute(attribute.name);
            }
        });
    });
}

/*
 * render — draw markdown into the page, then turn ```mermaid blocks into
 * diagrams. Keeps the scroll position so a reload does not jump to the top.
 *
 * Inputs:
 *   md   — markdown source
 *   base — directory URL (trailing slash) that relative links and images
 *          resolve against
 */
async function render(md, base) {
    last_args = [md, base];
    document.getElementById("base").href = base;
    var y = window.scrollY;
    var root = document.getElementById("content");
    /* A parsed document of its own runs and loads nothing; its nodes come
     * into the page only once they are clean. */
    var parsed = new DOMParser().parseFromString(marked.parse(md), "text/html").body;
    sanitize(parsed);
    root.replaceChildren(...parsed.childNodes);

    root.querySelectorAll("h1, h2, h3, h4, h5, h6").forEach(function (h) {
        h.id = slugify(h.textContent);
    });

    var nodes = [];
    root.querySelectorAll("pre > code.language-mermaid").forEach(function (code) {
        var div = document.createElement("div");
        div.className = "mermaid";
        div.textContent = code.textContent;
        code.parentElement.replaceWith(div);
        nodes.push(div);
    });
    if (nodes.length > 0) {
        var dark = window.matchMedia("(prefers-color-scheme: dark)").matches;
        mermaid.initialize({
            startOnLoad: false,
            securityLevel: "strict",
            theme: dark ? "dark" : "default"
        });
        await mermaid.run({ nodes: nodes, suppressErrors: true });
    }
    window.scrollTo(0, y);
}

/* In-page anchors: <base> would otherwise turn "#x" into a navigation. */
document.addEventListener("click", function (event) {
    var link = event.target.closest("a[href^='#']");
    if (link === null) {
        return;
    }
    event.preventDefault();
    var target = document.getElementById(decodeURIComponent(link.getAttribute("href").slice(1)));
    if (target !== null) {
        target.scrollIntoView();
    }
});

/* Mermaid's theme is fixed at render time, so redraw when the appearance flips. */
window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", function () {
    if (last_args !== null) {
        render(last_args[0], last_args[1]);
    }
});
