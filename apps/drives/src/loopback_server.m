/*
 * loopback_server.m — a web server on this Mac alone.
 */
#import "loopback_server.h"

#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>

enum { request_max = 8192, waiting_max = 8, silence_limit_s = 5 };

/*
 * loopback_query — see loopback_server.h.
 */
NSDictionary<NSString *, NSString *> *
loopback_query(NSString *request)
{
    NSArray<NSString *> *words = [[request componentsSeparatedByString:@"\r\n"].firstObject
        componentsSeparatedByString:@" "];
    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary dictionary];
    NSURLComponents *target;

    if (words.count < 2 || ![words[0] isEqualToString:@"GET"]) {
        return values;
    }
    target = [NSURLComponents componentsWithString:[@"http://127.0.0.1" stringByAppendingString:words[1]]];
    for (NSURLQueryItem *item in target.queryItems) {
        values[item.name] = item.value;
    }
    return values;
}

/*
 * open_listener — listen on a free port of the loopback address.
 *
 * Inputs:
 *   port — receives the port
 *
 * Output: the socket, or -1 with errno set.
 */
static int
open_listener(uint16_t *port)
{
    struct sockaddr_in address = { .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t length = sizeof(address);
    int listener = socket(AF_INET, SOCK_STREAM, 0);

    if (listener < 0) {
        return -1;
    }
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)) != 0 || listen(listener, waiting_max) != 0 ||
        getsockname(listener, (struct sockaddr *)&address, &length) != 0 ||
        fcntl(listener, F_SETFL, O_NONBLOCK) != 0) {
        int reason = errno;

        close(listener);
        errno = reason;
        return -1;
    }
    *port = ntohs(address.sin_port);
    return listener;
}

/*
 * serve — read one request, answer it and hang up.
 *
 * Inputs:
 *   connection — the socket, closed here
 *   answer     — gives the sentence to show
 */
static void
serve(int connection, NSString *(^answer)(NSDictionary<NSString *, NSString *> *values))
{
    struct timeval limit = { .tv_sec = silence_limit_s };
    int on = 1;
    char request[request_max];
    ssize_t length;

    /* It has the listener's O_NONBLOCK. */
    fcntl(connection, F_SETFL, 0);
    setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof(limit));
    setsockopt(connection, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof(limit));
    setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    length = read(connection, request, sizeof(request));
    if (length > 0) {
        NSString *text = [[NSString alloc] initWithBytes:request length:(NSUInteger)length
                                                encoding:NSUTF8StringEncoding];
        NSString *page = [NSString stringWithFormat:
            @"<!doctype html><meta charset=utf-8><title>Drives</title>"
             "<body style='font:16px -apple-system;text-align:center;padding:4em;color-scheme:light dark'><p>%@</p>",
            answer(loopback_query(text ?: @""))];
        NSData *body = [page dataUsingEncoding:NSUTF8StringEncoding];
        NSMutableData *reply = [[[NSString stringWithFormat:
            @"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %lu\r\n"
             "Connection: close\r\n\r\n", (unsigned long)body.length]
        dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];

        [reply appendData:body];
        write(connection, reply.bytes, reply.length);
    }
    close(connection);
}

@implementation loopback_server {
    dispatch_source_t _source;
}

/*
 * init_with_answer:error: — see loopback_server.h.
 */
- (instancetype)
init_with_answer:(NSString *(^)(NSDictionary<NSString *, NSString *> *values))answer error:(NSError **)error
{
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    uint16_t port = 0;
    int listener;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    listener = open_listener(&port);
    if (listener < 0) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
        }
        return nil;
    }
    _address = [NSString stringWithFormat:@"http://127.0.0.1:%u", port];
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)listener, 0, queue);
    dispatch_source_set_event_handler(_source, ^{
        int connection = accept(listener, NULL, NULL);

        if (connection >= 0) {
            dispatch_async(queue, ^{
                serve(connection, answer);
            });
        }
    });
    dispatch_source_set_cancel_handler(_source, ^{
        close(listener);
    });
    dispatch_resume(_source);
    return self;
}

/*
 * dealloc — stop.
 */
- (void)
dealloc
{
    [self stop];
}

/*
 * stop — see loopback_server.h.
 */
- (void)
stop
{
    if (_source != nil) {
        dispatch_source_cancel(_source);
    }
}

@end
