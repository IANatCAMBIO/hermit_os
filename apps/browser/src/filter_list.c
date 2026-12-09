/*
 * filter_list.c — see filter_list.h.
 *
 * The converter walks the list once.  Every line becomes at most one rule
 * in one of four buffers — network blocks, network exceptions, cosmetic
 * rules, cosmetic exceptions — and the two JSON arrays are assembled at
 * the end, blocks before exceptions, so an exception always follows what
 * it excepts whatever the list's own order.
 */

#include "filter_list.h"
#include "browser_paths.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ── A growable string ──────────────────────────────────────────────────── */

typedef struct {
    char  *data;
    size_t len;
    size_t cap;
    int    failed;        /* an allocation failed: the buffer is void       */
} sbuf;

/*
 * sbuf_addn — append bytes.
 *
 * Inputs:
 *   b — the buffer
 *   s — the bytes
 *   n — how many
 */
static void
sbuf_addn(sbuf *b, const char *s, size_t n)
{
    if (b->failed) {
        return;
    }
    if (b->len + n + 1 > b->cap) {
        size_t cap = b->cap ? b->cap : 4096;
        while (cap < b->len + n + 1) {
            cap *= 2;
        }
        char *grown = realloc(b->data, cap);
        if (grown == NULL) {
            b->failed = 1;
            return;
        }
        b->data = grown;
        b->cap  = cap;
    }
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

/*
 * sbuf_add — append a string.
 *
 * Inputs:
 *   b — the buffer
 *   s — the string
 */
static void
sbuf_add(sbuf *b, const char *s)
{
    sbuf_addn(b, s, strlen(s));
}

/*
 * sbuf_json — append a JSON string literal, quotes included: '"', '\' and
 * control characters escaped; everything else as it is (UTF-8 passes).
 *
 * Inputs:
 *   b — the buffer
 *   s — the text
 *   n — its length
 */
static void
sbuf_json(sbuf *b, const char *s, size_t n)
{
    sbuf_addn(b, "\"", 1);
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c == '"' || c == '\\') {
            char esc[2] = { '\\', (char)c };
            sbuf_addn(b, esc, 2);
        } else if (c < 0x20) {
            char esc[8];
            snprintf(esc, sizeof esc, "\\u%04x", c);
            sbuf_add(b, esc);
        } else {
            sbuf_addn(b, (const char *)&s[i], 1);
        }
    }
    sbuf_addn(b, "\"", 1);
}

/*
 * sbuf_free — release a buffer.
 *
 * Inputs:
 *   b — the buffer
 */
static void
sbuf_free(sbuf *b)
{
    free(b->data);
    b->data = NULL;
    b->len = b->cap = 0;
}

/*
 * sbuf_reset — empty a buffer, keeping its room for the next use.
 *
 * Inputs:
 *   b — the buffer
 */
static void
sbuf_reset(sbuf *b)
{
    b->len = 0;
    if (b->data != NULL) {
        b->data[0] = '\0';
    }
}

/* ── Resource types ─────────────────────────────────────────────────────── */

enum {
    T_DOCUMENT  = 1 << 0,
    T_IMAGE     = 1 << 1,
    T_STYLE     = 1 << 2,
    T_SCRIPT    = 1 << 3,
    T_FONT      = 1 << 4,
    T_RAW       = 1 << 5,
    T_SVG       = 1 << 6,
    T_MEDIA     = 1 << 7,
    T_POPUP     = 1 << 8,
    T_PING      = 1 << 9,
    T_FETCH     = 1 << 10,
    T_WEBSOCKET = 1 << 11,
    T_OTHER     = 1 << 12,
    T_ALL       = (1 << 13) - 1,
};

/* WebKit's names, in bit order.                                             */
static const char *const type_names[] = {
    "document", "image", "style-sheet", "script", "font", "raw", "svg-document",
    "media", "popup", "ping", "fetch", "websocket", "other",
};

/* An ABP/uBO option that names resource types.                              */
static const struct {
    const char *name;
    unsigned    mask;
} type_options[] = {
    { "script",         T_SCRIPT },
    { "image",          T_IMAGE },
    { "stylesheet",     T_STYLE },
    { "css",            T_STYLE },
    { "font",           T_FONT },
    { "media",          T_MEDIA },
    { "popup",          T_POPUP },
    { "popunder",       T_POPUP },
    { "ping",           T_PING },
    { "beacon",         T_PING },
    { "websocket",      T_WEBSOCKET },
    { "xmlhttprequest", T_RAW | T_FETCH },
    { "xhr",            T_RAW | T_FETCH },
    { "other",          T_OTHER | T_RAW },
    { "object",         T_OTHER },
    { "subdocument",    T_DOCUMENT },
    { "frame",          T_DOCUMENT },
    { "document",       T_DOCUMENT },
    { "doc",            T_DOCUMENT },
    { "all",            T_ALL },
};

/* Options that change nothing here: the request is still blocked (or the
 * exception still applies) exactly as without them.                        */
static const char *const noop_options[] = {
    "important", "_", "empty", "mp4", "redirect", "noop",
};

/* Any other option — removeparam, csp, header, denyallow, to, method,
 * badfilter, redirect-rule, specifichide, genericblock, … — cannot be
 * expressed, and parse_options skips the whole rule.                       */

/* ── One parsed network rule ────────────────────────────────────────────── */

typedef struct {
    const char *pattern;
    size_t      pattern_len;
    int         is_regex;          /* /…/ pattern, passed through            */
    int         exception;         /* @@                                     */
    unsigned    types;             /* 0 = every type                         */
    unsigned    neg_types;
    int         top_document;      /* $document                              */
    int         child_document;    /* $subdocument                           */
    int         third_party;       /* 1 third, -1 first, 0 either            */
    int         match_case;
    int         generichide;       /* an exception for the cosmetic list     */
    const char *domains;           /* the domain= value, or NULL             */
    size_t      domains_len;
} net_rule;

/*
 * option_is — does an option token equal a name?
 *
 * Inputs:
 *   tok, len — the token
 *   name     — the name
 *
 * Output:
 *   1 when equal.
 */
static int
option_is(const char *tok, size_t len, const char *name)
{
    return strlen(name) == len && strncmp(tok, name, len) == 0;
}

/*
 * parse_options — read a rule's "$…" options into the rule.
 *
 * Inputs:
 *   r    — the rule being filled
 *   opts — the text after '$'
 *   len  — its length
 *
 * Output:
 *   0 when every option was understood, -1 when the rule must be skipped.
 */
static int
parse_options(net_rule *r, const char *opts, size_t len)
{
    size_t i = 0;
    while (i < len) {
        size_t end = i;
        while (end < len && opts[end] != ',') {
            end++;
        }
        const char *tok = opts + i;
        size_t      n   = end - i;
        i = end + 1;
        if (n == 0) {
            continue;
        }
        int negated = tok[0] == '~';
        if (negated) {
            tok++;
            n--;
        }
        const char *eq  = memchr(tok, '=', n);
        size_t      key = eq != NULL ? (size_t)(eq - tok) : n;
        int known = 0;
        for (size_t t = 0; t < sizeof type_options / sizeof type_options[0] && !known; t++) {
            if (option_is(tok, key, type_options[t].name) && eq == NULL) {
                known = 1;
                if (negated) {
                    r->neg_types |= type_options[t].mask;
                } else {
                    r->types |= type_options[t].mask;
                    if (option_is(tok, key, "document") || option_is(tok, key, "doc")) {
                        r->top_document = 1;
                    } else if (option_is(tok, key, "subdocument") || option_is(tok, key, "frame")) {
                        r->child_document = 1;
                    }
                }
            }
        }
        if (known) {
            continue;
        }
        if (option_is(tok, key, "third-party") || option_is(tok, key, "3p")) {
            r->third_party = negated ? -1 : 1;
        } else if (option_is(tok, key, "first-party") || option_is(tok, key, "1p")) {
            r->third_party = negated ? 1 : -1;
        } else if ((option_is(tok, key, "domain") || option_is(tok, key, "from")) && eq != NULL) {
            r->domains     = eq + 1;
            r->domains_len = n - key - 1;
        } else if (option_is(tok, key, "match-case")) {
            r->match_case = 1;
        } else if (option_is(tok, key, "generichide") || option_is(tok, key, "ghide")
                   || option_is(tok, key, "elemhide") || option_is(tok, key, "ehide")) {
            r->generichide = 1;
        } else {
            int noop = 0;
            for (size_t t = 0; t < sizeof noop_options / sizeof noop_options[0]; t++) {
                noop |= option_is(tok, key, noop_options[t]);
            }
            if (!noop) {
                return -1;        /* unsupported, or unknown: skip the rule */
            }
        }
    }
    return 0;
}

/* filter_pattern_to_regex — see filter_list.h.                              */
int
filter_pattern_to_regex(const char *pattern, size_t len, int match_case, char *out, size_t out_size)
{
    size_t o = 0;
    size_t i = 0;
#define PUT(s) do { size_t n_ = strlen(s); if (o + n_ + 1 > out_size) return -1; \
                    memcpy(out + o, s, n_); o += n_; } while (0)
    if (len >= 2 && pattern[0] == '|' && pattern[1] == '|') {
        PUT("^[^:]+:(//)?([^/]+\\.)?");
        i = 2;
    } else if (len >= 1 && pattern[0] == '|') {
        PUT("^");
        i = 1;
    }
    while (i < len) {
        unsigned char c = (unsigned char)pattern[i];
        if (c >= 0x80 || c < 0x20) {
            return -1;
        }
        switch (c) {
        case '*':
            while (i + 1 < len && pattern[i + 1] == '*') {
                i++;
            }
            PUT(".*");
            break;
        case '^':
            PUT(i + 1 == len ? "([^a-zA-Z0-9_.%-].*)?$" : "[^a-zA-Z0-9_.%-]");
            break;
        case '|':
            PUT(i + 1 == len ? "$" : "\\|");
            break;
        case '.': case '+': case '?': case '(': case ')': case '[': case ']':
        case '{': case '}': case '$': case '\\':
            {
                char esc[3] = { '\\', (char)c, '\0' };
                PUT(esc);
            }
            break;
        default:
            {
                char one[2] = { (char)(match_case ? c : tolower(c)), '\0' };
                PUT(one);
            }
        }
        i++;
    }
#undef PUT
    out[o] = '\0';
    if (strcmp(out, "^[^:]+:(//)?([^/]+\\.)?") == 0 || strcmp(out, "^") == 0) {
        strcpy(out, ".*");                    /* "||" or "|" alone: every URL */
    }
    return 0;
}

/*
 * regex_supported — can WebKit compile this regex rule as written?  Its
 * dialect has no alternation, lookahead, backreferences, \d-style classes,
 * word boundaries or counted quantifiers, and anchors only at the ends.
 *
 * Inputs:
 *   re  — the regex (without its slashes)
 *   len — its length
 *
 * Output:
 *   1 when it may be passed through, 0 when not.
 */
static int
regex_supported(const char *re, size_t len)
{
    int in_class = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)re[i];
        if (c >= 0x80 || c < 0x20 || c == '{') {
            return 0;
        }
        if (c == '\\') {
            if (i + 1 < len && strchr("dDwWsSbB123456789", re[i + 1]) != NULL) {
                return 0;
            }
            i++;                                   /* the escaped character */
            continue;
        }
        if (in_class) {
            in_class = c != ']';
            continue;
        }
        if (c == '[') {
            in_class = 1;
        } else if (c == '|' || (c == '(' && i + 1 < len && re[i + 1] == '?')) {
            return 0;
        } else if ((c == '^' && i != 0) || (c == '$' && i + 1 != len)) {
            return 0;
        }
    }
    return len > 0 && !in_class;
}

/*
 * add_domains — write an if-domain / unless-domain array for a domain=
 * option: positive entries ("*example.com", matching subdomains too), or
 * when there are only negatives, the negatives under unless-domain.  An
 * entry with a wildcard, a regex or non-ASCII characters is left out.
 *
 * Inputs:
 *   b            — the rule's trigger buffer, after a key/value
 *   arr          — scratch for the array, emptied here
 *   domains, len — the option's value ("a|~b|c")
 *
 * Output:
 *   1 when an array was written, 0 when nothing could be.
 */
static int
add_domains(sbuf *b, sbuf *arr, const char *domains, size_t len)
{
    int positives = 0;
    for (size_t i = 0; i < len; i++) {
        if ((i == 0 || domains[i - 1] == '|') && domains[i] != '~') {
            positives = 1;
        }
    }
    int    wrote = 0;
    size_t i     = 0;
    sbuf_reset(arr);
    while (i < len) {
        size_t end = i;
        while (end < len && domains[end] != '|') {
            end++;
        }
        const char *d = domains + i;
        size_t      n = end - i;
        i = end + 1;
        int negated = n > 0 && d[0] == '~';
        if (negated) {
            d++;
            n--;
        }
        int usable = n > 0 && negated != positives;
        for (size_t k = 0; k < n && usable; k++) {
            unsigned char c = (unsigned char)d[k];
            usable = isalnum(c) || c == '.' || c == '-';
        }
        if (!usable) {
            continue;
        }
        char entry[260];
        if (n + 2 > sizeof entry) {
            continue;
        }
        entry[0] = '*';
        for (size_t k = 0; k < n; k++) {
            entry[k + 1] = (char)tolower((unsigned char)d[k]);
        }
        entry[n + 1] = '\0';
        sbuf_add(arr, wrote ? "," : "");
        sbuf_json(arr, entry, n + 1);
        wrote = 1;
    }
    if (wrote) {
        sbuf_add(b, positives ? ",\"if-domain\":[" : ",\"unless-domain\":[");
        sbuf_addn(b, arr->data, arr->len);
        sbuf_add(b, "]");
    }
    return wrote;
}

/*
 * add_types — write a resource-type array for a type mask.
 *
 * Inputs:
 *   b    — the trigger buffer
 *   mask — the types, not T_ALL and not 0
 */
static void
add_types(sbuf *b, unsigned mask)
{
    sbuf_add(b, ",\"resource-type\":[");
    int first = 1;
    for (size_t t = 0; t < sizeof type_names / sizeof type_names[0]; t++) {
        if (mask & (1u << t)) {
            sbuf_add(b, first ? "\"" : ",\"");
            sbuf_add(b, type_names[t]);
            sbuf_add(b, "\"");
            first = 0;
        }
    }
    sbuf_add(b, "]");
}

/*
 * emit_rule — append one rule to a list buffer, comma-separated.
 *
 * Inputs:
 *   list    — the buffer
 *   trigger — the trigger's members, after "url-filter" (may be empty)
 *   regex   — the url-filter
 *   action  — the action object's members, e.g. "\"type\":\"block\""
 */
static void
emit_rule(sbuf *list, const sbuf *trigger, const char *regex, const char *action)
{
    sbuf_add(list, list->len > 0 ? ",\n{\"trigger\":{\"url-filter\":" : "{\"trigger\":{\"url-filter\":");
    sbuf_json(list, regex, strlen(regex));
    if (trigger->len > 0) {
        sbuf_addn(list, trigger->data, trigger->len);
    }
    sbuf_add(list, "},\"action\":{");
    sbuf_add(list, action);
    sbuf_add(list, "}}");
}

/* The converter's state across lines.  The three scratch buffers are one
 * rule's trigger, action and domain array, emptied for each rule rather
 * than allocated: a list has hundreds of thousands.                        */
typedef struct {
    sbuf          net_block;
    sbuf          net_except;
    sbuf          cos_rules;
    sbuf          cos_except;
    sbuf          generic;        /* generic selectors awaiting a group rule  */
    sbuf          trigger;
    sbuf          action;
    sbuf          domains;
    size_t        generic_count;
    unsigned      flags;
    filter_stats  stats;
} converter;

/* How many generic selectors share one css-display-none rule.             */
#define GENERIC_GROUP 100

/*
 * flush_generic — write the pending generic selectors as one rule.
 *
 * Inputs:
 *   c — the converter
 */
static void
flush_generic(converter *c)
{
    if (c->generic_count == 0) {
        return;
    }
    sbuf_reset(&c->trigger);
    sbuf_reset(&c->action);
    sbuf_add(&c->action, "\"type\":\"css-display-none\",\"selector\":");
    sbuf_json(&c->action, c->generic.data, c->generic.len);
    emit_rule(&c->cos_rules, &c->trigger, ".*", c->action.data != NULL ? c->action.data : "");
    sbuf_reset(&c->generic);
    c->generic_count = 0;
    c->stats.cosmetic++;
}

/*
 * selector_supported — a selector WebKit's CSS parser accepts: none of
 * uBlock's procedural operators, no HTML filter, printable ASCII or UTF-8.
 *
 * Inputs:
 *   sel — the selector
 *   len — its length
 *
 * Output:
 *   1 when usable, 0 when not.
 */
static int
selector_supported(const char *sel, size_t len)
{
    static const char *const procedural[] = {
        ":has-text(", ":xpath(", ":matches-css", ":-abp-", ":upward(", ":remove(",
        ":style(", ":watch-attr", ":min-text-length", ":others(", ":nth-ancestor(",
        ":matches-path(", ":matches-attr(", ":matches-prop(", ":if(", ":if-not(",
        ":remove-attr(", ":remove-class(", ":shadow(", "[-ext-", ":contains(",
        ":matches-media(",
    };
    if (len == 0 || sel[0] == '^' || sel[0] == '+') {
        return 0;
    }
    for (size_t i = 0; i < len; i++) {
        if ((unsigned char)sel[i] < 0x20) {
            return 0;
        }
    }
    char *copy = strndup(sel, len);
    if (copy == NULL) {
        return 0;
    }
    int ok = 1;
    for (size_t i = 0; i < sizeof procedural / sizeof procedural[0] && ok; i++) {
        ok = strstr(copy, procedural[i]) == NULL;
    }
    free(copy);
    return ok;
}

/*
 * convert_cosmetic — a "domains##selector" line.
 *
 * Inputs:
 *   c       — the converter
 *   domains — the text before "##" (may be empty)
 *   dlen    — its length
 *   sel     — the selector
 *   slen    — its length
 */
static void
convert_cosmetic(converter *c, const char *domains, size_t dlen, const char *sel, size_t slen)
{
    sel = browser_trim(sel, &slen);
    if (!selector_supported(sel, slen)) {
        c->stats.skipped++;
        return;
    }
    if (dlen == 0) {
        sbuf_add(&c->generic, c->generic_count > 0 ? ", " : "");
        sbuf_addn(&c->generic, sel, slen);
        if (++c->generic_count >= GENERIC_GROUP) {
            flush_generic(c);
        }
        return;
    }
    /* Cosmetic domains are ','-separated; add_domains reads '|'.          */
    char *list = strndup(domains, dlen);
    if (list == NULL) {
        c->stats.skipped++;
        return;
    }
    for (char *p = list; *p != '\0'; p++) {
        if (*p == ',') {
            *p = '|';
        }
    }
    sbuf_reset(&c->trigger);
    int wrote = add_domains(&c->trigger, &c->domains, list, dlen);
    free(list);
    if (!wrote) {
        c->stats.skipped++;
        return;
    }
    sbuf_reset(&c->action);
    sbuf_add(&c->action, "\"type\":\"css-display-none\",\"selector\":");
    sbuf_json(&c->action, sel, slen);
    emit_rule(&c->cos_rules, &c->trigger, ".*", c->action.data != NULL ? c->action.data : "");
    c->stats.cosmetic++;
}

/*
 * convert_network — a network rule line (options already split off).
 *
 * Inputs:
 *   c — the converter
 *   r — the parsed rule
 */
static void
convert_network(converter *c, const net_rule *r)
{
    char regex[2048];
    if (r->is_regex) {
        if ((c->flags & FILTER_NO_REGEX_RULES) || !regex_supported(r->pattern, r->pattern_len)
            || r->pattern_len + 1 > sizeof regex) {
            c->stats.skipped++;
            return;
        }
        memcpy(regex, r->pattern, r->pattern_len);
        regex[r->pattern_len] = '\0';
    } else if (filter_pattern_to_regex(r->pattern, r->pattern_len, r->match_case, regex, sizeof regex) != 0) {
        c->stats.skipped++;
        return;
    }
    if (regex[0] == '\0') {
        strcpy(regex, ".*");
    }
    unsigned types = r->types != 0 ? r->types : T_ALL;
    types &= ~r->neg_types;
    if (types == 0) {
        c->stats.skipped++;
        return;
    }
    /* Which lists this rule goes to.  An exception for the whole document
     * switches both lists off on that site; generichide only the cosmetic
     * one; everything else is a network rule.                             */
    int to_network = !(r->exception && r->generichide && r->types == 0);
    int site_wide  = r->exception && (r->generichide || r->top_document);   /* the cosmetic exception list's */

    sbuf *trigger = &c->trigger;
    sbuf_reset(trigger);
    if (r->match_case) {
        sbuf_add(trigger, ",\"url-filter-is-case-sensitive\":true");
    }
    if (site_wide) {
        /* Not "a request to this URL" but "a page at this URL": the rule's
         * pattern becomes the condition on the top document's URL.         */
        sbuf_add(trigger, ",\"if-top-url\":[");
        sbuf_json(trigger, regex, strlen(regex));
        sbuf_add(trigger, "]");
        strcpy(regex, ".*");
    } else {
        if (types != T_ALL) {
            add_types(trigger, types);
        }
        if (r->top_document != r->child_document && (types & T_DOCUMENT)) {
            sbuf_add(trigger, r->top_document ? ",\"load-context\":[\"top-frame\"]"
                                              : ",\"load-context\":[\"child-frame\"]");
        }
        if (r->third_party != 0) {
            sbuf_add(trigger, r->third_party > 0 ? ",\"load-type\":[\"third-party\"]"
                                                 : ",\"load-type\":[\"first-party\"]");
        }
        if (r->domains != NULL && !add_domains(trigger, &c->domains, r->domains, r->domains_len)) {
            /* Every domain was unusable: the rule would apply everywhere. */
            c->stats.skipped++;
            return;
        }
    }
    if (!r->exception && strcmp(regex, ".*") == 0 && trigger->len == 0) {
        c->stats.skipped++;                      /* would block every request */
        return;
    }
    if (!r->exception && c->stats.network >= FILTER_MAX_RULES) {
        c->stats.skipped++;
        return;
    }
    if (to_network) {
        emit_rule(r->exception ? &c->net_except : &c->net_block, trigger, regex,
                  r->exception ? "\"type\":\"ignore-previous-rules\"" : "\"type\":\"block\"");
        if (r->exception) {
            c->stats.exceptions++;
        } else {
            c->stats.network++;
        }
    }
    if (site_wide) {
        emit_rule(&c->cos_except, trigger, regex, "\"type\":\"ignore-previous-rules\"");
        c->stats.exceptions++;
    }
}

/*
 * span_to — the index of the first of some characters in a line, from an
 * offset: strcspn bounded by the line's length (lines are not
 * NUL-terminated).
 *
 * Inputs:
 *   line  — the line
 *   len   — its length
 *   from  — where to start
 *   stops — the characters looked for
 *
 * Output:
 *   the index, or len when none is found.
 */
static size_t
span_to(const char *line, size_t len, size_t from, const char *stops)
{
    size_t i = from;
    while (i < len && strchr(stops, line[i]) == NULL) {
        i++;
    }
    return i;
}

/*
 * convert_line — classify and convert one trimmed line.
 *
 * Inputs:
 *   c    — the converter
 *   line — the line, trimmed
 *   len  — its length
 */
static void
convert_line(converter *c, const char *line, size_t len)
{
    if (len == 0 || line[0] == '!' || line[0] == '[') {
        return;
    }
    if (line[0] == '#' && !(len > 1 && (line[1] == '#' || line[1] == '@' || line[1] == '?' || line[1] == '$' || line[1] == '%'))) {
        return;                                   /* a hosts-file comment   */
    }
    c->stats.lines++;

    /* Cosmetic: the first "#" that starts one of uBlock's separators.      */
    for (size_t i = 0; i + 1 < len; i++) {
        if (line[i] != '#') {
            continue;
        }
        char k = line[i + 1];
        if (k == '#') {
            if (i + 2 < len && (line[i + 2] == '+' || line[i + 2] == '^')) {
                c->stats.skipped++;               /* scriptlet, HTML filter */
                return;
            }
            convert_cosmetic(c, line, i, line + i + 2, len - i - 2);
            return;
        }
        if (k == '@' || k == '?' || k == '$' || k == '%') {
            c->stats.skipped++;                   /* exception, procedural, style */
            return;
        }
    }

    /* A hosts-file line: an address, blanks, a host.                        */
    if (isdigit((unsigned char)line[0]) || line[0] == ':') {
        size_t a = span_to(line, len, 0, " \t");
        if (a < len && (option_is(line, a, "0.0.0.0") || option_is(line, a, "127.0.0.1")
                        || option_is(line, a, "::1") || option_is(line, a, "::"))) {
            size_t h = a;
            while (h < len && isspace((unsigned char)line[h])) {
                h++;
            }
            size_t hl = span_to(line, len, h, " \t#") - h;
            if (hl == 0 || option_is(line + h, hl, "localhost") || option_is(line + h, hl, "broadcasthost")
                || option_is(line + h, hl, "local") || (hl > 4 && strncmp(line + h, "ip6-", 4) == 0)) {
                c->stats.skipped++;
                return;
            }
            char host_rule[600];
            if (hl + 4 > sizeof host_rule) {
                c->stats.skipped++;
                return;
            }
            snprintf(host_rule, sizeof host_rule, "||%.*s^", (int)hl, line + h);
            net_rule r = { .pattern = host_rule, .pattern_len = hl + 3 };
            convert_network(c, &r);
            return;
        }
    }

    net_rule r = { 0 };
    if (len >= 2 && line[0] == '@' && line[1] == '@') {
        r.exception = 1;
        line += 2;
        len  -= 2;
    }
    /* Options follow the last '$' that starts no path (a value never holds
     * '/'); a regex rule's options follow "/$".                             */
    const char *opts     = NULL;
    size_t      opts_len = 0;
    if (len >= 2 && line[0] == '/') {
        if (line[len - 1] == '/') {
            r.is_regex = 1;
        } else {
            const char *d = memchr(line, '$', len);
            while (d != NULL) {
                if (d > line + 1 && d[-1] == '/') {
                    opts     = d + 1;
                    opts_len = (size_t)(line + len - opts);
                    len      = (size_t)(d - line);
                    r.is_regex = 1;
                    break;
                }
                d = memchr(d + 1, '$', (size_t)(line + len - d - 1));
            }
        }
        if (r.is_regex) {
            r.pattern     = line + 1;
            r.pattern_len = len - 2;
        }
    }
    if (!r.is_regex) {
        const char *d = NULL;
        for (size_t i = len; i-- > 0;) {
            if (line[i] == '$') {
                d = line + i;
                break;
            }
        }
        /* A line that is only options ("$script,third-party") has an empty
         * pattern: every URL.                                              */
        if (d != NULL && memchr(d, '/', (size_t)(line + len - d)) == NULL) {
            opts     = d + 1;
            opts_len = (size_t)(line + len - opts);
            len      = (size_t)(d - line);
        }
        r.pattern     = line;
        r.pattern_len = len;
    }
    if (opts != NULL && parse_options(&r, opts, opts_len) != 0) {
        c->stats.skipped++;
        return;
    }
    if (r.pattern_len == 0 && opts == NULL) {
        c->stats.skipped++;
        return;
    }
    convert_network(c, &r);
}

/*
 * assemble — join two rule buffers into one JSON array.
 *
 * Inputs:
 *   first, second — the buffers (either may be empty)
 *
 * Output:
 *   malloc'd JSON array text, or NULL on allocation failure.
 */
static char *
assemble(const sbuf *first, const sbuf *second)
{
    sbuf out = { 0 };
    sbuf_add(&out, "[");
    if (first->len > 0) {
        sbuf_addn(&out, first->data, first->len);
    }
    if (second->len > 0) {
        if (first->len > 0) {
            sbuf_add(&out, ",\n");
        }
        sbuf_addn(&out, second->data, second->len);
    }
    sbuf_add(&out, "]");
    if (out.failed) {
        sbuf_free(&out);
        return NULL;
    }
    return out.data;
}

/* filter_list_convert — see filter_list.h.                                  */
int
filter_list_convert(const char *text, size_t len, unsigned flags, filter_output *out)
{
    converter c = { 0 };
    c.flags = flags;
    memset(out, 0, sizeof *out);

    size_t i = 0;
    while (i < len) {
        size_t end = i;
        while (end < len && text[end] != '\n') {
            end++;
        }
        const char *line = text + i;
        size_t      n    = end - i;
        i = end + 1;
        line = browser_trim(line, &n);
        convert_line(&c, line, n);
    }
    flush_generic(&c);

    int failed = c.net_block.failed || c.net_except.failed || c.cos_rules.failed || c.cos_except.failed || c.generic.failed
              || c.trigger.failed || c.action.failed || c.domains.failed;
    out->network_json  = failed ? NULL : assemble(&c.net_block, &c.net_except);
    out->cosmetic_json = failed ? NULL : assemble(&c.cos_rules, &c.cos_except);
    out->stats         = c.stats;
    sbuf_free(&c.net_block);
    sbuf_free(&c.net_except);
    sbuf_free(&c.cos_rules);
    sbuf_free(&c.cos_except);
    sbuf_free(&c.generic);
    sbuf_free(&c.trigger);
    sbuf_free(&c.action);
    sbuf_free(&c.domains);
    if (out->network_json == NULL || out->cosmetic_json == NULL) {
        filter_output_free(out);
        return -1;
    }
    return 0;
}

/* filter_output_free — see filter_list.h.                                   */
void
filter_output_free(filter_output *out)
{
    if (out == NULL) {
        return;
    }
    free(out->network_json);
    free(out->cosmetic_json);
    memset(out, 0, sizeof *out);
}
