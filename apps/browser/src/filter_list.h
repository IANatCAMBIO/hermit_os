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
 * patterns with non-ASCII characters, generic selectors ending in "~ *"
 * (they slow the layout of every page with long lists; kept when the rule
 * names a site), and whatever this converter does not know.
 *
 * Several filter lists convert into ONE pair of rule lists, so an
 * exception in one list (uBlock's "unbreak" list, its fixes for EasyList)
 * reaches the blocks of every other: WebKit's ignore-previous-rules acts
 * only on the rules before it in its own rule list.  The pair is the
 * NETWORK list (block, then every ignore-previous-rules) and the COSMETIC
 * list (css-display-none, then its exceptions); either may be empty
 * ("[]").  A rule already written, by this list or an earlier one, is not
 * written again and is counted in `duplicates`; so is a generic selector
 * already pending.  Order within each part does not change how fast
 * WebKit matches (it compiles every pattern into one automaton); only
 * blocks-before-exceptions matters, and that is kept.
 *
 * WebKit allows 150,000 rules per list: blocking rules past
 * FILTER_MAX_BLOCKS and exceptions past FILTER_MAX_EXCEPTIONS are skipped,
 * which leaves room for the caller's own exceptions (the user's allows).
 *
 * Plain C; a converter is used by one thread at a time.
 */

#ifndef BROWSER_FILTER_LIST_H
#define BROWSER_FILTER_LIST_H

#include <stddef.h>

/* WebKit's cap on rules in one list, split between the parts.             */
#define FILTER_MAX_BLOCKS     140000
#define FILTER_MAX_EXCEPTIONS 9000

/* The converter's output version: raised with any change to what a filter
 * line converts to, so rules compiled by an older converter are made again
 * (adblock's merge key carries it).  2: page-wide exceptions keep their
 * domain= and never hold on every page.  3: generic "~ *" selectors are
 * skipped, and "||host^" ends in a plain separator.                        */
#define FILTER_CONVERTER_VERSION 3

/* filter_converter_new's flags.                                             */
enum {
    FILTER_NO_REGEX_RULES = 1 << 0,   /* leave "/regex/" rules out: the retry
                                         when WebKit refused a list, since its
                                         regex dialect is narrower than any
                                         list of what it accepts            */
};

/* What a conversion did, for one filter list or all of them.               */
typedef struct {
    size_t lines;         /* filter lines seen (comments and headers aside) */
    size_t network;       /* blocking rules written                          */
    size_t exceptions;    /* ignore-previous-rules written, both lists       */
    size_t cosmetic;      /* hiding selectors written (generic ones share a
                             rule a hundred at a time)                      */
    size_t duplicates;    /* lines whose rule was already written            */
    size_t skipped;       /* lines not expressed                             */
} filter_stats;

/* The result: two JSON arrays and the counts of every list added.  Free
 * with filter_output_free.                                                 */
typedef struct {
    char        *network_json;
    char        *cosmetic_json;
    filter_stats stats;
} filter_output;

/* A conversion under way: filter lists added one by one into one pair.     */
typedef struct filter_converter filter_converter;

/*
 * filter_converter_new — start a conversion.
 *
 * Inputs:
 *   flags — FILTER_NO_REGEX_RULES, or 0
 *
 * Output:
 *   the converter (filter_converter_free), or NULL when memory ran out.
 */
filter_converter *filter_converter_new(unsigned flags);

/*
 * filter_converter_add — convert one filter list into the pair, after the
 * lists added before it.
 *
 * Inputs:
 *   c     — the converter
 *   text  — the list's text (need not be NUL-terminated)
 *   len   — its length in bytes
 *   stats — out: what this list contributed; may be NULL
 *
 * Output:
 *   0 on success, -1 when memory ran out (the converter is then spent:
 *   filter_converter_finish fails).
 */
int filter_converter_add(filter_converter *c, const char *text, size_t len, filter_stats *stats);

/*
 * filter_converter_finish — the two JSON arrays of everything added.  The
 * converter is still to be freed.
 *
 * Inputs:
 *   c   — the converter
 *   out — out: the arrays and the summed counts; always initialised
 *
 * Output:
 *   0 on success, -1 when memory ran out (out is then empty).
 */
int filter_converter_finish(filter_converter *c, filter_output *out);

/*
 * filter_converter_free — release a converter.
 *
 * Inputs:
 *   c — the converter, or NULL (ignored)
 */
void filter_converter_free(filter_converter *c);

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
 * $match-case (match_case).  The "^" of a rule that is only a host
 * ("||host^") is the separator alone: WebKit always gives a host its "/" or
 * ":", and allowing for the end of the URL in 109,000 such rules made every
 * request's match about a hundred times slower.  Exposed for the tests.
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
