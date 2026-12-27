/*
 * socket_records.h — the kernel's records in net.inet.tcp.pcblist_n and
 * net.inet.udp.pcblist_n.  They are not in the SDK: the layouts are from
 * Apple's published sources (xnu: bsd/sys/socketvar.h, bsd/netinet/in_pcb.h,
 * bsd/netinet/tcp_var.h), as far as they are read here.  Fields that are not
 * read are named for their place only.
 *
 * A list starts and ends with a socket_list_mark.  Between them each socket
 * has one record of every kind, each starting with its length and kind and
 * padded to 8 bytes.
 */
#ifndef SPARROW_SOCKET_RECORDS_H
#define SPARROW_SOCKET_RECORDS_H

#include <netinet/in.h>
#include <stdint.h>
#include <sys/types.h>

enum {
    record_socket   = 0x001,
    record_received = 0x002,    /* the receive buffer: not read */
    record_sent     = 0x004,    /* the send buffer: not read    */
    record_stats    = 0x008,
    record_address  = 0x010,
    record_tcp      = 0x020,
};

enum { traffic_classes = 4, tcp_timers = 4 };

/* socket_record's filter_flags: a proxy has taken the connection over. */
enum { filter_diverted = 0x08 };

#pragma pack(4)

struct socket_list_mark {
    uint32_t len;
    uint32_t count;
    uint64_t generation;            /* sockets made after it are not whole */
    uint64_t socket_generation;
};

struct record_head {
    uint32_t len;
    uint32_t kind;
};

struct socket_record {
    struct record_head head;
    uint64_t so;
    int16_t  type;
    uint32_t options;
    int16_t  linger;
    int16_t  state;
    uint64_t pcb;
    int32_t  protocol;
    int32_t  family;
    int16_t  queues[4];
    uint16_t error;
    pid_t    process_group;
    uint32_t oob_mark;
    uid_t    uid;
    pid_t    last_pid;
    pid_t    effective_pid;         /* whom a system helper acts for */
    uint64_t generation;
    uint32_t flags[2];
    int32_t  counts[2];
    uint32_t filter_flags;
};

struct stats_record {
    struct record_head head;
    struct {
        uint64_t packets_in;
        uint64_t bytes_in;
        uint64_t packets_out;
        uint64_t bytes_out;
    } classes[traffic_classes];
};

/* An IPv4 address is in the last four bytes. */
union address_record_ip {
    struct in6_addr v6;
    struct {
        uint32_t pad[3];
        struct in_addr v4;
    } mapped;
};

struct address_record {
    struct record_head head;
    uint64_t pcb;
    uint16_t remote_port;           /* network order, as the next */
    uint16_t local_port;
    uint64_t protocol_pcb;
    uint64_t generation;
    int32_t  flags;
    uint32_t flow;
    uint8_t  version;               /* address_v4, address_v6 */
    uint8_t  ttl;
    uint8_t  protocol;
    union address_record_ip remote;
    union address_record_ip local;
};

enum { address_v4 = 0x1, address_v6 = 0x2 };

struct tcp_record {
    struct record_head head;
    uint64_t segments;
    int32_t  duplicate_acks;
    int32_t  timers[tcp_timers];
    int32_t  state;                 /* tcp_state_closed, ... */
};

#pragma pack()

enum { tcp_state_closed = 0, tcp_state_listen = 1, tcp_state_time_wait = 10 };

#endif /* SPARROW_SOCKET_RECORDS_H */
