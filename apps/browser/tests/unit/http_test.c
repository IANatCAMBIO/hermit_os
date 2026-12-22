/*
 * http_test — the control socket's HTTP subset: a request in pieces, the
 * query string, percent decoding, bad requests, and a response's shape.
 */

#include "check.h"
#include "http.h"

int
main(void)
{
    browser_http_request req;
    const char *post = "POST /tabs/3/go?wait=0&q=a%20b+c HTTP/1.1\r\nHost: browser\r\ncontent-length: 11\r\n\r\n{\"url\":\"x\"}";
    size_t len = strlen(post);

    check(browser_http_parse(post, 10, &req) == 0, "parse: a partial request line wants more");
    check(browser_http_parse(post, len - 3, &req) == 0, "parse: headers in, body short: wants more");
    check(browser_http_parse(post, len, &req) == 1, "parse: the whole request");
    check_str(req.method, "POST", "parse: method");
    check_str(req.path, "/tabs/3/go", "parse: path without the query");
    check_str(req.query, "wait=0&q=a%20b+c", "parse: the raw query");
    check(req.body_len == 11 && strncmp(req.body, "{\"url\":\"x\"}", 11) == 0, "parse: the body, Content-Length bytes");
    char *wait = browser_http_query_get(req.query, "wait");
    char *q    = browser_http_query_get(req.query, "q");
    check_str(wait, "0", "query: a value");
    check_str(q, "a b c", "query: percent and plus decoded");
    check(browser_http_query_get(req.query, "missing") == NULL, "query: an absent key is NULL");
    free(wait);
    free(q);
    browser_http_request_free(&req);

    const char *get = "GET /tabs/%7Bid%7D/text HTTP/1.1\nHost: x\n\n";
    check(browser_http_parse(get, strlen(get), &req) == 1 && req.body_len == 0 && req.query == NULL, "parse: bare newlines, no body, no query");
    check_str(req.path, "/tabs/{id}/text", "parse: the path is percent-decoded");
    browser_http_request_free(&req);

    const char *bare = "GET /a?x HTTP/1.1\r\n\r\n";
    check(browser_http_parse(bare, strlen(bare), &req) == 1, "parse: a bare query key");
    char *x = browser_http_query_get(req.query, "x");
    check_str(x, "", "query: a bare key is empty, not absent");
    free(x);
    browser_http_request_free(&req);

    const char *named = "GET / HTTP/1.1\r\nHost: browser\r\nx-agent:  Claude Code 1a2b \r\n\r\n";
    check(browser_http_parse(named, strlen(named), &req) == 1, "parse: a request with X-Agent");
    check_str(req.agent, "Claude Code 1a2b", "parse: X-Agent's value, any case, trimmed");
    browser_http_request_free(&req);
    const char *plain = "GET / HTTP/1.1\r\nX-Agent:\r\n\r\n";
    check(browser_http_parse(plain, strlen(plain), &req) == 1 && req.agent == NULL, "parse: an empty X-Agent is none");
    browser_http_request_free(&req);

    const char *junk = "hello there\r\n\r\n";
    check(browser_http_parse(junk, strlen(junk), &req) == -1, "parse: not HTTP");
    const char *lower = "get / HTTP/1.1\r\n\r\n";
    check(browser_http_parse(lower, strlen(lower), &req) == -1, "parse: a lower-case method is refused");
    const char *bad_len = "GET / HTTP/1.1\r\nContent-Length: abc\r\n\r\n";
    check(browser_http_parse(bad_len, strlen(bad_len), &req) == -1, "parse: a malformed Content-Length is refused");

    char text[] = "a%2Fb%zz+c";
    check_str(browser_http_decode(text, 0), "a/b%zz+c", "decode: a bad escape is kept, '+' kept outside a query");

    size_t out_len = 0;
    char *response = browser_http_response(404, "application/json", "{}", 2, &out_len);
    check(response != NULL && out_len == strlen("HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}")
          && memcmp(response, "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}", out_len) == 0,
          "response: status line, type, length, close, body");
    free(response);
    check_str(browser_http_reason(200), "OK", "reason: 200");
    check_str(browser_http_reason(299), "Unknown", "reason: an unknown code");
    return check_result();
}
