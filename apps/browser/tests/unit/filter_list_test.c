/*
 * filter_list_test — the ABP/uBlock → WebKit content-rule converter: the
 * pattern-to-regex rules, the option handling, the two lists, the skips,
 * and several lists merged into one pair with their duplicates dropped.
 */

#include "check.h"
#include "filter_list.h"

/*
 * expect_regex — a pattern and the url-filter it should become.
 */
static void
expect_regex(const char *pattern, const char *want)
{
    char out[1024];
    int  rc = filter_pattern_to_regex(pattern, strlen(pattern), 0, out, sizeof out);
    char what[300];
    snprintf(what, sizeof what, "regex of %s", pattern);
    check(rc == 0, what);
    if (rc == 0) {
        check_str(out, want, what);
    }
}

/*
 * convert_flags — run a converter over one list and return the result.
 *
 * Inputs:
 *   list  — the list's text
 *   flags — filter_converter_new's
 *
 * Output:
 *   the result (filter_output_free).
 */
static filter_output
convert_flags(const char *list, unsigned flags)
{
    filter_output     out = { 0 };
    filter_converter *c = filter_converter_new(flags);
    check(c != NULL && filter_converter_add(c, list, strlen(list), NULL) == 0 && filter_converter_finish(c, &out) == 0,
          "convert: succeeds");
    filter_converter_free(c);
    return out;
}

/*
 * convert — convert_flags with no flags.
 */
static filter_output
convert(const char *list)
{
    return convert_flags(list, 0);
}

/*
 * count — how many times a text occurs in a JSON array.
 */
static size_t
count(const char *json, const char *text)
{
    size_t n = 0;
    for (const char *p = json; p != NULL && (p = strstr(p, text)) != NULL; p++) {
        n++;
    }
    return n;
}

/*
 * has — does a JSON array contain a text?
 */
static int
has(const char *json, const char *text)
{
    return json != NULL && strstr(json, text) != NULL;
}

int
main(void)
{
    expect_regex("||example.com^", "^[^:]+:(//)?([^/]+\\.)?example\\.com[^a-zA-Z0-9_.%-]");
    expect_regex("||example.com/ads^", "^[^:]+:(//)?([^/]+\\.)?example\\.com/ads([^a-zA-Z0-9_.%-].*)?$");
    expect_regex("|http://ads.", "^http://ads\\.");
    expect_regex("/banner/*/img|", "/banner/.*/img$");
    expect_regex("ad^size=", "ad[^a-zA-Z0-9_.%-]size=");
    expect_regex("a.b?c(d)", "a\\.b\\?c\\(d\\)");
    expect_regex("UPPER", "upper");
    {
        char kept[16];
        check(filter_pattern_to_regex("UPPER", 5, 1, kept, sizeof kept) == 0 && strcmp(kept, "UPPER") == 0,
              "regex: $match-case keeps the pattern's case");
    }
    char small[4];
    check(filter_pattern_to_regex("||example.com^", 14, 0, small, sizeof small) != 0, "regex: too small is refused");
    check(filter_pattern_to_regex("caf\xc3\xa9", 5, 0, small, sizeof small) != 0, "regex: non-ASCII is refused");

    filter_output out = convert(
        "! a comment\n"
        "[Adblock Plus 2.0]\n"
        "||ads.example.com^\n"
        "||tracker.example.com^$third-party,script\n"
        "/banner/*/img$image,domain=a.com|~b.com\n"
        "@@||example.com/allowed.js$script\n"
        "@@||trusted.com^$document\n"
        "@@||generic.com^$generichide\n"
        "||removeme.com^$removeparam=x\n"
        "||weird.com^$csp=default-src\n"
        "example.com##.ad-banner\n"
        "##.generic-ad\n"
        "~news.com##.not-on-news\n"
        "example.com##+js(abort-on-property-read, x)\n"
        "example.com#@#.exception\n"
        "example.com##.ad:has-text(Sponsored)\n"
        "0.0.0.0 hostsfile.example\n"
        "127.0.0.1 localhost\n"
        "/^https?:\\/\\/[a-z]+\\.evil\\.com\\//$script\n"
        "/bad(?=lookahead)/\n"
        "||match.case.com^$match-case\n"
        "||all.types.com^$~image\n"
        "||noop.com^$important,redirect=noopjs\n");
    check(out.stats.lines == 21, "convert: 21 filter lines seen");
    if (out.stats.lines != 21) printf("     lines=%zu\n", out.stats.lines);
    check(out.stats.network == 8, "convert: 8 blocking rules (hosts line, regex, match-case, ~image, noop included)");
    if (out.stats.network != 8) printf("     network=%zu\n", out.stats.network);
    check(out.stats.exceptions == 4, "convert: 4 exceptions (script, document in both lists, generichide)");
    if (out.stats.exceptions != 4) printf("     exceptions=%zu\n", out.stats.exceptions);
    check(out.stats.cosmetic == 3, "convert: 3 hiding selectors (one domain, one generic, one negated domain)");
    if (out.stats.cosmetic != 3) printf("     cosmetic=%zu\n", out.stats.cosmetic);
    check(out.stats.skipped == 7, "convert: 7 skipped (removeparam, csp, scriptlet, exception, procedural, lookahead, localhost)");
    if (out.stats.skipped != 7) printf("     skipped=%zu\n", out.stats.skipped);

    const char *net = out.network_json;
    check(has(net, "\"url-filter\":\"^[^:]+:(//)?([^/]+\\\\.)?ads\\\\.example\\\\.com[^a-zA-Z0-9_.%-]\""), "net: host rule");
    check(has(net, "\"resource-type\":[\"script\"]"), "net: script type");
    check(has(net, "\"load-type\":[\"third-party\"]"), "net: third-party");
    check(has(net, "\"if-domain\":[\"*a.com\"]"), "net: positive domain wins over the negative");
    check(has(net, "\"resource-type\":[\"image\"]"), "net: image type");
    check(has(net, "\"type\":\"ignore-previous-rules\""), "net: an exception");
    check(has(net, "\"if-top-url\":[\"^[^:]+:(//)?([^/]+\\\\.)?trusted\\\\.com[^a-zA-Z0-9_.%-]\"]"), "net: $document → if-top-url");
    check(!has(net, "generic\\\\.com"), "net: $generichide is not a network rule");
    check(!has(net, "removeme"), "net: removeparam skipped");
    check(has(net, "hostsfile\\\\.example"), "net: hosts-file line");
    check(!has(net, "localhost"), "net: localhost line skipped");
    check(has(net, "\"url-filter\":\"^https?:\\\\/\\\\/[a-z]+\\\\.evil\\\\.com\\\\/\""), "net: regex passed through");
    check(!has(net, "lookahead"), "net: lookahead regex skipped");
    check(has(net, "\"url-filter-is-case-sensitive\":true"), "net: match-case");
    check(has(net, "\"resource-type\":[\"document\",\"style-sheet\",\"script\",\"font\",\"raw\",\"svg-document\",\"media\",\"popup\",\"ping\",\"fetch\",\"websocket\",\"other\"]"), "net: ~image is every other type");
    /* Exceptions follow every block: the last "block" comes before the first "ignore". */
    const char *last_block = NULL, *p = net;
    while ((p = strstr(p, "\"type\":\"block\"")) != NULL) { last_block = p; p++; }
    check(last_block != NULL && strstr(net, "ignore-previous-rules") > last_block, "net: exceptions after every block");

    const char *cos = out.cosmetic_json;
    check(has(cos, "\"selector\":\".ad-banner\"") && has(cos, "\"if-domain\":[\"*example.com\"]"), "cos: domain rule");
    check(has(cos, "\"selector\":\".generic-ad\""), "cos: generic rule");
    check(has(cos, "\"unless-domain\":[\"*news.com\"]"), "cos: negated domain");
    check(has(cos, "generic\\\\.com") && has(cos, "ignore-previous-rules"), "cos: $generichide exception");
    check(has(cos, "trusted\\\\.com"), "cos: $document exception too");
    check(!has(cos, "has-text"), "cos: procedural skipped");
    filter_output_free(&out);
    check(out.network_json == NULL && out.cosmetic_json == NULL, "free: reset");

    /* Page-wide exceptions hold on the pages domain= names, never on every
     * page: "@@*$ghide,xhr,domain=…" (uBlock Quick Fixes, December 2026)
     * once became an exception for every request everywhere, which
     * switched the whole blocker off. */
    out = convert(
        "||ads.example.com^\n"
        "@@*$ghide,xhr,domain=poophq.com|veev.to\n"
        "@@*$ghide,domain=gledaitv.fan\n"
        "@@||site.com^$document,domain=x.com\n"
        "@@*$generichide\n"
        "@@*$document\n"
        "@@*$xhr\n");
    check(out.stats.network == 1, "page-wide: the block is kept");
    check(out.stats.exceptions == 5, "page-wide: xhr + hiding, hiding, document in both lists");
    if (out.stats.exceptions != 5) printf("     exceptions=%zu\n", out.stats.exceptions);
    check(out.stats.skipped == 3, "page-wide: exceptions for every page or every request are skipped");
    if (out.stats.skipped != 3) printf("     skipped=%zu\n", out.stats.skipped);
    check(!has(out.network_json, "\"if-top-url\":[\".*\"]") && !has(out.cosmetic_json, "\"if-top-url\":[\".*\"]"),
          "page-wide: no exception holds on every page");
    check(has(out.network_json, "{\"trigger\":{\"url-filter\":\".*\",\"resource-type\":[\"raw\",\"fetch\"],"
                                "\"if-domain\":[\"*poophq.com\",\"*veev.to\"]}"),
          "page-wide: $ghide,xhr's network part is its XHRs on its domains");
    check(has(out.cosmetic_json, "\"if-domain\":[\"*poophq.com\",\"*veev.to\"]")
          && has(out.cosmetic_json, "\"if-domain\":[\"*gledaitv.fan\"]"),
          "page-wide: $ghide's hiding exception is on its domains");
    check(has(out.network_json, "\"if-domain\":[\"*x.com\"]") && has(out.cosmetic_json, "\"if-domain\":[\"*x.com\"]"),
          "page-wide: $document with domain= holds on those domains in both lists");
    filter_output_free(&out);

    /* Empty and degenerate input. */
    out = convert("");
    check_str(out.network_json, "[]", "empty: network is []");
    check_str(out.cosmetic_json, "[]", "empty: cosmetic is []");
    filter_output_free(&out);
    out = convert("*\n||\n|\n");
    check(out.stats.network == 0 && out.stats.skipped == 3, "degenerate: a rule for every request is skipped");
    filter_output_free(&out);
    out = convert("$script,third-party\n");
    check(out.stats.network == 1 && has(out.network_json, "\"url-filter\":\".*\""), "options alone: every third-party script");
    filter_output_free(&out);

    /* WebKit's regex dialect: alternation, misplaced anchors and classes are refused; the flag drops every regex rule. */
    out = convert("/a|b/\n/x^y/\n/x$y/\n/\\d+/\n/[a-z]+\\.ok$/\n/^ok\\/[^\\/]+/\n");
    check(out.stats.network == 2 && out.stats.skipped == 4, "regex: only WebKit's dialect passes");
    if (out.stats.network != 2) printf("     network=%zu skipped=%zu\n", out.stats.network, out.stats.skipped);
    filter_output_free(&out);
    out = convert_flags("/[a-z]+/\n||x.com^\n", FILTER_NO_REGEX_RULES);
    check(out.stats.network == 1 && out.stats.skipped == 1, "regex: FILTER_NO_REGEX_RULES drops them");
    filter_output_free(&out);

    /* Generic selectors are grouped. */
    char many[20000] = "";
    for (int i = 0; i < 250; i++) {
        char line[40];
        snprintf(line, sizeof line, "##.g%d\n", i);
        strcat(many, line);
    }
    out = convert(many);
    check(out.stats.cosmetic == 250 && count(out.cosmetic_json, "css-display-none") == 3,
          "grouping: 250 generic selectors → 3 rules");
    filter_output_free(&out);

    /* "~ *" for every site is skipped; for one site, or with a narrower
     * subject, it is kept. */
    out = convert("###slow ~ *\n##.slow~*\n###slow\n##.kept ~ div\n##.kept > *\nsite.com###near ~ *\n");
    check(out.stats.cosmetic == 4 && out.stats.skipped == 2, "siblings: only the generic \"~ *\" rules are skipped");
    check(!has(out.cosmetic_json, "#slow ~ *") && !has(out.cosmetic_json, ".slow~*") && has(out.cosmetic_json, "#slow"),
          "siblings: the rule for the element itself is kept");
    check(has(out.cosmetic_json, "#near ~ *"), "siblings: a rule naming its site is kept");
    filter_output_free(&out);

    /* Duplicates within one list. */
    out = convert("||dup.com^\n||dup.com^\n##.dup\n##.dup\na.com##.x\na.com##.x\n@@||ok.com^\n@@||ok.com^\n");
    check(out.stats.network == 1 && out.stats.cosmetic == 2 && out.stats.exceptions == 1 && out.stats.duplicates == 4,
          "dedupe: a repeated rule, selector, domain rule and exception are written once");
    if (out.stats.duplicates != 4) printf("     duplicates=%zu\n", out.stats.duplicates);
    check(count(out.network_json, "dup\\\\.com") == 1 && count(out.cosmetic_json, ".dup") == 1, "dedupe: once in the JSON");
    filter_output_free(&out);

    /* Several lists into one pair: each list's own counts, duplicates
     * across lists dropped, and the second list's exception after the
     * first list's blocks, where WebKit lets it cancel them. */
    {
        const char *first  = "||ads.com^\n||shared.com^\n##.shared\n##.first-only\n";
        const char *second = "||shared.com^\n||second.com^\n##.shared\n@@||ads.com/ok.js\n";
        filter_converter *c = filter_converter_new(0);
        filter_stats a, b;
        check(filter_converter_add(c, first, strlen(first), &a) == 0 && filter_converter_add(c, second, strlen(second), &b) == 0
              && filter_converter_finish(c, &out) == 0, "merge: converts");
        filter_converter_free(c);
        check(a.network == 2 && a.cosmetic == 2 && a.duplicates == 0, "merge: the first list's counts");
        check(b.network == 1 && b.cosmetic == 0 && b.exceptions == 1 && b.duplicates == 2, "merge: the second list's, its two repeats dropped");
        check(out.stats.network == 3 && out.stats.duplicates == 2 && out.stats.lines == 8, "merge: the sums");
        check(count(out.network_json, "shared\\\\.com") == 1, "merge: a rule in both lists is written once");
        const char *last_block = NULL, *q = out.network_json;
        while ((q = strstr(q, "\"type\":\"block\"")) != NULL) { last_block = q; q++; }
        check(last_block != NULL && strstr(out.network_json, "ignore-previous-rules") > last_block,
              "merge: the second list's exception follows the first list's blocks");
        filter_output_free(&out);
    }
    return check_result();
}
