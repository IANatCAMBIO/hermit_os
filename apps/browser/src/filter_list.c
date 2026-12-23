/*
 * filter_list.c — see filter_list.h.
 *
 * The converter walks each list once.  Every line becomes at most one rule
 * in one of four buffers — network blocks, network exceptions, cosmetic
 * rules, cosmetic exceptions — shared by every list added, and the two
 * JSON arrays are assembled at the end, blocks before exceptions, so an
 * exception always follows what it excepts whatever list it came from.
 * Each buffer has a set of the rules in it (seen_set), so a rule written
 * once is not written again; generic selectors have a set of their own.
 */

#include "filter_list.h"
#include "browser_paths.h"

#include <ctype.h>
#include <stdint.h>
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

/* ── A set of the spans written to a buffer ─────────────────────────────── */

/* One span: where it is in its buffer and its hash.  len 0 is an empty
 * slot (a rule or selector is never empty).                                */
typedef struct {
    uint64_t hash;
    size_t   off;
    size_t   len;
} seen_slot;

/* Open addressing, linear probing, at most half full.  The spans stay in
 * the buffer they were written to, so the set holds no copies.             */
typedef struct {
    seen_slot *slots;
    size_t     cap;       /* a power of two, or 0                           */
    size_t     count;
    int        failed;    /* an allocation failed: the set is void          */
} seen_set;

/*
 * span_hash — FNV-1a over a span.
 *
 * Inputs:
 *   s — the bytes
 *   n — how many
 *
 * Output:
 *   the hash.
 */
static uint64_t
span_hash(const char *s, size_t n)
{
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < n; i++) {
        h ^= (unsigned char)s[i];
        h *= 1099511628211ULL;
    }
    return h;
}

/*
 * seen_grow — double a set's room (or make its first), rehashing.
 *
 * Inputs:
 *   set — the set
 *
 * Output:
 *   0 on success, -1 when memory ran out (the set is then void).
 */
static int
seen_grow(seen_set *set)
{
    size_t     cap   = set->cap ? set->cap * 2 : 4096;
    seen_slot *slots = calloc(cap, sizeof *slots);
    if (slots == NULL) {
        set->failed = 1;
        return -1;
    }
    for (size_t i = 0; i < set->cap; i++) {
        if (set->slots[i].len == 0) {
            continue;
        }
        size_t k = (size_t)set->slots[i].hash & (cap - 1);
        while (slots[k].len != 0) {
            k = (k + 1) & (cap - 1);
        }
        slots[k] = set->slots[i];
    }
    free(set->slots);
    set->slots = slots;
    set->cap   = cap;
    return 0;
}

/*
 * seen_insert — add a span of a buffer to its set unless an equal span is
 * already there.
 *
 * Inputs:
 *   set   — the set
 *   store — the buffer the set's spans are in
 *   off   — the span's offset in it
 *   len   — its length, not 0
 *
 * Output:
 *   1 when added (it is new), 0 when an equal span was there, -1 when
 *   memory ran out.
 */
static int
seen_insert(seen_set *set, const sbuf *store, size_t off, size_t len)
{
    if (set->failed || ((set->count + 1) * 2 > set->cap && seen_grow(set) != 0)) {
        return -1;
    }
    uint64_t    hash = span_hash(store->data + off, len);
    size_t      k    = (size_t)hash & (set->cap - 1);
    while (set->slots[k].len != 0) {
        const seen_slot *e = &set->slots[k];
        if (e->hash == hash && e->len == len && memcmp(store->data + e->off, store->data + off, len) == 0) {
            return 0;
        }
        k = (k + 1) & (set->cap - 1);
    }
    set->slots[k] = (seen_slot){ .hash = hash, .off = off, .len = len };
    set->count++;
    return 1;
}

/*
 * seen_free — release a set.
 *
 * Inputs:
 *   set — the set
 */
static void
seen_free(seen_set *set)
{
    free(set->slots);
    memset(set, 0, sizeof *set);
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

/*
 * is_host_rule — a pattern that is one host and nothing more: "||host^".
 *
 * Inputs:
 *   pattern — the pattern
 *   len     — its length
 *
 * Output:
 *   1 when it is, 0 when not.
 */
static int
is_host_rule(const char *pattern, size_t len)
{
    if (len < 4 || pattern[0] != '|' || pattern[1] != '|' || pattern[len - 1] != '^') {
        return 0;
    }
    for (size_t i = 2; i + 1 < len; i++) {
        unsigned char c = (unsigned char)pattern[i];
        if (c >= 0x80 || (!isalnum(c) && c != '.' && c != '-' && c != '_')) {
            return 0;
        }
    }
    return 1;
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
            PUT(i + 1 == len && !is_host_rule(pattern, len) ? "([^a-zA-Z0-9_.%-].*)?$" : "[^a-zA-Z0-9_.%-]");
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
 * emit_rule — append one rule to a list buffer, comma-separated, unless the
 * same rule is in it already.
 *
 * Inputs:
 *   list    — the buffer
 *   seen    — the set of the rules in it; NULL to append without looking
 *   trigger — the trigger's members, after "url-filter" (may be empty)
 *   regex   — the url-filter
 *   action  — the action object's members, e.g. "\"type\":\"block\""
 *
 * Output:
 *   1 when written, 0 when it was a duplicate (the buffer is as it was).
 *   Memory running out is the buffer's or the set's failed flag.
 */
static int
emit_rule(sbuf *list, seen_set *seen, const sbuf *trigger, const char *regex, const char *action)
{
    size_t before = list->len;
    if (before > 0) {
        sbuf_add(list, ",\n");
    }
    size_t start = list->len;
    sbuf_add(list, "{\"trigger\":{\"url-filter\":");
    sbuf_json(list, regex, strlen(regex));
    if (trigger->len > 0) {
        sbuf_addn(list, trigger->data, trigger->len);
    }
    sbuf_add(list, "},\"action\":{");
    sbuf_add(list, action);
    sbuf_add(list, "}}");
    if (seen == NULL || list->failed || seen_insert(seen, list, start, list->len - start) != 0) {
        return 1;
    }
    list->len = before;
    list->data[before] = '\0';
    return 0;
}

/* The converter's state across lines and lists.  The three scratch
 * buffers are one rule's trigger, action and domain array, emptied for each
 * rule rather than allocated: a list has hundreds of thousands.            */
struct filter_converter {
    sbuf          net_block;
    sbuf          net_except;
    sbuf          cos_rules;
    sbuf          cos_except;
    seen_set      seen_block;     /* the rules in each of the four            */
    seen_set      seen_except;
    seen_set      seen_cos;
    seen_set      seen_cos_except;
    sbuf          selectors;      /* every generic selector taken, '\n' after each */
    seen_set      seen_selectors;
    sbuf          generic;        /* generic selectors awaiting a group rule  */
    sbuf          trigger;
    sbuf          page_trigger;   /* a page-wide exception's: the page it holds on */
    sbuf          action;
    sbuf          domains;
    size_t        generic_count;
    unsigned      flags;
    filter_stats  stats;          /* every list's, summed                     */
};

/* How many generic selectors share one css-display-none rule.             */
#define GENERIC_GROUP 100

/*
 * flush_generic — write the pending generic selectors as one rule.
 *
 * Inputs:
 *   c — the converter
 */
static void
flush_generic(filter_converter *c)
{
    if (c->generic_count == 0) {
        return;
    }
    sbuf_reset(&c->trigger);
    sbuf_reset(&c->action);
    sbuf_add(&c->action, "\"type\":\"css-display-none\",\"selector\":");
    sbuf_json(&c->action, c->generic.data, c->generic.len);
    emit_rule(&c->cos_rules, NULL, &c->trigger, ".*", c->action.data != NULL ? c->action.data : "");
    sbuf_reset(&c->generic);
    c->generic_count = 0;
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
 * hides_all_siblings — a selector ending in "~ *".  Matching one walks back
 * over the earlier siblings of every element on the page, so its cost
 * grows with the square of the longest run of siblings.
 *
 * Inputs:
 *   sel — the selector, trimmed
 *   len — its length
 *
 * Output:
 *   1 when it ends so, 0 when not.
 */
static int
hides_all_siblings(const char *sel, size_t len)
{
    if (len == 0 || sel[len - 1] != '*') {
        return 0;
    }
    len--;
    while (len > 0 && (sel[len - 1] == ' ' || sel[len - 1] == '\t')) {
        len--;
    }
    return len > 0 && sel[len - 1] == '~';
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
convert_cosmetic(filter_converter *c, const char *domains, size_t dlen, const char *sel, size_t slen)
{
    sel = browser_trim(sel, &slen);
    if (!selector_supported(sel, slen) || (dlen == 0 && hides_all_siblings(sel, slen))) {
        c->stats.skipped++;
        return;
    }
    if (dlen == 0) {
        size_t start = c->selectors.len;
        sbuf_addn(&c->selectors, sel, slen);
        int fresh = c->selectors.failed ? -1 : seen_insert(&c->seen_selectors, &c->selectors, start, slen);
        if (fresh == 0) {
            c->selectors.len = start;
            c->selectors.data[start] = '\0';
            c->stats.duplicates++;
            return;
        }
        sbuf_addn(&c->selectors, "\n", 1);
        c->stats.cosmetic++;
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
    if (emit_rule(&c->cos_rules, &c->seen_cos, &c->trigger, ".*", c->action.data != NULL ? c->action.data : "")) {
        c->stats.cosmetic++;
    } else {
        c->stats.duplicates++;
    }
}

/*
 * convert_network — a network rule line (options already split off).
 *
 * Inputs:
 *   c — the converter
 *   r — the parsed rule
 */
static void
convert_network(filter_converter *c, const net_rule *r)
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
     * one; everything else is a network rule.  "@@…$ghide,xhr" is both: a
     * cosmetic exception for the page and a network one for its XHRs.    */
    int to_network = !(r->exception && r->generichide && r->types == 0);
    int page_wide  = r->exception && (r->generichide || r->top_document);   /* the cosmetic exception list's */
    int net_page   = to_network && r->exception && r->top_document;         /* the network rule holds on the page */

    /* A page-wide exception names pages, not requests.  The pages are
     * domain= when given (WebKit matches if-domain against the top
     * document's host), else the rule's pattern as the top document's URL;
     * WebKit takes only one of the two in a trigger, so with both the
     * domains win.  A condition that holds on every page ("@@*$ghide",
     * or every domain unusable) would switch the blocker off everywhere:
     * such a rule is skipped.                                             */
    sbuf *page = &c->page_trigger;
    sbuf_reset(page);
    if (page_wide) {
        if (r->domains != NULL) {
            if (!add_domains(page, &c->domains, r->domains, r->domains_len)) {
                c->stats.skipped++;
                return;
            }
        } else if (strcmp(regex, ".*") != 0) {
            sbuf_add(page, ",\"if-top-url\":[");
            sbuf_json(page, regex, strlen(regex));
            sbuf_add(page, "]");
        } else {
            c->stats.skipped++;
            return;
        }
    }

    sbuf *trigger = &c->trigger;
    sbuf_reset(trigger);
    if (to_network && !net_page) {
        if (r->match_case) {
            sbuf_add(trigger, ",\"url-filter-is-case-sensitive\":true");
        }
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
    /* A block of every URL needs some condition; an exception for every URL
     * needs a site, or it would undo blocks of its types everywhere.      */
    if (to_network && !net_page && strcmp(regex, ".*") == 0
        && (r->exception ? r->domains == NULL : trigger->len == 0)) {
        c->stats.skipped++;
        return;
    }
    if (r->exception ? c->stats.exceptions >= FILTER_MAX_EXCEPTIONS : c->stats.network >= FILTER_MAX_BLOCKS) {
        c->stats.skipped++;
        return;
    }
    int wrote = 0;
    if (to_network) {
        if (r->exception) {
            if (emit_rule(&c->net_except, &c->seen_except, net_page ? page : trigger, net_page ? ".*" : regex,
                          "\"type\":\"ignore-previous-rules\"")) {
                c->stats.exceptions++;
                wrote = 1;
            }
        } else if (emit_rule(&c->net_block, &c->seen_block, trigger, regex, "\"type\":\"block\"")) {
            c->stats.network++;
            wrote = 1;
        }
    }
    if (page_wide && emit_rule(&c->cos_except, &c->seen_cos_except, page, ".*", "\"type\":\"ignore-previous-rules\"")) {
        c->stats.exceptions++;
        wrote = 1;
    }
    if (!wrote) {
        c->stats.duplicates++;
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
convert_line(filter_converter *c, const char *line, size_t len)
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

/*
 * converter_failed — has any of a converter's buffers or sets run out of
 * memory?
 *
 * Inputs:
 *   c — the converter
 *
 * Output:
 *   1 when one has, else 0.
 */
static int
converter_failed(const filter_converter *c)
{
    return c->net_block.failed || c->net_except.failed || c->cos_rules.failed || c->cos_except.failed
        || c->selectors.failed || c->generic.failed || c->trigger.failed || c->page_trigger.failed || c->action.failed
        || c->domains.failed
        || c->seen_block.failed || c->seen_except.failed || c->seen_cos.failed || c->seen_cos_except.failed
        || c->seen_selectors.failed;
}

/* filter_converter_new — see filter_list.h.                                 */
filter_converter *
filter_converter_new(unsigned flags)
{
    filter_converter *c = calloc(1, sizeof *c);
    if (c != NULL) {
        c->flags = flags;
    }
    return c;
}

/* filter_converter_add — see filter_list.h.                                 */
int
filter_converter_add(filter_converter *c, const char *text, size_t len, filter_stats *stats)
{
    filter_stats before = c->stats;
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
        convert_line(c, line, n);
    }
    if (stats != NULL) {
        *stats = (filter_stats){
            .lines      = c->stats.lines - before.lines,
            .network    = c->stats.network - before.network,
            .exceptions = c->stats.exceptions - before.exceptions,
            .cosmetic   = c->stats.cosmetic - before.cosmetic,
            .duplicates = c->stats.duplicates - before.duplicates,
            .skipped    = c->stats.skipped - before.skipped,
        };
    }
    return converter_failed(c) ? -1 : 0;
}

/* filter_converter_finish — see filter_list.h.                              */
int
filter_converter_finish(filter_converter *c, filter_output *out)
{
    memset(out, 0, sizeof *out);
    flush_generic(c);
    if (converter_failed(c)) {
        return -1;
    }
    out->network_json  = assemble(&c->net_block, &c->net_except);
    out->cosmetic_json = assemble(&c->cos_rules, &c->cos_except);
    out->stats         = c->stats;
    if (out->network_json == NULL || out->cosmetic_json == NULL) {
        filter_output_free(out);
        return -1;
    }
    return 0;
}

/* filter_converter_free — see filter_list.h.                                */
void
filter_converter_free(filter_converter *c)
{
    if (c == NULL) {
        return;
    }
    sbuf *bufs[] = { &c->net_block, &c->net_except, &c->cos_rules, &c->cos_except, &c->selectors,
                     &c->generic, &c->trigger, &c->page_trigger, &c->action, &c->domains };
    for (size_t i = 0; i < sizeof bufs / sizeof bufs[0]; i++) {
        sbuf_free(bufs[i]);
    }
    seen_set *sets[] = { &c->seen_block, &c->seen_except, &c->seen_cos, &c->seen_cos_except, &c->seen_selectors };
    for (size_t i = 0; i < sizeof sets / sizeof sets[0]; i++) {
        seen_free(sets[i]);
    }
    free(c);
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
