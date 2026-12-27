/*
 * socket_table.c — see socket_table.h.
 */
#include "socket_table.h"

#include "socket_records.h"

#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

enum { read_tries = 4, ports_words = (UINT16_MAX + 1) / 64 };

/* One socket's records, found so far. */
typedef struct {
    const struct socket_record  *socket;
    const struct stats_record   *stats;
    const struct address_record *address;
    const struct tcp_record     *tcp;
    uint32_t                     kinds;
} socket_parts;

/*
 * padded — a record's length with the padding after it.
 *
 * Inputs:
 *   len — its length
 *
 * Output:
 *   the length, a multiple of 8.
 */
static size_t
padded(uint32_t len)
{
    return ((size_t)len + 7) & ~(size_t)7;
}

/*
 * least_length — how long a record has to be for what is read of it.
 *
 * Inputs:
 *   kind — its kind
 *
 * Output:
 *   the length; 0 for a kind that is not read.
 */
static size_t
least_length(uint32_t kind)
{
    switch (kind) {
    case record_socket:
        return sizeof(struct socket_record);
    case record_stats:
        return sizeof(struct stats_record);
    case record_address:
        return sizeof(struct address_record);
    case record_tcp:
        return sizeof(struct tcp_record);
    default:
        return 0;
    }
}

/*
 * next_socket — gather the records of the next socket.
 *
 * Inputs:
 *   buf    — all records
 *   len    — their length
 *   at     — where to go on; moved past the socket
 *   wanted — the kinds a socket has
 *   parts  — receives them
 *
 * Output:
 *   1 when there is one, 0 at the end, -1 when the records make no sense.
 */
static int
next_socket(const char *buf, size_t len, size_t *at, uint32_t wanted, socket_parts *parts)
{
    memset(parts, 0, sizeof(*parts));
    while (*at + sizeof(struct record_head) <= len) {
        const struct record_head *head = (const void *)(buf + *at);

        if (head->len <= sizeof(struct socket_list_mark)) {
            return parts->kinds == 0 ? 0 : -1;          /* the closing mark */
        }
        if (head->len > len - *at || head->len < least_length(head->kind) || (parts->kinds & head->kind) != 0) {
            return -1;
        }
        switch (head->kind) {
        case record_socket:
            parts->socket = (const void *)head;
            break;
        case record_stats:
            parts->stats = (const void *)head;
            break;
        case record_address:
            parts->address = (const void *)head;
            break;
        case record_tcp:
            parts->tcp = (const void *)head;
            break;
        case record_received:
        case record_sent:
            break;
        default:
            *at += padded(head->len);                   /* a kind a newer macOS has added */
            continue;
        }
        parts->kinds |= head->kind;
        *at += padded(head->len);
        if ((parts->kinds & wanted) == wanted) {
            return 1;
        }
    }
    return parts->kinds == 0 ? 0 : -1;
}

/*
 * address_text — an address in words.
 *
 * Inputs:
 *   ip    — the address
 *   is_v4 — whether it is IPv4
 *   text  — receives it, INET6_ADDRSTRLEN long
 *
 * Output:
 *   false for an address that is unset or this Mac's own (loopback).
 */
static bool
address_text(const union address_record_ip *ip, bool is_v4, char *text)
{
    struct in6_addr v6 = ip->v6;

    if (!is_v4 && IN6_IS_ADDR_V4MAPPED(&v6)) {
        is_v4 = true;
    }
    if (is_v4) {
        uint32_t host = ntohl(ip->mapped.v4.s_addr);

        inet_ntop(AF_INET, &ip->mapped.v4, text, INET6_ADDRSTRLEN);
        return host != INADDR_ANY && !IN_LOOPBACK(host);
    }
    if (IN6_IS_ADDR_LINKLOCAL(&v6)) {
        v6.s6_addr[2] = v6.s6_addr[3] = 0;              /* the kernel keeps the interface in them */
    }
    inet_ntop(AF_INET6, &v6, text, INET6_ADDRSTRLEN);
    return !IN6_IS_ADDR_UNSPECIFIED(&v6) && !IN6_IS_ADDR_LOOPBACK(&v6);
}

/*
 * fill_entry — a socket's records as an entry.
 *
 * Inputs:
 *   parts    — the records
 *   protocol — the list's
 *   entry    — receives it
 *
 * Output:
 *   false for a socket that is connected to no other machine.  One of the
 *   Mac's own addresses can be both ends: some VPN tunnels do that.
 */
static bool
fill_entry(const socket_parts *parts, int protocol, socket_entry *entry)
{
    const struct socket_record *socket = parts->socket;
    const struct address_record *address = parts->address;
    bool is_v4 = (address->version & address_v4) != 0;

    memset(entry, 0, sizeof(*entry));
    if (address->remote_port == 0 || !address_text(&address->remote, is_v4, entry->remote)) {
        return false;
    }
    address_text(&address->local, is_v4, entry->local);
    if (strcmp(entry->local, entry->remote) == 0) {
        return false;
    }
    entry->ident = address->generation;
    entry->protocol = protocol;
    entry->pid = socket->effective_pid != 0 ? socket->effective_pid : socket->last_pid;
    entry->remote_port = ntohs(address->remote_port);
    entry->local_port = ntohs(address->local_port);
    entry->diverted = (socket->filter_flags & filter_diverted) != 0;
    entry->open = parts->tcp == NULL || entry->diverted ||
                  (parts->tcp->state != tcp_state_closed && parts->tcp->state != tcp_state_time_wait);
    for (int i = 0; i < traffic_classes; i++) {
        entry->bytes_in += parts->stats->classes[i].bytes_in;
        entry->bytes_out += parts->stats->classes[i].bytes_out;
    }
    return true;
}

/*
 * drop_incoming — take out the connections that came in: those whose local
 * port a program of this Mac listens on.
 *
 * Inputs:
 *   entries   — the entries
 *   count     — how many
 *   listening — a bit per port
 *
 * Output:
 *   how many are left.
 */
static size_t
drop_incoming(socket_entry *entries, size_t count, const uint64_t *listening)
{
    size_t kept = 0;

    for (size_t i = 0; i < count; i++) {
        uint16_t port = entries[i].local_port;

        if ((listening[port / 64] & (1ULL << (port % 64))) == 0) {
            entries[kept++] = entries[i];
        }
    }
    return kept;
}

/*
 * socket_table_parse — see socket_table.h.
 */
int
socket_table_parse(const void *buf, size_t len, int protocol, socket_entry **entries, size_t *count)
{
    const struct socket_list_mark *mark = buf;
    uint32_t wanted = record_socket | record_received | record_sent | record_stats | record_address |
                      (protocol == IPPROTO_TCP ? record_tcp : 0);
    uint64_t listening[ports_words] = { 0 };
    size_t first = *count;
    size_t room = *count;
    size_t at;
    socket_parts parts;
    int found;

    if (len < sizeof(*mark) || mark->len != sizeof(*mark)) {
        return EPROTO;
    }
    at = padded(mark->len);
    while ((found = next_socket(buf, len, &at, wanted, &parts)) == 1) {
        if (parts.socket->protocol != protocol) {
            if (parts.socket->protocol != 0) {
                return EPROTO;
            }
            continue;
        }
        if (parts.address->generation > mark->generation) {
            continue;                                   /* made or freed while the list was copied */
        }
        if (parts.tcp != NULL && parts.tcp->state == tcp_state_listen) {
            uint16_t port = ntohs(parts.address->local_port);

            listening[port / 64] |= 1ULL << (port % 64);
            continue;
        }
        if (*count == room) {
            size_t more = room == 0 ? 64 : room * 2;
            socket_entry *grown = realloc(*entries, more * sizeof(**entries));

            if (grown == NULL) {
                return ENOMEM;
            }
            *entries = grown;
            room = more;
        }
        if (fill_entry(&parts, protocol, &(*entries)[*count])) {
            (*count)++;
        }
    }
    if (found < 0) {
        return EPROTO;
    }
    *count = first + drop_incoming(*entries + first, *count - first, listening);
    return 0;
}

/*
 * read_list — one protocol's records from the kernel.
 *
 * Inputs:
 *   name — the sysctl
 *   buf  — receives them, to free()
 *   len  — receives their length
 *
 * Output:
 *   0 or an errno.
 */
static int
read_list(const char *name, void **buf, size_t *len)
{
    for (int i = 0; i < read_tries; i++) {
        *buf = NULL;
        *len = 0;
        if (sysctlbyname(name, NULL, len, NULL, 0) != 0) {
            return errno;
        }
        *buf = malloc(*len);
        if (*buf == NULL) {
            return ENOMEM;
        }
        if (sysctlbyname(name, *buf, len, NULL, 0) == 0) {
            return 0;
        }
        free(*buf);
        *buf = NULL;
        if (errno != ENOMEM) {                          /* ENOMEM: sockets were added in between */
            return errno;
        }
    }
    return ENOMEM;
}

/*
 * socket_table_read — see socket_table.h.
 */
int
socket_table_read(socket_entry **entries, size_t *count)
{
    static const struct {
        const char *name;
        int protocol;
    } lists[] = {
        { "net.inet.tcp.pcblist_n", IPPROTO_TCP },
        { "net.inet.udp.pcblist_n", IPPROTO_UDP },
    };
    int error = 0;

    *entries = NULL;
    *count = 0;
    for (size_t i = 0; i < sizeof(lists) / sizeof(lists[0]) && error == 0; i++) {
        void *buf;
        size_t len;

        error = read_list(lists[i].name, &buf, &len);
        if (error == 0) {
            error = socket_table_parse(buf, len, lists[i].protocol, entries, count);
            free(buf);
        }
    }
    if (error != 0) {
        free(*entries);
        *entries = NULL;
        *count = 0;
    }
    return error;
}
