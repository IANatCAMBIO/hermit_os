/*
 * url_input — what the address bar's text means: a URL to load, or words
 * to search for.  Also the table of search engines and the small URL
 * helpers the windows need (the host of a URL, the text shown for it).
 *
 * Plain C.  Strings returned are malloc'd and freed with free().  Safe from
 * any thread.
 */

#ifndef BROWSER_URL_INPUT_H
#define BROWSER_URL_INPUT_H

#include <stddef.h>

/* One search engine: its id (the BROWSER_SETTING_SEARCH value), its name
 * as Settings shows it, and its query URL with BROWSER_SEARCH_QUERY where
 * the encoded words go — NULL for the custom entry, whose URL is the
 * user's (BROWSER_SETTING_SEARCH_CUSTOM). */
typedef struct {
    const char *id;
    const char *name;
    const char *url;
} browser_search_engine;

#define BROWSER_SEARCH_CUSTOM "custom"
#define BROWSER_SEARCH_QUERY  "{query}"

/*
 * browser_search_engines — the table, in the order Settings lists them:
 * the default first, custom last.
 *
 * Inputs:
 *   count — out: how many
 *
 * Output:
 *   the table (static).
 */
const browser_search_engine *browser_search_engines(size_t *count);

/*
 * browser_search_engine_find — the engine with an id, or the default
 * (BROWSER_SEARCH_DEFAULT) for an unknown or NULL id.
 *
 * Inputs:
 *   id — the id, may be NULL
 *
 * Output:
 *   the engine (static).
 */
const browser_search_engine *browser_search_engine_find(const char *id);

/*
 * browser_search_url — the query URL a setting means: the engine's, or
 * for custom the user's URL when it holds BROWSER_SEARCH_QUERY (the
 * default engine's when it does not, so a search always goes somewhere).
 *
 * Inputs:
 *   id     — the engine's id, may be NULL
 *   custom — the custom URL from Settings, may be NULL or empty
 *
 * Output:
 *   a query URL holding BROWSER_SEARCH_QUERY: the table's or custom.
 */
const char *browser_search_url(const char *id, const char *custom);

/*
 * browser_url_from_input — the URL to load for what was typed:
 *   - text with a scheme ("https://…", "file:///…", "about:blank") and no
 *     spaces is a URL as written;
 *   - "localhost", a host with a dot and no spaces ("example.com",
 *     "example.com/path", "192.168.0.1:8080") is a URL with "http://" in
 *     front (sites that have HTTPS move the browser there themselves);
 *   - anything else is a search: `search_url` with every
 *     BROWSER_SEARCH_QUERY replaced by the words, percent-encoded.
 * Surrounding whitespace is ignored.
 *
 * Inputs:
 *   text       — what was typed
 *   search_url — the query URL for words (browser_search_url)
 *
 * Output:
 *   malloc'd URL, or NULL for empty text, a search_url without
 *   BROWSER_SEARCH_QUERY (or allocation failure).
 */
char *browser_url_from_input(const char *text, const char *search_url);

/*
 * browser_search_from_text — the search for some words, whatever they look
 * like: `search_url` with every BROWSER_SEARCH_QUERY replaced by the words,
 * percent-encoded.  The context menu's Search With item uses it, so a
 * selected "example.com" is searched for rather than visited.  Surrounding
 * whitespace is ignored.
 *
 * Inputs:
 *   text       — the words
 *   search_url — the query URL (browser_search_url)
 *
 * Output:
 *   malloc'd URL, or NULL for empty text, a search_url without
 *   BROWSER_SEARCH_QUERY (or allocation failure).
 */
char *browser_search_from_text(const char *text, const char *search_url);

/*
 * browser_url_host — the host of a URL, lower case, without a port or
 * credentials: what the per-site table is keyed by.
 *
 * Inputs:
 *   url — the URL
 *
 * Output:
 *   malloc'd host, or NULL when the URL has none (about:blank, file:).
 */
char *browser_url_host(const char *url);

/*
 * browser_glob_match — does a URL match a plugin manifest's pattern?  A
 * pattern is a URL with `*` standing for any run of characters (none
 * included): the scheme, then any subdomain of example.com, then any path;
 * a lone star stands for every page.  Case-insensitive.
 *
 * Inputs:
 *   pattern — the pattern
 *   url     — the URL
 *
 * Output:
 *   1 when it matches, 0 when not.
 */
int browser_glob_match(const char *pattern, const char *url);

#endif /* BROWSER_URL_INPUT_H */
