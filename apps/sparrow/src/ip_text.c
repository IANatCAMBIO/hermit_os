/*
 * ip_text.c — see ip_text.h.
 */
#include "ip_text.h"

#include <arpa/inet.h>
#include <stdint.h>
#include <string.h>

/*
 * ipv4_is_public — classify four address bytes.
 *
 * Inputs:
 *   b — IPv4 address in network order
 *
 * Output:
 *   false for private, loopback, link-local, carrier-grade NAT, multicast and
 *   reserved ranges.
 */
static bool
ipv4_is_public(const uint8_t *b)
{
    if (b[0] == 0 || b[0] == 10 || b[0] == 127 || b[0] >= 224) {
        return false;
    }
    if (b[0] == 100 && (b[1] & 0xC0) == 64) {
        return false;   /* 100.64.0.0/10 carrier-grade NAT, used by tunnels */
    }
    if (b[0] == 169 && b[1] == 254) {
        return false;
    }
    if (b[0] == 172 && (b[1] & 0xF0) == 16) {
        return false;
    }

    return !(b[0] == 192 && b[1] == 168);
}

/*
 * ip_is_public — see ip_text.h.
 */
bool
ip_is_public(const char *ip_text)
{
    uint8_t a[16];
    static const uint8_t zero[16];

    if (inet_pton(AF_INET, ip_text, a) == 1) {
        return ipv4_is_public(a);
    }
    if (inet_pton(AF_INET6, ip_text, a) != 1) {
        return false;
    }
    if (memcmp(a, zero, 16) == 0 || a[0] == 0xFF || (a[0] & 0xFE) == 0xFC ||
        (a[0] == 0xFE && (a[1] & 0xC0) == 0x80)) {
        return false;
    }
    if (memcmp(a, zero, 10) == 0 && a[10] == 0xFF && a[11] == 0xFF) {
        return ipv4_is_public(a + 12);
    }

    return !(memcmp(a, zero, 15) == 0 && a[15] == 1);
}

/*
 * ip_normalize — see ip_text.h.
 */
bool
ip_normalize(const char *ip_text, char *out, size_t out_len)
{
    uint8_t a[16];
    static const uint8_t zero[16];

    if (inet_pton(AF_INET, ip_text, a) == 1) {
        return inet_ntop(AF_INET, a, out, (socklen_t)out_len) != NULL;
    }
    if (inet_pton(AF_INET6, ip_text, a) != 1) {
        return false;
    }
    if (memcmp(a, zero, 10) == 0 && a[10] == 0xFF && a[11] == 0xFF) {
        return inet_ntop(AF_INET, a + 12, out, (socklen_t)out_len) != NULL;
    }

    return inet_ntop(AF_INET6, a, out, (socklen_t)out_len) != NULL;
}
