/*
 * helper_client.m — talking to the helper.
 */
#import "helper_client.h"

#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

/* After the helper has gone it is looked for again after these many seconds,
 * and then only when something else calls for it. */
static const int64_t retry_after_s[] = { 2, 12, 30 };
enum { retry_count = sizeof retry_after_s / sizeof retry_after_s[0] };

/* All but the two blocks is used on _queue. */
@implementation helper_client {
    NSString *_path;
    dispatch_queue_t _queue;
    dispatch_source_t _source;      /* nil without a connection */
    int _socket;
    NSMutableData *_unread;
    NSMutableData *_records;        /* those of _topic so far   */
    NSString *_topic;               /* nil outside begin … end  */
}

/*
 * init_with_socket: — see helper_client.h.
 */
- (instancetype)
init_with_socket:(NSString *)path
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _path = [path copy];
    _queue = dispatch_queue_create("io.camb.hermit.audit.client",
                                   dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    return self;
}

/*
 * connect — see helper_client.h.
 */
- (void)
connect
{
    dispatch_async(_queue, ^{
        [self open];
    });
}

/*
 * send: — see helper_client.h.
 */
- (void)
send:(NSString *)line
{
    NSData *bytes = [[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];

    dispatch_async(_queue, ^{
        /* A line is far smaller than a socket's room: it goes whole, or the
         * helper has gone, and the source will tell. */
        if (self->_source != nil && write(self->_socket, bytes.bytes, bytes.length) < 0) {
            NSLog(@"could not reach the helper: %s", strerror(errno));
        }
    });
}

/*
 * tell_connected: — pass on that the connection was made or lost.
 *
 * Inputs:
 *   connected — which
 */
- (void)
tell_connected:(BOOL)connected
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.connection_changed(connected);
    });
}

/*
 * open — connect, if there is no connection.
 */
- (void)
open
{
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    const int yes = 1;
    int descriptor;
    __weak helper_client *weak_self = self;

    if (_source != nil) {
        return;
    }
    descriptor = socket(AF_UNIX, SOCK_STREAM, 0);
    if (descriptor < 0 ||
        strlcpy(address.sun_path, _path.fileSystemRepresentation, sizeof address.sun_path) >= sizeof address.sun_path ||
        connect(descriptor, (struct sockaddr *)&address, sizeof address) != 0) {
        if (descriptor >= 0) {
            close(descriptor);
        }
        [self tell_connected:NO];
        return;
    }
    fcntl(descriptor, F_SETFD, FD_CLOEXEC);
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    _socket = descriptor;
    _unread = [NSMutableData data];
    _topic = nil;
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)descriptor, 0, _queue);
    dispatch_source_set_event_handler(_source, ^{
        [weak_self read];
    });
    dispatch_source_set_cancel_handler(_source, ^{
        close(descriptor);
    });
    dispatch_resume(_source);
    [self tell_connected:YES];
}

/*
 * read — the helper said something, or has gone.
 */
- (void)
read
{
    char block[16384];
    ssize_t got = read(_socket, block, sizeof block);
    const char *from, *end;

    if (got < 0 && errno == EINTR) {
        return;
    }
    if (got <= 0) {
        dispatch_source_cancel(_source);
        _source = nil;
        [self tell_connected:NO];
        for (int i = 0; i < retry_count; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, retry_after_s[i] * (int64_t)NSEC_PER_SEC), _queue, ^{
                [self open];
            });
        }
        return;
    }
    [_unread appendBytes:block length:(NSUInteger)got];
    from = _unread.bytes;
    end = from + _unread.length;
    for (const char *newline; (newline = memchr(from, '\n', (size_t)(end - from))) != NULL; from = newline + 1) {
        [self read_line:from length:(NSUInteger)(newline - from)];
    }
    [_unread replaceBytesInRange:NSMakeRange(0, (NSUInteger)(from - (const char *)_unread.bytes)) withBytes:NULL length:0];
}

/*
 * read_line:length: — one line: a record of those being collected, or
 * something to pass on.
 *
 * Inputs:
 *   bytes  — the line
 *   length — its length, without its end
 */
- (void)
read_line:(const char *)bytes length:(NSUInteger)length
{
    NSString *line, *topic, *text;
    NSRange tab;

    if (_topic != nil && !(length > 4 && memcmp(bytes, "end\t", 4) == 0)) {
        [_records appendBytes:bytes length:length + 1];
        return;
    }
    line = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] ?: @"";
    tab = [line rangeOfString:@"\t"];
    topic = tab.location != NSNotFound ? [line substringToIndex:tab.location] : line;
    text = tab.location != NSNotFound ? [line substringFromIndex:NSMaxRange(tab)] : @"";
    if ([topic isEqualToString:@"begin"]) {
        _topic = text;
        _records = [NSMutableData data];
        return;
    }
    if ([topic isEqualToString:@"end"]) {
        topic = _topic;
        /* A name that is not UTF-8 must not cost the whole snapshot; each of
         * its bytes becomes the letter of that number, always the same. */
        text = [[NSString alloc] initWithData:_records encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:_records encoding:NSISOLatin1StringEncoding];
        _topic = nil;
        _records = nil;
        if (topic == nil) {
            return;
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        self.heard(topic, text);
    });
}

@end
