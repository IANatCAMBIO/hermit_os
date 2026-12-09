/*
 * filter_list — turn an ad-blocking filter list in the Adblock Plus /
 * uBlock Origin syntax (EasyList, EasyPrivacy, uBlock's own filters, a
 * hosts file) into WebKit content-blocker rules, the JSON that
 * WKContentRuleListStore compiles and WebKit's network process applies to
 * every request before it is made.  The blocking itself is therefore
 * WebKit's, as Safari's content blockers are: nothing runs per request in
 * the app.
 *
 * What is expressed, with the semantics uBlock gives it:
 *   - network rules: "||host^", "|http://…", "…/ads/" + a star, "/regex/", with the
 *     options script, image, stylesheet (css), font, media, popup
 *     (popunder), ping (beacon), websocket, xmlhttprequest (xhr), other,
 *     object, subdocument (frame), document (doc), all, their negations
 *     "~type", third-party (3p), ~third-party (first-party, 1p),
 *     domain=a|~b (from=), match-case, and the no-ops important, _ and
 *     redirect= (the request is blocked; nothing is served in its place);
 *   - exceptions "@@…", which uBlock applies whatever their position, so
 *     they are written after every blocking rule of the same list; an
 *     "@@…$document" exception switches the whole list off on that site;
 *   - cosmetic rules "##selector" and "a.com,~b.com##selector" (elements
 *     hidden with display: none), and "@@…$generichide" / "$elemhide"
 *     exceptions, which switch the cosmetic rules off on a site;
 *   - hosts-file lines "0.0.0.0 host" / "127.0.0.1 host" as "||host^".
 *
 * What is not, and is counted in `skipped`: uBlock's scriptlets (##+js),
 * procedural cosmetic filters (:has-text(), :xpath(), :style(), …), HTML
 * filters (##^), cosmetic exceptions (#@#), the options removeparam, csp,
 * header, denyallow, to, method, badfilter, redirect-rule (without a
 * block), specifichide, genericblock, regex rules using lookahead,
 * backreferences, alternation, \d-style classes, {n,m} quantifiers or
 * anchors away from the ends (WebKit's regex dialect has none of these),
 * patterns with non-ASCII characters, and whatever this converter does not
 * know.
 *
 * Two rule lists come out of one filter list, so a site exception can
 * switch one off without the other: the NETWORK list (block and
 * ignore-previous-rules) and the COSMETIC list (css-display-none and its
 * exceptions).  Either may be empty ("[]").  WebKit allows 150,000 rules
 * per list; blocking rules past FILTER_MAX_RULES are skipped.
 *
 * Plain C, no allocation beyond the output; safe from any thread.
 */

#ifndef BROWSER_FILTER_LIST_H
#define BROWSER_FILTER_LIST_H

#include <stddef.h>

/* WebKit's cap on rules in one list, less room for the exceptions.        */
#define FILTER_MAX_RULES 149000

/* filter_list_convert's flags.                                              */
enum {
    FILTER_NO_REGEX_RULES = 1 << 0,   /* leave "/regex/" rules out: the retry
                                         when WebKit refused a list, since its
                                         regex dialect is narrower than any
                                         list of what it accepts            */
};

/* What a conversion did.                                                    */
typedef struct {
    size_t lines;         /* filter lines seen (comments and headers aside) */
    size_t network;       /* blocking rules written                          */
    size_t exceptions;    /* ignore-previous-rules written, both lists       */
    size_t cosmetic;      /* css-display-none rules written (generic
                             selectors are grouped, so fewer than lines)    */
    size_t skipped;       /* lines not expressed                             */
} filter_stats;

/* The result: two JSON arrays and the counts.  Free with filter_output_free. */
typedef struct {
    char        *network_json;
    char        *cosmetic_json;
    filter_stats stats;
} filter_output;

/*
 * filter_list_convert — convert one filter list.
 *
 * Inputs:
 *   text  — the list's text (need not be NUL-terminated)
 *   len   — its length in bytes
 *   flags — FILTER_NO_REGEX_RULES, or 0
 *   out   — out: the two JSON arrays and the counts; always initialised
 *
 * Output:
 *   0 on success, -1 when memory ran out (out is then empty).
 */
int filter_list_convert(const char *text, size_t len, unsigned flags, filter_output *out);

/*
 * filter_output_free — free a result and reset it to empty.
 *
 * Inputs:
 *   out — the result, or NULL (ignored)
 */
void filter_output_free(filter_output *out);

/*
 * filter_pattern_to_regex — the url-filter regular expression for an ABP
 * URL pattern: "||" is the start of a host (any scheme, any subdomain),
 * "|" at either end anchors, "*" is any run, "^" is a separator (any
 * character that is not a letter, digit, '_', '-', '.' or '%', or the end
 * of the URL), everything else is literal, lowercased unless the rule is
 * $match-case (match_case).  Exposed for the tests.
 *
 * Inputs:
 *   pattern  — the pattern
 *   len      — its length
 *   out      — receives the regex
 *   out_size — size of out
 *
 * Output:
 *   0 on success; -1 when the pattern cannot be expressed (a non-ASCII
 *   character) or does not fit.
 */
int filter_pattern_to_regex(const char *pattern, size_t len, int match_case, char *out, size_t out_size);

#endif /* BROWSER_FILTER_LIST_H */
