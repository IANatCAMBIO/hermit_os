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
 * as Settings shows it, and its query URL with %s for the encoded words. */
typedef struct {
    const char *id;
    const char *name;
    const char *url;
} browser_search_engine;

/*
 * browser_search_engines — the table, in the order Settings lists them.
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
 * browser_url_from_input — the URL to load for what was typed:
 *   - text with a scheme ("https://…", "file:///…", "about:blank") and no
 *     spaces is a URL as written;
 *   - "localhost", a host with a dot and no spaces ("example.com",
 *     "example.com/path", "192.168.0.1:8080") is a URL with "http://" in
 *     front (sites that have HTTPS move the browser there themselves);
 *   - anything else is a search with `engine` (words percent-encoded).
 * Surrounding whitespace is ignored.
 *
 * Inputs:
 *   text   — what was typed
 *   engine — the search engine for words
 *
 * Output:
 *   malloc'd URL, or NULL for empty text (or allocation failure).
 */
char *browser_url_from_input(const char *text, const browser_search_engine *engine);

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
