/*
 * connection_summary.m — see connection_summary.h.
 */
#import "connection_summary.h"

#import "ip_location.h"
#import "shared_claude.h"

#include "port_names.h"

static NSString *const role =
    @"You are a network analyst inside a macOS connection monitor. In at most 2 short sentences (under 45 words "
     "total, plain text, no markdown, no preamble), say what this connection is most likely doing and how confident "
     "you are. Use only the facts given; do not invent details. If it is unclear, say so.";

static const NSTimeInterval summary_timeout = 60;
static const NSUInteger summary_max         = 700;    /* characters */

/*
 * connection_facts — see connection_summary.h.
 */
NSString *
connection_facts(connection *connection)
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    char service[64];
    char note[160];

    port_describe(connection.port, connection.protocol.UTF8String, service, sizeof(service), note, sizeof(note));
    [lines addObject:[NSString stringWithFormat:@"Program: %@ (%@)", connection.program.name,
                                                connection.program.path.stringByAbbreviatingWithTildeInPath]];
    [lines addObject:@"Direction: outgoing (this Mac connected to the remote host)"];
    [lines addObject:[NSString stringWithFormat:@"Remote address: %@", connection.address]];
    [lines addObject:[NSString stringWithFormat:@"Remote port: %d over %@ (%s: %s)", connection.port,
                                                connection.protocol, service, note]];
    if (connection.host.length > 0) {
        [lines addObject:[@"Reverse DNS: " stringByAppendingString:connection.host]];
    }
    if (connection.location != nil) {
        [lines addObject:[@"Location: " stringByAppendingString:ip_location_place(connection.location)]];
        [lines addObject:[@"Network owner: " stringByAppendingString:ip_location_owner(connection.location)]];
    }
    [lines addObject:[NSString stringWithFormat:@"Received: %@", connection_cell(connection,
                                                                                 connection_column_received)]];
    [lines addObject:connection.sent_unknown
                         ? @"Sent: not known, as a proxy on this Mac carries the connection"
                         : [NSString stringWithFormat:@"Sent: %@", connection_cell(connection,
                                                                                   connection_column_sent)]];
    return [lines componentsJoinedByString:@"\n"];
}

/*
 * connection_summarize — see connection_summary.h.
 */
void
connection_summarize(NSString *facts, void (^done)(NSString *, NSString *))
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *problem = nil;
        NSString *summary = shared_claude_text(role, facts, @"haiku", summary_timeout, &problem);

        if (summary.length > summary_max) {
            summary = [[summary substringToIndex:summary_max] stringByAppendingString:@"…"];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(summary, problem); });
    });
}
