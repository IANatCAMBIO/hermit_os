/*
 * url_input.c — see url_input.h.
 */

#include "url_input.h"
#include "store.h"
#include "browser_paths.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The search engines offered.  The first is the default
 * (BROWSER_SEARCH_DEFAULT names it; browser_search_engine_find checks).   */
static const browser_search_engine engines[] = {
    { "duckduckgo", "DuckDuckGo", "https://duckduckgo.com/?q={query}" },
    { "google",     "Google",     "https://www.google.com/search?q={query}" },
    { "bing",       "Bing",       "https://www.bing.com/search?q={query}" },
    { "kagi",       "Kagi",       "https://kagi.com/search?q={query}" },
    { "startpage",  "Startpage",  "https://www.startpage.com/do/search?q={query}" },
    { "wikipedia",  "Wikipedia",  "https://en.wikipedia.org/w/index.php?search={query}" },
    { BROWSER_SEARCH_CUSTOM, "Custom…", NULL },
};
#define ENGINE_COUNT (sizeof engines / sizeof engines[0])

/* browser_search_engines — see url_input.h.                                 */
const browser_search_engine *
browser_search_engines(size_t *count)
{
    *count = ENGINE_COUNT;
    return engines;
}

/* browser_search_engine_find — see url_input.h.                             */
const browser_search_engine *
browser_search_engine_find(const char *id)
{
    if (id != NULL) {
        for (size_t i = 0; i < ENGINE_COUNT; i++) {
            if (strcmp(engines[i].id, id) == 0) {
                return &engines[i];
            }
        }
    }
    return &engines[0];     /* BROWSER_SEARCH_DEFAULT: the table's first row */
}

/* browser_search_url — see url_input.h.                                     */
const char *
browser_search_url(const char *id, const char *custom)
{
    const browser_search_engine *engine = browser_search_engine_find(id);
    if (engine->url != NULL) {
        return engine->url;
    }
    if (custom != NULL && strstr(custom, BROWSER_SEARCH_QUERY) != NULL) {
        return custom;
    }
    return engines[0].url;
}

/*
 * has_scheme — does the text begin with a URL scheme ("name:")?  A scheme
 * is a letter then letters, digits, '+', '-' or '.', then ':'.  A port
 * ("localhost:8080") is not one: a digit follows its colon and the host is
 * not a scheme name — so a scheme must be followed by something other than
 * digits only before the next '/' or the end.
 *
 * Inputs:
 *   text — the trimmed text
 *
 * Output:
 *   1 for a scheme, 0 when not.
 */
static int
has_scheme(const char *text)
{
    if (!isalpha((unsigned char)text[0])) {
        return 0;
    }
    size_t i = 1;
    while (isalnum((unsigned char)text[i]) || text[i] == '+' || text[i] == '-' || text[i] == '.') {
        i++;
    }
    if (text[i] != ':') {
        return 0;
    }
    /* "host:1234" or "host:1234/x" is a port, not a scheme.               */
    size_t j = i + 1;
    while (isdigit((unsigned char)text[j])) {
        j++;
    }
    return !(j > i + 1 && (text[j] == '\0' || text[j] == '/'));
}

/*
 * looks_like_host — is the text a host, maybe with a port and a path: no
 * spaces, and either "localhost" or a dot before any '/', '?' or '#'?
 *
 * Inputs:
 *   text — the trimmed text
 *
 * Output:
 *   1 when it reads as a host, 0 when not.
 */
static int
looks_like_host(const char *text)
{
    size_t host_len = strcspn(text, "/?#");
    if (host_len == 0) {
        return 0;
    }
    if (host_len == 9 && strncasecmp(text, "localhost", 9) == 0) {
        return 1;
    }
    if (strncasecmp(text, "localhost:", 10) == 0) {
        return 1;
    }
    int dot = 0;
    for (size_t i = 0; i < host_len; i++) {
        unsigned char c = (unsigned char)text[i];
        if (c == '.') {
            dot = 1;
        } else if (!(isalnum(c) || c == '-' || c == ':' || c == '[' || c == ']' || c == '@' || c >= 0x80)) {
            return 0;
        }
    }
    /* A dot at either end ("file.", ".com") is not a host.                */
    return dot && text[0] != '.' && text[host_len - 1] != '.';
}

/*
 * is_local — is a host "localhost" or an IP address: a server of the
 * user's own, which seldom has a certificate?
 *
 * Inputs:
 *   text — text that looks_like_host
 *
 * Output:
 *   1 when it is, 0 when not.
 */
static int
is_local(const char *text)
{
    size_t len = strcspn(text, ":/?#");
    return text[0] == '[' || (len == 9 && strncasecmp(text, "localhost", 9) == 0)
           || strspn(text, "0123456789.") == len;
}

/*
 * percent_encode — a query's words as a URL query value: letters, digits
 * and "-._~" as they are, a space as '+', everything else %XX.
 *
 * Inputs:
 *   text — the words
 *
 * Output:
 *   malloc'd encoded text, or NULL on allocation failure.
 */
static char *
percent_encode(const char *text)
{
    size_t n   = strlen(text);
    char  *out = malloc(3 * n + 1);
    if (out == NULL) {
        return NULL;
    }
    char *p = out;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)text[i];
        if (isalnum(c) || c == '-' || c == '.' || c == '_' || c == '~') {
            *p++ = (char)c;
        } else if (c == ' ') {
            *p++ = '+';
        } else {
            p += sprintf(p, "%%%02X", c);
        }
    }
    *p = '\0';
    return out;
}

/*
 * fill_query — a query URL with every BROWSER_SEARCH_QUERY replaced by
 * the encoded words.
 *
 * Inputs:
 *   search_url — the query URL
 *   query      — the percent-encoded words
 *
 * Output:
 *   malloc'd URL, or NULL when search_url has no BROWSER_SEARCH_QUERY (or
 *   on allocation failure).
 */
static char *
fill_query(const char *search_url, const char *query)
{
    size_t      tag_len = strlen(BROWSER_SEARCH_QUERY);
    size_t      tags    = 0;
    const char *at      = search_url;
    while ((at = strstr(at, BROWSER_SEARCH_QUERY)) != NULL) {
        tags++;
        at += tag_len;
    }
    if (tags == 0) {
        return NULL;
    }
    size_t query_len = strlen(query);
    char  *url       = malloc(strlen(search_url) - tags * tag_len + tags * query_len + 1);
    if (url == NULL) {
        return NULL;
    }
    char *p = url;
    for (const char *from = search_url; ; ) {
        at = strstr(from, BROWSER_SEARCH_QUERY);
        if (at == NULL) {
            strcpy(p, from);
            break;
        }
        memcpy(p, from, (size_t)(at - from));
        p += at - from;
        memcpy(p, query, query_len);
        p += query_len;
        from = at + tag_len;
    }
    return url;
}

/* browser_url_from_input — see url_input.h.                                 */
char *
browser_url_from_input(const char *text, const char *search_url)
{
    size_t len = strlen(text);
    text = browser_trim(text, &len);
    if (len == 0) {
        return NULL;
    }
    char *trimmed = strndup(text, len);
    if (trimmed == NULL) {
        return NULL;
    }
    int spaces = strchr(trimmed, ' ') != NULL;
    if (!spaces && has_scheme(trimmed)) {
        return trimmed;
    }
    if (!spaces && looks_like_host(trimmed)) {
        char *url = NULL;
        if (asprintf(&url, "%s://%s", is_local(trimmed) ? "http" : "https", trimmed) < 0) {
            url = NULL;
        }
        free(trimmed);
        return url;
    }
    char *url = browser_search_from_text(trimmed, search_url);
    free(trimmed);
    return url;
}

/* browser_search_from_text — see url_input.h.                               */
char *
browser_search_from_text(const char *text, const char *search_url)
{
    size_t len = strlen(text);
    text = browser_trim(text, &len);
    if (len == 0) {
        return NULL;
    }
    char *trimmed = strndup(text, len);
    if (trimmed == NULL) {
        return NULL;
    }
    char *query = percent_encode(trimmed);
    free(trimmed);
    char *url = query != NULL ? fill_query(search_url, query) : NULL;
    free(query);
    return url;
}

/* browser_url_host — see url_input.h.                                       */
char *
browser_url_host(const char *url)
{
    const char *p = strstr(url, "://");
    if (p == NULL) {
        return NULL;
    }
    p += 3;
    const char *end = p + strcspn(p, "/?#");
    const char *at  = memchr(p, '@', (size_t)(end - p));
    if (at != NULL) {
        p = at + 1;
    }
    /* An IPv6 literal keeps its brackets; otherwise a port is dropped.     */
    const char *host_end = end;
    if (p[0] == '[') {
        const char *close = memchr(p, ']', (size_t)(end - p));
        host_end = close != NULL ? close + 1 : end;
    } else {
        const char *colon = memchr(p, ':', (size_t)(end - p));
        if (colon != NULL) {
            host_end = colon;
        }
    }
    if (host_end == p) {
        return NULL;
    }
    char *host = strndup(p, (size_t)(host_end - p));
    for (char *c = host; host != NULL && *c != '\0'; c++) {
        *c = (char)tolower((unsigned char)*c);
    }
    return host;
}

/* browser_glob_match — see url_input.h.                                     */
int
browser_glob_match(const char *pattern, const char *url)
{
    const char *star = NULL;      /* the last '*' seen in the pattern       */
    const char *mark = NULL;      /* where the text was when it was seen    */

    while (*url != '\0') {
        if (*pattern == '*') {
            star = pattern++;
            mark = url;
        } else if (tolower((unsigned char)*pattern) == tolower((unsigned char)*url)) {
            pattern++;
            url++;
        } else if (star != NULL) {
            pattern = star + 1;
            url     = ++mark;
        } else {
            return 0;
        }
    }
    while (*pattern == '*') {
        pattern++;
    }
    return *pattern == '\0';
}
