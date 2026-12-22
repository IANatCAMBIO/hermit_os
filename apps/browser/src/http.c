/*
 * http.c — see http.h.
 */

#include "http.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

/*
 * find_end — where the headers end: the first blank line.
 *
 * Inputs:
 *   buf, len — the bytes
 *   head_len — out: the bytes up to and including the blank line
 *
 * Output:
 *   1 when found, 0 when not yet.
 */
static int
find_end(const char *buf, size_t len, size_t *head_len)
{
    for (size_t i = 0; i + 1 < len; i++) {
        if (buf[i] == '\n' && buf[i + 1] == '\n') {
            *head_len = i + 2;
            return 1;
        }
        if (i + 3 < len && buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n') {
            *head_len = i + 4;
            return 1;
        }
    }
    return 0;
}

/*
 * hex_value — the value of a hex digit.
 *
 * Inputs:
 *   c — the character
 *
 * Output:
 *   0–15, or -1 for a character that is not a hex digit.
 */
static int
hex_value(char c)
{
    if (c >= '0' && c <= '9') {
        return c - '0';
    }
    if (c >= 'a' && c <= 'f') {
        return c - 'a' + 10;
    }
    if (c >= 'A' && c <= 'F') {
        return c - 'A' + 10;
    }
    return -1;
}

/* browser_http_decode — see http.h.                                        */
char *
browser_http_decode(char *text, int plus_space)
{
    char *out = text;
    for (const char *in = text; *in != '\0'; in++) {
        int hi, lo;
        if (*in == '%' && (hi = hex_value(in[1])) >= 0 && (lo = hex_value(in[2])) >= 0) {
            *out++ = (char)(hi * 16 + lo);
            in += 2;
        } else if (plus_space && *in == '+') {
            *out++ = ' ';
        } else {
            *out++ = *in;
        }
    }
    *out = '\0';
    return text;
}

/*
 * find_header — one header's value, its surrounding blanks trimmed.
 *
 * Inputs:
 *   headers   — the header lines (after the request line)
 *   end       — where they end
 *   name      — the header's name with its colon, lower case ("content-length:")
 *   value_len — out: the value's length, when found
 *
 * Output:
 *   the value, pointing into headers, or NULL when the header is absent.
 */
static const char *
find_header(const char *headers, const char *end, const char *name, size_t *value_len)
{
    size_t name_len = strlen(name);
    for (const char *line = headers; line < end; ) {
        const char *eol = memchr(line, '\n', (size_t)(end - line));
        if (eol == NULL) {
            eol = end;
        }
        if ((size_t)(eol - line) >= name_len && strncasecmp(line, name, name_len) == 0) {
            const char *value = line + name_len;
            const char *stop  = eol;
            while (value < stop && isspace((unsigned char)*value)) {
                value++;
            }
            while (stop > value && isspace((unsigned char)stop[-1])) {
                stop--;
            }
            *value_len = (size_t)(stop - value);
            return value;
        }
        line = eol + 1;
    }
    return NULL;
}

/*
 * content_length — the Content-Length header's value.
 *
 * Inputs:
 *   headers — the header lines (after the request line)
 *   end     — where they end
 *
 * Output:
 *   the length, 0 when the header is absent, or -1 when it is malformed.
 */
static long
content_length(const char *headers, const char *end)
{
    size_t      len   = 0;
    const char *value = find_header(headers, end, "content-length:", &len);
    if (value == NULL) {
        return 0;
    }
    if (len == 0 || !isdigit((unsigned char)*value)) {
        return -1;
    }
    long n = strtol(value, NULL, 10);
    return n < 0 ? -1 : n;
}

/* browser_http_parse — see http.h.                                         */
int
browser_http_parse(const char *buf, size_t len, browser_http_request *req)
{
    size_t head_len = 0;
    memset(req, 0, sizeof *req);
    if (!find_end(buf, len, &head_len)) {
        return len > 64 * 1024 ? -1 : 0;        /* headers never end: not HTTP */
    }
    const char *line_end = memchr(buf, '\n', head_len);
    const char *sp1 = memchr(buf, ' ', (size_t)(line_end - buf));
    if (sp1 == NULL || sp1 == buf) {
        return -1;
    }
    const char *sp2 = memchr(sp1 + 1, ' ', (size_t)(line_end - sp1 - 1));
    if (sp2 == NULL || sp2 == sp1 + 1 || strncmp(sp2 + 1, "HTTP/1.", 7) != 0) {
        return -1;
    }
    for (const char *c = buf; c < sp1; c++) {
        if (!isupper((unsigned char)*c)) {
            return -1;
        }
    }
    long body_len = content_length(line_end + 1, buf + head_len);
    if (body_len < 0) {
        return -1;
    }
    if (len < head_len + (size_t)body_len) {
        return 0;
    }
    req->method = strndup(buf, (size_t)(sp1 - buf));
    const char *target = sp1 + 1;
    const char *q = memchr(target, '?', (size_t)(sp2 - target));
    req->path  = strndup(target, (size_t)((q != NULL ? q : sp2) - target));
    req->query = q != NULL ? strndup(q + 1, (size_t)(sp2 - q - 1)) : NULL;
    size_t      agent_len = 0;
    const char *agent     = find_header(line_end + 1, buf + head_len, "x-agent:", &agent_len);
    req->agent = agent != NULL && agent_len > 0 ? strndup(agent, agent_len) : NULL;
    if (req->method == NULL || req->path == NULL || (q != NULL && req->query == NULL) ||
        (agent != NULL && agent_len > 0 && req->agent == NULL)) {
        browser_http_request_free(req);
        return -1;
    }
    browser_http_decode(req->path, 0);
    req->body     = buf + head_len;
    req->body_len = (size_t)body_len;
    return 1;
}

/* browser_http_request_free — see http.h.                                  */
void
browser_http_request_free(browser_http_request *req)
{
    free(req->method);
    free(req->path);
    free(req->query);
    free(req->agent);
    memset(req, 0, sizeof *req);
}

/* browser_http_query_get — see http.h.                                     */
char *
browser_http_query_get(const char *query, const char *key)
{
    size_t key_len = strlen(key);
    for (const char *p = query; p != NULL && *p != '\0'; ) {
        const char *end = strchr(p, '&');
        size_t pair_len = end != NULL ? (size_t)(end - p) : strlen(p);
        const char *eq = memchr(p, '=', pair_len);
        size_t name_len = eq != NULL ? (size_t)(eq - p) : pair_len;
        if (name_len == key_len && strncmp(p, key, key_len) == 0) {
            char *value = eq != NULL ? strndup(eq + 1, pair_len - name_len - 1) : strdup("");
            return value != NULL ? browser_http_decode(value, 1) : NULL;
        }
        p = end != NULL ? end + 1 : NULL;
    }
    return NULL;
}

/* browser_http_reason — see http.h.                                        */
const char *
browser_http_reason(int status)
{
    switch (status) {
    case 200: return "OK";
    case 400: return "Bad Request";
    case 404: return "Not Found";
    case 405: return "Method Not Allowed";
    case 408: return "Request Timeout";
    case 409: return "Conflict";
    case 413: return "Content Too Large";
    case 500: return "Internal Server Error";
    case 502: return "Bad Gateway";
    case 504: return "Gateway Timeout";
    default:  return "Unknown";
    }
}

/* browser_http_response — see http.h.                                      */
char *
browser_http_response(int status, const char *type, const void *body, size_t len, size_t *out_len)
{
    char head[256];
    int  head_len = snprintf(head, sizeof head,
                             "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n",
                             status, browser_http_reason(status), type, len);
    if (head_len < 0 || (size_t)head_len >= sizeof head) {
        return NULL;
    }
    char *out = malloc((size_t)head_len + len);
    if (out == NULL) {
        return NULL;
    }
    memcpy(out, head, (size_t)head_len);
    if (len > 0) {
        memcpy(out + head_len, body, len);
    }
    *out_len = (size_t)head_len + len;
    return out;
}
