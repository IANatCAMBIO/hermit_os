/*
 * connection_list.m — see connection_list.h.
 */
#import "connection_list.h"

#import "program_files.h"
#import "shared_ui.h"
#import "utilities.h"

#include "identity.h"
#include "look.h"
#include "port_names.h"

NSString *const connection_column_name     = @"name";
NSString *const connection_column_state    = @"state";
NSString *const connection_column_sockets  = @"sockets";
NSString *const connection_column_received = @"bytes_in";
NSString *const connection_column_sent     = @"bytes_out";
NSString *const connection_column_last     = @"last_active";

/* With more connections than this the closed ones go, so that a window left
 * open for weeks does not grow without end. */
static const NSUInteger connections_max = 3000;

/* ── The rows ──────────────────────────────────────────────────────────── */

@interface connection ()
@property (nonatomic, readwrite, weak) connection_program *program;
@property (nonatomic, readwrite, copy) NSString *address;
@property (nonatomic, readwrite) uint16_t port;
@property (nonatomic, readwrite) NSString *protocol;
@property (nonatomic, readwrite, copy) NSString *source;
@property (nonatomic, readwrite) NSDate *first_seen;
@property (nonatomic, readwrite) BOOL was_open_before;
@property (nonatomic, readwrite) NSUInteger sockets;
@property (nonatomic, readwrite) uint64_t bytes_in;
@property (nonatomic, readwrite) uint64_t bytes_out;
@property (nonatomic, readwrite) BOOL sent_unknown;
@property (nonatomic, readwrite) NSDate *last_active;
@end

@implementation connection {
    NSString *_name;
}

/*
 * name — the address and the port, with the port's service if it is known.
 *
 * Output:
 *   for example "192.0.2.10:443 (HTTPS)".
 */
- (NSString *)
name
{
    char service[64];
    char note[160];
    NSString *format = [_address containsString:@":"] ? @"[%@]:%d" : @"%@:%d";

    if (_name == nil) {
        _name = [NSString stringWithFormat:format, _address, _port];
        if (port_describe(_port, _protocol.UTF8String, service, sizeof(service), note, sizeof(note))) {
            _name = [_name stringByAppendingFormat:@" (%s)", service];
        }
    }
    return _name;
}

/*
 * state — whether it is open, and whether anything moves.
 *
 * Output:
 *   the state.
 */
- (connection_state)
state
{
    if (_sockets == 0) {
        return connection_closed;
    }
    return _last_active != nil && -_last_active.timeIntervalSinceNow < look_active_s ? connection_active
                                                                                     : connection_idle;
}

/*
 * matches: — whether a search finds it.
 *
 * Inputs:
 *   words — the words, all to be found
 *
 * Output:
 *   YES if so.
 */
- (BOOL)
matches:(NSArray<NSString *> *)words
{
    NSString *text = [NSString stringWithFormat:@"%@ %@ %@ %@ %@", _program.name, _program.path, self.name, _protocol,
                                                _host ?: @""];

    for (NSString *word in words) {
        if (word.length > 0 && ![text localizedCaseInsensitiveContainsString:word]) {
            return NO;
        }
    }
    return YES;
}

@end

@interface connection_program ()
@property (nonatomic, readwrite, copy) NSString *path;
@property (nonatomic, readwrite) NSImage *icon;
@property (nonatomic, readwrite) NSArray<connection *> *shown;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, connection *> *connections;   /* by where to */
@end

@implementation connection_program {
    NSString *_name;
}

/*
 * init_with_path: — a program without connections.
 *
 * Inputs:
 *   path — its app or file; @"" when it is not known
 *
 * Output:
 *   the program.
 */
- (instancetype)
init_with_path:(NSString *)path
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _path = [path copy];
    _name = path.length > 0 ? program_name(path) : @"Unknown Program";
    _connections = [NSMutableDictionary dictionary];
    _shown = @[];
    return self;
}

/*
 * name, state, sockets, bytes_in, bytes_out, sent_unknown, last_active — its
 * connections' taken together.
 */
- (NSString *)
name
{
    return _name;
}

- (connection_state)
state
{
    connection_state state = connection_closed;

    for (connection *each in _connections.allValues) {
        state = MIN(state, each.state);
    }
    return state;
}

- (NSUInteger)
sockets
{
    NSUInteger sum = 0;

    for (connection *each in _connections.allValues) {
        sum += each.sockets;
    }
    return sum;
}

- (uint64_t)
bytes_in
{
    uint64_t sum = 0;

    for (connection *each in _connections.allValues) {
        sum += each.bytes_in;
    }
    return sum;
}

- (uint64_t)
bytes_out
{
    uint64_t sum = 0;

    for (connection *each in _connections.allValues) {
        sum += each.bytes_out;
    }
    return sum;
}

- (BOOL)
sent_unknown
{
    for (connection *each in _connections.allValues) {
        if (each.sent_unknown) {
            return YES;
        }
    }
    return NO;
}

- (NSDate *)
last_active
{
    NSDate *last = nil;

    for (connection *each in _connections.allValues) {
        last = last == nil || [each.last_active compare:last] == NSOrderedDescending ? each.last_active : last;
    }
    return last;
}

@end

/*
 * compare_rows — two rows in a column's order; those equal in it by name.  By
 * last activity all active rows are equal: they would otherwise change places,
 * and the whole list be drawn again, at every reading.
 *
 * Inputs:
 *   a, b      — the rows
 *   key       — the column
 *   ascending — which way
 *
 * Output:
 *   the order.
 */
static NSComparisonResult
compare_rows(id<connection_row> a, id<connection_row> b, NSString *key, BOOL ascending)
{
    NSComparisonResult order;

    if ([key isEqualToString:connection_column_name]) {
        order = [a.name localizedStandardCompare:b.name];
        return ascending ? order : -order;
    }
    if ([key isEqualToString:connection_column_last]) {
        order = a.state == connection_active && b.state == connection_active
                    ? NSOrderedSame
                    : [a.last_active ?: NSDate.distantPast compare:b.last_active ?: NSDate.distantPast];
    } else {
        order = [[(NSObject *)a valueForKey:key] compare:[(NSObject *)b valueForKey:key]];
    }
    if (order == NSOrderedSame) {
        return [a.name localizedStandardCompare:b.name];
    }
    return ascending ? order : -order;
}

/*
 * connection_cell — see connection_list.h.
 */
NSString *
connection_cell(id<connection_row> row, NSString *column)
{
    if ([column isEqualToString:connection_column_name]) {
        return row.name;
    }
    if ([column isEqualToString:connection_column_state]) {
        switch (row.state) {
        case connection_active:
            return @"🟢 Active";
        case connection_idle:
            return @"🔴 Idle";
        case connection_closed:
            break;
        }
        return @"🪦 Closed";
    }
    if ([column isEqualToString:connection_column_sockets]) {
        return [NSString stringWithFormat:@"%lu", (unsigned long)row.sockets];
    }
    if ([column isEqualToString:connection_column_received]) {
        return shared_ui_format_bytes((int64_t)row.bytes_in);
    }
    if ([column isEqualToString:connection_column_sent]) {
        if (row.sent_unknown) {
            return row.bytes_out == 0 ? @"Proxied"
                                      : [shared_ui_format_bytes((int64_t)row.bytes_out) stringByAppendingString:@" +"];
        }
        return shared_ui_format_bytes((int64_t)row.bytes_out);
    }
    return row.last_active == nil          ? @"–"
         : row.state == connection_active  ? @"Now"
         : shared_ui_format_date((int64_t)row.last_active.timeIntervalSince1970, @"HH:mm:ss");
}

/* ── The list ──────────────────────────────────────────────────────────── */

/* A socket as it was last read. */
@interface seen_socket : NSObject
@property (nonatomic) connection *connection;   /* nil: it was closed already when the list was begun */
@property (nonatomic) uint64_t bytes_in;
@property (nonatomic) uint64_t bytes_out;
@end

@implementation seen_socket
@end

/*
 * socket_key — a socket's number, for a dictionary: its protocol's lists
 * count on their own.
 *
 * Inputs:
 *   entry — the socket
 *
 * Output:
 *   the key.
 */
static NSNumber *
socket_key(const socket_entry *entry)
{
    return @(entry->ident * 2 + (entry->protocol == IPPROTO_UDP));
}

@implementation connection_list {
    dispatch_queue_t _reader;
    NSMutableDictionary<NSNumber *, NSString *> *_paths;        /* the reader's: by socket, as process
                                                                   numbers are used again */
    NSMutableDictionary<NSString *, NSImage *> *_icons;         /* the reader's: by path  */
    NSMutableDictionary<NSString *, connection_program *> *_programs;
    NSDictionary<NSNumber *, seen_socket *> *_sockets;          /* nil: the next reading begins the list */
    NSUInteger _turn;                                           /* counts drop_all: an older reading is ignored */
    BOOL _reading;
}

/*
 * init — an empty list.
 *
 * Output:
 *   the list.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _reader = dispatch_queue_create("io.camb.hermit.sparrow.connections",
                                    dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                            QOS_CLASS_UTILITY, 0));
    _paths = [NSMutableDictionary dictionary];
    _icons = [NSMutableDictionary dictionary];
    _programs = [NSMutableDictionary dictionary];
    return self;
}

/*
 * find_paths:count:icons: — the programs of the sockets read, on the reader's
 * queue.  Only a socket not seen before is looked up.
 *
 * Inputs:
 *   entries — the sockets
 *   count   — how many
 *   icons   — receives the programs' icons, by path
 *
 * Output:
 *   the apps or files, by process number; none for a process that is gone.
 */
- (NSDictionary<NSNumber *, NSString *> *)
find_paths:(const socket_entry *)entries count:(size_t)count icons:(NSDictionary<NSString *, NSImage *> **)icons
{
    NSMutableDictionary<NSNumber *, NSString *> *current = [NSMutableDictionary dictionaryWithCapacity:count];
    NSMutableDictionary<NSNumber *, NSString *> *by_pid = [NSMutableDictionary dictionary];

    for (size_t i = 0; i < count; i++) {
        NSNumber *key = socket_key(&entries[i]);
        NSString *path = _paths[key];

        if (path == nil) {
            path = entries[i].pid > 0 ? program_app(getProcessPath(entries[i].pid) ?: @"") : @"";
        }
        if (path.length > 0 && _icons[path] == nil) {
            _icons[path] = program_icon(path);
        }
        current[key] = path;
        by_pid[@(entries[i].pid)] = path;
    }
    _paths = current;
    *icons = [_icons copy];
    return by_pid;
}

/*
 * read — see connection_list.h.
 */
- (void)
read
{
    NSUInteger turn = _turn;

    if (_reading) {
        return;
    }
    _reading = YES;
    dispatch_async(_reader, ^{
        socket_entry *entries;
        size_t count;
        int error = socket_table_read(&entries, &count);
        NSDate *now = [NSDate date];
        NSDictionary<NSString *, NSImage *> *icons;
        NSDictionary<NSNumber *, NSString *> *paths = [self find_paths:entries count:count icons:&icons];

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_reading = NO;
            if (turn == self->_turn) {
                self->_problem = error == 0      ? nil
                               : error == EPROTO ? @"This version of macOS lists its connections in a way "
                                                    @SPARROW_APP_NAME " cannot read."
                               : [NSString stringWithFormat:@"The connections cannot be read: %s.", strerror(error)];
                if (error == 0) {
                    [self take:entries count:count paths:paths icons:icons now:now];
                }
                if (self->_changed != nil) {
                    self->_changed();
                }
            }
            free(entries);
        });
    });
}

/*
 * connection_for:path:icon:now: — where a socket belongs, made if it is the
 * first to go there.
 *
 * Inputs:
 *   entry — the socket
 *   path  — its program's app or file, or @""
 *   icon  — the program's icon, or nil
 *   now   — when it was read
 *
 * Output:
 *   the connection.
 */
- (connection *)
connection_for:(const socket_entry *)entry path:(NSString *)path icon:(NSImage *)icon now:(NSDate *)now
{
    NSString *where = [NSString stringWithFormat:@"%d|%s|%d", entry->protocol, entry->remote, entry->remote_port];
    connection_program *program = _programs[path];
    connection *found;

    if (program == nil) {
        program = _programs[path] = [[connection_program alloc] init_with_path:path];
        program.icon = icon;
    }
    found = program.connections[where];
    if (found == nil) {
        found = program.connections[where] = [[connection alloc] init];
        found.program = program;
        found.address = @(entry->remote);
        found.port = entry->remote_port;
        found.protocol = entry->protocol == IPPROTO_UDP ? @"UDP" : @"TCP";
        found.source = @(entry->local);
        found.first_seen = now;
        found.was_open_before = _sockets == nil;
    }
    return found;
}

/*
 * take:count:paths:icons:now: — see connection_list.h.  A socket's counts
 * only grow, so what it adds is the difference to the last reading.
 */
- (void)
take:(const socket_entry *)entries count:(size_t)count paths:(NSDictionary<NSNumber *, NSString *> *)paths
icons:(NSDictionary<NSString *, NSImage *> *)icons now:(NSDate *)now
{
    NSMutableDictionary<NSNumber *, seen_socket *> *current = [NSMutableDictionary dictionaryWithCapacity:count];
    BOOL begins = _sockets == nil;
    NSUInteger total = 0;

    for (connection_program *program in _programs.allValues) {
        for (connection *each in program.connections.allValues) {
            each.sockets = 0;
        }
    }
    for (size_t i = 0; i < count; i++) {
        const socket_entry *entry = &entries[i];
        NSNumber *key = socket_key(entry);
        seen_socket *socket = _sockets[key];
        BOOL is_new = socket == nil;
        connection *owner;

        if (is_new) {
            NSString *path = paths[@(entry->pid)] ?: @"";

            socket = [[seen_socket alloc] init];
            if (entry->open || !begins) {
                socket.connection = [self connection_for:entry path:path icon:icons[path] now:now];
            }
        }
        current[key] = socket;
        owner = socket.connection;
        if (owner == nil) {
            continue;
        }
        if (!begins && (is_new || entry->bytes_in > socket.bytes_in || entry->bytes_out > socket.bytes_out)) {
            owner.last_active = now;
        }
        owner.bytes_in += entry->bytes_in > socket.bytes_in ? entry->bytes_in - socket.bytes_in : 0;
        owner.bytes_out += entry->bytes_out > socket.bytes_out ? entry->bytes_out - socket.bytes_out : 0;
        owner.sent_unknown = owner.sent_unknown || entry->diverted;
        owner.sockets += entry->open ? 1 : 0;
        socket.bytes_in = entry->bytes_in;
        socket.bytes_out = entry->bytes_out;
    }
    _sockets = current;
    for (connection_program *program in _programs.allValues) {
        total += program.connections.count;
    }
    if (total > connections_max) {
        [self drop_closed];
    }
}

/*
 * drop_all — see connection_list.h.
 */
- (void)
drop_all
{
    _turn++;
    [_programs removeAllObjects];
    _sockets = nil;
    _problem = nil;
    dispatch_async(_reader, ^{
        [self->_paths removeAllObjects];
        [self->_icons removeAllObjects];
    });
}

/*
 * drop_closed — see connection_list.h.  A closed socket the kernel still
 * lists stays known, so that it is not taken for a new one.
 */
- (void)
drop_closed
{
    for (seen_socket *socket in _sockets.allValues) {
        if (socket.connection.sockets == 0) {
            socket.connection = nil;
        }
    }
    for (NSString *path in _programs.allKeys) {
        NSMutableDictionary<NSString *, connection *> *connections = _programs[path].connections;

        for (NSString *where in connections.allKeys) {
            if (connections[where].sockets == 0) {
                [connections removeObjectForKey:where];
            }
        }
        if (connections.count == 0) {
            [_programs removeObjectForKey:path];
        }
    }
}

/*
 * arrange:key:ascending: — see connection_list.h.
 */
- (NSArray<connection_program *> *)
arrange:(NSString *)search key:(NSString *)key ascending:(BOOL)ascending
{
    NSArray<NSString *> *words = [search componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray<connection_program *> *found = [NSMutableArray array];
    NSComparator order = ^NSComparisonResult(id a, id b) { return compare_rows(a, b, key, ascending); };

    for (connection_program *program in _programs.allValues) {
        NSMutableArray<connection *> *shown = [NSMutableArray array];

        for (connection *each in program.connections.allValues) {
            if ([each matches:words]) {
                [shown addObject:each];
            }
        }
        program.shown = [shown sortedArrayUsingComparator:order];
        if (shown.count > 0) {
            [found addObject:program];
        }
    }
    return [found sortedArrayUsingComparator:order];
}

/*
 * open_count — see connection_list.h.
 */
- (NSUInteger)
open_count
{
    NSUInteger sum = 0;

    for (connection_program *program in _programs.allValues) {
        sum += program.sockets;
    }
    return sum;
}

@end
