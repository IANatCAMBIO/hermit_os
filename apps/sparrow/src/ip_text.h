/*
 * ip_text.h — IP addresses as text.  Any thread.
 */
#ifndef SPARROW_IP_TEXT_H
#define SPARROW_IP_TEXT_H

#include <stdbool.h>
#include <stddef.h>

/*
 * ip_is_public — whether an address is one on the internet.
 *
 * Inputs:
 *   ip_text — an IPv4 or IPv6 address
 *
 * Output:
 *   false for one of a local network, a tunnel or this Mac, and for what is
 *   no address.
 */
bool ip_is_public(const char *ip_text);

/*
 * ip_normalize — an address in its one canonical form, so that the same one
 * written two ways compares equal: IPv6 at its shortest, and an IPv4 address
 * inside an IPv6 one ("::ffff:192.0.2.1") as plain IPv4.
 *
 * Inputs:
 *   ip_text — an IPv4 or IPv6 address
 *   out     — receives the text
 *   out_len — its size; INET6_ADDRSTRLEN is always enough
 *
 * Output:
 *   false when it is no address.
 */
bool ip_normalize(const char *ip_text, char *out, size_t out_len);

#endif /* SPARROW_IP_TEXT_H */
