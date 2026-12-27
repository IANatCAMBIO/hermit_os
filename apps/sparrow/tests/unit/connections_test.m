/*
 * connections_test.m — reading the kernel's records, the list made of them,
 * and what is said about addresses, ports, programs and threats.
 */
#import "connection_list.h"
#import "connection_summary.h"
#import "ip_location.h"
#import "program_files.h"
#import "threat_list.h"

#include "ip_text.h"
#include "port_names.h"
#include "socket_records.h"
#include "test_check.h"

#include <arpa/inet.h>
#include <errno.h>

/*
 * add_record — append a record, padded as the kernel does.
 *
 * Inputs:
 *   data   — receives it
 *   record — the record, its length in its first field
 */
static void
add_record(NSMutableData *data, const void *record)
{
    uint32_t len = *(const uint32_t *)record;

    [data appendBytes:record length:len];
    [data increaseLengthBy:((len + 7) & ~7u) - len];
}

/*
 * add_socket — append a TCP socket's six records.
 *
 * Inputs:
 *   data        — receives them
 *   ident       — its number
 *   remote      — an IPv4 address
 *   local_port  — this Mac's port
 *   state       — its TCP state
 *   filter      — its filter flags
 */
static void
add_socket(NSMutableData *data, uint64_t ident, const char *remote, uint16_t local_port, int state, uint32_t filter)
{
    struct socket_record socket = { .head = { sizeof(socket), record_socket }, .protocol = IPPROTO_TCP,
                                    .last_pid = 12, .effective_pid = 34, .filter_flags = filter };
    struct { struct record_head head; uint64_t pad[4]; } buffer = { .head = { sizeof(buffer), record_received } };
    struct stats_record stats = { .head = { sizeof(stats), record_stats } };
    struct address_record address = { .head = { sizeof(address), record_address }, .generation = ident,
                                      .version = address_v4, .local_port = htons(local_port) };
    struct tcp_record tcp = { .head = { sizeof(tcp), record_tcp }, .state = state };

    stats.classes[0].bytes_in = 100;
    stats.classes[3].bytes_in = 5;
    stats.classes[1].bytes_out = 7;
    inet_pton(AF_INET, remote, &address.remote.mapped.v4);
    inet_pton(AF_INET, "192.0.2.1", &address.local.mapped.v4);
    address.remote_port = htons(strcmp(remote, "0.0.0.0") == 0 ? 0 : 443);
    add_record(data, &socket);
    add_record(data, &buffer);
    buffer.head.kind = record_sent;
    add_record(data, &buffer);
    add_record(data, &stats);
    add_record(data, &address);
    add_record(data, &tcp);
}

/*
 * test_table — which sockets are connections, and that damaged records are
 * refused.
 */
static void
test_table(void)
{
    struct socket_list_mark mark = { .len = sizeof(mark), .generation = 50 };
    NSMutableData *data = [NSMutableData data];
    socket_entry *entries = NULL;
    size_t count = 0;

    add_record(data, &mark);
    add_socket(data, 1, "198.51.100.7", 50001, 4, 0);
    add_socket(data, 2, "0.0.0.0", 8080, tcp_state_listen, 0);
    add_socket(data, 3, "198.51.100.8", 8080, 4, 0);
    add_socket(data, 4, "127.0.0.1", 50002, 4, 0);
    add_socket(data, 5, "192.0.2.1", 50003, 4, 0);
    add_socket(data, 6, "198.51.100.9", 50004, tcp_state_closed, filter_diverted);
    add_socket(data, 99, "198.51.100.10", 50005, 4, 0);
    add_record(data, &mark);
    check(socket_table_parse(data.bytes, data.length, IPPROTO_TCP, &entries, &count) == 0, "table: read");
    check(count == 2, "table: not listeners, those that came in, this Mac's own, or half-copied ones");
    if (count == 2) {
        check_str(entries[0].remote, "198.51.100.7", "table: the address");
        check(entries[0].remote_port == 443 && entries[0].local_port == 50001, "table: the ports");
        check(entries[0].pid == 34, "table: the program, not its helper");
        check(entries[0].bytes_in == 105 && entries[0].bytes_out == 7, "table: every traffic class counts");
        check(entries[0].open && !entries[0].diverted, "table: open");
        check(entries[1].open && entries[1].diverted, "table: a proxied one is open though it says closed");
    }
    free(entries);

    entries = NULL;
    count = 0;
    check(socket_table_parse(data.bytes, data.length / 2, IPPROTO_TCP, &entries, &count) == EPROTO,
          "table: half of one is refused");
    free(entries);
    entries = NULL;
    count = 0;
    ((struct record_head *)((char *)data.mutableBytes + sizeof(mark)))->len = 40;
    check(socket_table_parse(data.bytes, data.length, IPPROTO_TCP, &entries, &count) == EPROTO,
          "table: a record of another size is refused");
    free(entries);
}

/*
 * make_entry — a socket.
 *
 * Inputs:
 *   ident     — its number
 *   remote    — where to
 *   bytes_in  — received
 *   bytes_out — sent
 *
 * Output:
 *   the entry, of process 7.
 */
static socket_entry
make_entry(uint64_t ident, const char *remote, uint64_t bytes_in, uint64_t bytes_out)
{
    socket_entry entry = { .ident = ident, .protocol = IPPROTO_TCP, .pid = 7, .remote_port = 443,
                           .bytes_in = bytes_in, .bytes_out = bytes_out, .open = true };

    strlcpy(entry.remote, remote, sizeof(entry.remote));
    strlcpy(entry.local, "192.0.2.1", sizeof(entry.local));
    return entry;
}

/*
 * test_list — readings add up, and closed connections stay until cleared.
 */
static void
test_list(void)
{
    connection_list *list = [[connection_list alloc] init];
    NSDictionary *paths = @{ @7 : @"/Applications/Example.app" };
    socket_entry first[] = { make_entry(1, "198.51.100.7", 100, 10), make_entry(2, "198.51.100.7", 1, 1) };
    socket_entry second[] = { make_entry(1, "198.51.100.7", 150, 10), make_entry(3, "198.51.100.8", 5, 5) };
    NSArray<connection_program *> *rows;
    connection *busy;

    [list take:first count:2 paths:paths icons:@{} now:[NSDate date]];
    rows = [list arrange:@"" key:connection_column_name ascending:YES];
    check(rows.count == 1 && rows[0].shown.count == 1, "list: one row for two sockets to one place");
    check_str(rows[0].name, @"Example", @"list: the program");
    busy = rows[0].shown[0];
    check_str(busy.name, @"198.51.100.7:443 (HTTPS)", @"list: the connection");
    check(busy.sockets == 2 && busy.bytes_in == 101 && busy.bytes_out == 11, "list: the sockets add up");
    check(busy.state == connection_idle && busy.last_active == nil && busy.was_open_before,
          "list: nothing is known of what came before");

    second[1].diverted = true;
    second[1].bytes_out = 0;
    [list take:second count:2 paths:paths icons:@{} now:[NSDate date]];
    rows = [list arrange:@"" key:connection_column_name ascending:YES];
    check(rows[0].shown.count == 2 && rows[0].shown[0] == busy, "list: a new one, and the same row as before");
    check(busy.sockets == 1 && busy.bytes_in == 151, "list: what a closed socket moved stays");
    check(busy.state == connection_active, "list: bytes moved");
    check_str(connection_cell(rows[0].shown[1], connection_column_sent), @"Proxied", @"list: a proxy hides it");
    check([connection_cell(rows[0], connection_column_sent) hasSuffix:@"+"], "list: so the sum is a least");
    check([list arrange:@"example 100.8" key:connection_column_name ascending:YES][0].shown.count == 1,
          "list: a search for all its words");
    check([list arrange:@"nothing" key:connection_column_name ascending:YES].count == 0, "list: that finds nothing");

    [list take:second + 1 count:1 paths:paths icons:@{} now:[NSDate date]];
    check(busy.state == connection_closed && [list open_count] == 1, "list: closed");
    check([list arrange:@"" key:connection_column_name ascending:YES][0].shown.count == 2, "list: but still there");
    [list drop_closed];
    check([list arrange:@"" key:connection_column_name ascending:YES][0].shown.count == 1, "list: until cleared");
    [list drop_all];
    check([list arrange:@"" key:connection_column_name ascending:YES].count == 0, "list: let go");
}

/*
 * test_facts — what Claude is told leaves this Mac out.
 */
static void
test_facts(void)
{
    connection_list *list = [[connection_list alloc] init];
    socket_entry entry = make_entry(1, "198.51.100.7", 100, 10);
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"bin/tool"];
    connection *row;
    NSString *text;

    [list take:&entry count:1 paths:@{ @7 : path } icons:@{} now:[NSDate date]];
    row = [list arrange:@"" key:connection_column_name ascending:YES][0].shown[0];
    row.location = @{ @"city" : @"Ashburn", @"country" : @"United States", @"isp" : @"Example", @"org" : @"Example" };
    text = connection_facts(row);
    check([text containsString:@"198.51.100.7"] && [text containsString:@"HTTPS"], "facts: where to");
    check([text containsString:@"Ashburn, United States"], "facts: the place, once it is known");
    check(![text containsString:@"192.0.2.1"] && ![text containsString:NSHomeDirectory()],
          "facts: neither this Mac's address nor the user's name");
    check_str(ip_location_owner(row.location), @"Example", @"location: the owner is not said twice");
}

/*
 * test_texts — addresses, ports and programs.
 */
static void
test_texts(void)
{
    char out[INET6_ADDRSTRLEN];
    char note[160];

    check(ip_is_public("8.8.8.8") && ip_is_public("2001:4860:4860::8888"), "address: public");
    check(!ip_is_public("10.1.2.3") && !ip_is_public("100.64.0.1") && !ip_is_public("fe80::1") &&
          !ip_is_public("example.com"), "address: not public");
    check(ip_normalize("::ffff:8.8.8.8", out, sizeof(out)), "address: IPv4 in IPv6");
    check_str(out, "8.8.8.8", "address: is IPv4");
    check(!ip_normalize("example.com", out, sizeof(out)), "address: a name is none");
    check(port_describe(443, "UDP", out, sizeof(out), note, sizeof(note)), "port: known");
    check_str(out, "QUIC / HTTP/3", "port: by protocol");
    check(!port_describe(54321, "TCP", out, sizeof(out), note, sizeof(note)), "port: not known");

    check_str(program_app(@"/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B"), @"/Applications/A.app",
              @"program: a helper is its app");
    check_str(program_app(@"/usr/bin/ssh"), @"/usr/bin/ssh", @"program: in no app");
    check_str(program_name(@"/Applications/A.app"), @"A", @"program: an app's name");
    check_str(program_name(@"/x/share/claude/versions/2.1.337"), @"claude", @"program: a version is no name");
}

/*
 * test_threats — the list's format, its copy on the disk, and searching it.
 */
static void
test_threats(void)
{
    NSString *json = @"{\"name\":\"Test\",\"indicators\":["
                      "{\"indicator\":\"198.51.100.7\",\"type\":\"IPv4\",\"is_active\":1,\"expiration\":null},"
                      "{\"indicator\":\"198.51.100.8\",\"type\":\"IPv4\",\"is_active\":0},"
                      "{\"indicator\":\"198.51.100.9\",\"type\":\"IPv4\",\"expiration\":\"2020-01-01T00:00:00\"},"
                      "{\"indicator\":\"2001:DB8:0::1\",\"type\":\"IPv6\",\"expiration\":\"2999-01-01T00:00:00\"},"
                      "{\"indicator\":\"example.com\",\"type\":\"domain\"},{\"indicator\":5},7]}";
    NSString *name = nil;
    NSSet *addresses = threat_list_parse([json dataUsingEncoding:NSUTF8StringEncoding], [NSDate date], &name);
    NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    threat_list *list = [[threat_list alloc] init_with_file:file];

    check([addresses isEqual:([NSSet setWithArray:@[ @"198.51.100.7", @"2001:db8::1" ]])],
          "threats: only addresses in force");
    check_str(name, @"Test", @"threats: the list's name");
    check(threat_list_parse([@"[]" dataUsingEncoding:NSUTF8StringEncoding], [NSDate date], &name) == nil,
          "threats: something else is refused");
    check(![list contains:@"198.51.100.7"], "threats: none before there is a list");
    [@{ @"name" : @"Test", @"fetched" : [NSDate date], @"addresses" : addresses.allObjects } writeToFile:file
                                                                                              atomically:YES];
    [list start];
    check(check_wait(^bool { return [list contains:@"198.51.100.7"]; }, 5), "threats: the copy kept is used");
    check([list contains:@"2001:db8:0:0::1"] && ![list contains:@"198.51.100.8"] && ![list contains:nil],
          "threats: searched");
    list.enabled = NO;
    check(![list contains:@"198.51.100.7"], "threats: not when switched off");
    list.enabled = YES;
    [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
}

/*
 * main — run them all.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    @autoreleasepool {
        test_table();
        test_list();
        test_facts();
        test_texts();
        test_threats();
    }
    return check_result();
}
