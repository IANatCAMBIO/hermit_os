/*
 * socket_table.h — the Mac's TCP and UDP sockets with their byte counts, as
 * the kernel keeps them: what netstat prints, read with one system call per
 * protocol and no other process.  Any thread.
 */
#ifndef SPARROW_SOCKET_TABLE_H
#define SPARROW_SOCKET_TABLE_H

#include <netinet/in.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

typedef struct {
    uint64_t ident;                     /* this socket's alone, among those of its protocol         */
    int      protocol;                  /* IPPROTO_TCP or IPPROTO_UDP                               */
    pid_t    pid;                       /* the program it is for, not a system helper acting for it */
    char     remote[INET6_ADDRSTRLEN];
    uint16_t remote_port;
    char     local[INET6_ADDRSTRLEN];
    uint16_t local_port;
    uint64_t bytes_in;                  /* since the socket was made */
    uint64_t bytes_out;
    bool     open;                      /* connected or connecting   */
    bool     diverted;                  /* a proxy carries it: the kernel counts only part
                                           of it, and calls it closed throughout */
} socket_entry;

/*
 * socket_table_read — every connection from this Mac to another: sockets
 * with a remote address, less those to the Mac itself and those that came in
 * to a port a program listens on.
 *
 * Inputs:
 *   entries — receives an array to free(); NULL when there are none
 *   count   — receives how many
 *
 * Output:
 *   0, or an errno: EPROTO when the kernel's records are not laid out as
 *   expected, which a new macOS can cause.
 */
int socket_table_read(socket_entry **entries, size_t *count);

/*
 * socket_table_parse — the connections in one protocol's records.
 *
 * Inputs:
 *   buf      — the records, from sysctl net.inet.<protocol>.pcblist_n
 *   len      — their length
 *   protocol — IPPROTO_TCP or IPPROTO_UDP
 *   entries  — an array from malloc, or NULL; receives it, grown
 *   count    — how many it holds; receives how many it does now
 *
 * Output:
 *   as socket_table_read.  What entries holds stays valid on failure.
 */
int socket_table_parse(const void *buf, size_t len, int protocol, socket_entry **entries, size_t *count);

#endif /* SPARROW_SOCKET_TABLE_H */
