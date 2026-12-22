/*
 * url_input_test — what the address bar's text means, the host of a URL,
 * the plugin pattern match.
 */

#include "check.h"
#include "url_input.h"

/*
 * expect_url — one address-bar input and the URL it should become.
 */
static void
expect_url(const char *typed, const char *want)
{
    char *url = browser_url_from_input(typed, browser_search_url(NULL, NULL));
    char  what[200];
    snprintf(what, sizeof what, "input: %s", typed);
    check_str(url, want, what);
    free(url);
}

/*
 * expect_host — a URL and the host it should yield.
 */
static void
expect_host(const char *url, const char *want)
{
    char *host = browser_url_host(url);
    char  what[200];
    snprintf(what, sizeof what, "host of %s", url);
    check_str(host, want, what);
    free(host);
}

int
main(void)
{
    size_t count = 0;
    const browser_search_engine *engines = browser_search_engines(&count);
    check(count >= 3, "engines: several");
    check(browser_search_engine_find(NULL) == &engines[0], "engines: NULL is the default");
    check(browser_search_engine_find("no-such") == &engines[0], "engines: unknown is the default");
    check(strcmp(browser_search_engine_find("google")->id, "google") == 0, "engines: google found");
    check(strstr(engines[0].url, BROWSER_SEARCH_QUERY) != NULL, "engines: the default has a {query}");
    check(strcmp(engines[count - 1].id, BROWSER_SEARCH_CUSTOM) == 0, "engines: custom is last");

    const char *mine = "https://search.example/find?s={query}&lang=en";
    check(browser_search_url("google", mine) == browser_search_engine_find("google")->url, "search url: an engine's own");
    check(browser_search_url(BROWSER_SEARCH_CUSTOM, mine) == mine, "search url: custom");
    check(browser_search_url(BROWSER_SEARCH_CUSTOM, "https://no-tag.example/") == engines[0].url,
          "search url: custom without {query} is the default");
    check(browser_search_url(BROWSER_SEARCH_CUSTOM, NULL) == engines[0].url, "search url: custom unset is the default");

    char *url = browser_url_from_input("c++ tips", mine);
    check_str(url, "https://search.example/find?s=c%2B%2B+tips&lang=en", "input: custom search");
    free(url);
    url = browser_url_from_input("x y", "https://a.example/{query}/{query}");
    check_str(url, "https://a.example/x+y/x+y", "input: every {query} filled");
    free(url);
    check(browser_url_from_input("words", "https://no-tag.example/") == NULL, "input: no {query} is nothing");
    url = browser_search_from_text("  example.com  ", mine);
    check_str(url, "https://search.example/find?s=example.com&lang=en", "search: a host is searched for, not visited");
    free(url);
    check(browser_search_from_text(" \t", mine) == NULL, "search: blank is nothing");

    expect_url("https://example.com/a?b=c", "https://example.com/a?b=c");
    expect_url("  http://example.com  ", "http://example.com");
    expect_url("example.com", "https://example.com");
    expect_url("www.example.com/path", "https://www.example.com/path");
    expect_url("localhost", "http://localhost");
    expect_url("localhost:8080/x", "http://localhost:8080/x");
    expect_url("192.168.0.1:8080", "http://192.168.0.1:8080");
    expect_url("[::ffff:127.0.0.1]:8080", "http://[::ffff:127.0.0.1]:8080");
    expect_url("1.example.com:81", "https://1.example.com:81");
    expect_url("about:blank", "about:blank");
    expect_url("file:///tmp/a.html", "file:///tmp/a.html");
    expect_url("hello world", "https://duckduckgo.com/?q=hello+world");
    expect_url("what is c++?", "https://duckduckgo.com/?q=what+is+c%2B%2B%3F");
    expect_url("example", "https://duckduckgo.com/?q=example");
    expect_url("example.com is down", "https://duckduckgo.com/?q=example.com+is+down");
    expect_url(".com", "https://duckduckgo.com/?q=.com");
    check(browser_url_from_input("   ", browser_search_url(NULL, NULL)) == NULL, "input: blank is nothing");

    expect_host("https://www.Example.com/path", "www.example.com");
    expect_host("http://user:pw@host.example:8080/", "host.example");
    expect_host("https://[::1]:8443/x", "[::1]");
    expect_host("about:blank", NULL);
    expect_host("file:///tmp/x", NULL);

    check(browser_glob_match("https://*.example.com/*", "https://www.example.com/a/b"), "glob: subdomain and path");
    check(browser_glob_match("*://example.com/*", "HTTP://EXAMPLE.COM/"), "glob: case-insensitive");
    check(browser_glob_match("*", "anything"), "glob: star alone");
    check(!browser_glob_match("https://example.com/*", "https://other.com/"), "glob: other host");
    check(browser_glob_match("https://example.com/", "https://example.com/"), "glob: exact");
    check(!browser_glob_match("https://example.com/", "https://example.com/x"), "glob: exact, longer");
    return check_result();
}
