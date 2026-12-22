/*
 * http — the strict HTTP/1.1 subset the control socket speaks (control.h):
 * one request per connection, a request line, headers to a blank line, a
 * body of Content-Length bytes; one response, then the connection closes.
 * Plain C, no allocation beyond the parsed strings, safe from any thread.
 */

#ifndef BROWSER_HTTP_H
#define BROWSER_HTTP_H

#include <stddef.h>

/* A parsed request.  method and path are malloc'd; query and agent are
 * malloc'd or NULL; body points into the buffer parsed.                     */
typedef struct {
    char       *method;     /* as sent, e.g. "GET"                            */
    char       *path;       /* percent-decoded, without the query             */
    char       *query;      /* the raw text after '?', or NULL                */
    char       *agent;      /* the X-Agent header: who the client says it is, or NULL */
    const char *body;       /* body_len bytes, into the parsed buffer         */
    size_t      body_len;
} browser_http_request;

/*
 * browser_http_parse — parse a request from the bytes read so far.
 *
 * Inputs:
 *   buf — the bytes
 *   len — how many
 *   req — out: the request, filled when the result is 1
 *
 * Output:
 *   1 when a whole request is there (free it with
 *   browser_http_request_free), 0 when more bytes are needed, -1 when the
 *   bytes are not an HTTP request.
 */
int browser_http_parse(const char *buf, size_t len, browser_http_request *req);

/*
 * browser_http_request_free — release what browser_http_parse allocated.
 *
 * Inputs:
 *   req — the request; safe on one never filled (zeroed)
 */
void browser_http_request_free(browser_http_request *req);

/*
 * browser_http_query_get — one parameter of a query string, decoded ('+'
 * and percent escapes).
 *
 * Inputs:
 *   query — the raw query, or NULL
 *   key   — the parameter's name
 *
 * Output:
 *   malloc'd value ("" for a bare key), or NULL when absent.
 */
char *browser_http_query_get(const char *query, const char *key);

/*
 * browser_http_decode — percent-decode text in place.
 *
 * Inputs:
 *   text       — the text; rewritten
 *   plus_space — treat '+' as a space (a query value)
 *
 * Output:
 *   text.
 */
char *browser_http_decode(char *text, int plus_space);

/*
 * browser_http_reason — the reason phrase of a status code.
 *
 * Inputs:
 *   status — the code
 *
 * Output:
 *   the phrase ("Unknown" for one not in the table).
 */
const char *browser_http_reason(int status);

/*
 * browser_http_response — a whole response: status line, Content-Type,
 * Content-Length, Connection: close, the body.
 *
 * Inputs:
 *   status  — the code
 *   type    — the Content-Type
 *   body    — the body bytes (NULL for none)
 *   len     — how many
 *   out_len — out: the response's length
 *
 * Output:
 *   malloc'd bytes (free them), or NULL when memory ran out.
 */
char *browser_http_response(int status, const char *type, const void *body, size_t len, size_t *out_len);

#endif /* BROWSER_HTTP_H */
