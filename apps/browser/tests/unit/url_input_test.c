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
    char *url = browser_url_from_input(typed, browser_search_engine_find(NULL));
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
    check(strstr(engines[0].url, "%s") != NULL, "engines: the default has a %s");

    expect_url("https://example.com/a?b=c", "https://example.com/a?b=c");
    expect_url("  http://example.com  ", "http://example.com");
    expect_url("example.com", "http://example.com");
    expect_url("www.example.com/path", "http://www.example.com/path");
    expect_url("localhost", "http://localhost");
    expect_url("localhost:8080/x", "http://localhost:8080/x");
    expect_url("192.168.0.1:8080", "http://192.168.0.1:8080");
    expect_url("about:blank", "about:blank");
    expect_url("file:///tmp/a.html", "file:///tmp/a.html");
    expect_url("hello world", "https://duckduckgo.com/?q=hello+world");
    expect_url("what is c++?", "https://duckduckgo.com/?q=what+is+c%2B%2B%3F");
    expect_url("example", "https://duckduckgo.com/?q=example");
    expect_url("example.com is down", "https://duckduckgo.com/?q=example.com+is+down");
    expect_url(".com", "https://duckduckgo.com/?q=.com");
    check(browser_url_from_input("   ", browser_search_engine_find(NULL)) == NULL, "input: blank is nothing");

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
