/*
 * connection_list.h — the programs that are connected to other machines and
 * where to, from the kernel's table of sockets (socket_table.h).  It reads
 * only when told to and keeps nothing on the disk.  Main thread only.
 */
#import <Cocoa/Cocoa.h>

#include "socket_table.h"

typedef NS_ENUM(NSInteger, connection_state) {
    connection_active,      /* bytes moved a moment ago     */
    connection_idle,        /* open, but quiet              */
    connection_closed,      /* listed until the list is dropped or cleared */
};

/* The columns' identifiers, which are also the keys the rows are sorted by. */
extern NSString *const connection_column_name;
extern NSString *const connection_column_state;
extern NSString *const connection_column_sockets;
extern NSString *const connection_column_received;
extern NSString *const connection_column_sent;
extern NSString *const connection_column_last;

/* What a program's row and a connection's have in common. */
@protocol connection_row <NSObject>
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) connection_state state;
@property (nonatomic, readonly) NSUInteger sockets;         /* open now                               */
@property (nonatomic, readonly) uint64_t bytes_in;          /* since each socket was made             */
@property (nonatomic, readonly) uint64_t bytes_out;
@property (nonatomic, readonly) BOOL sent_unknown;          /* a proxy hides some of what was sent    */
@property (nonatomic, readonly) NSDate *last_active;        /* nil: quiet since the list was begun    */
@end

@class connection_program;

/* A program's connections to one port of one address, however many sockets
 * they are. */
@interface connection : NSObject <connection_row>
@property (nonatomic, readonly, weak) connection_program *program;
@property (nonatomic, readonly, copy) NSString *address;
@property (nonatomic, readonly) uint16_t port;
@property (nonatomic, readonly) NSString *protocol;         /* "TCP" or "UDP"                         */
@property (nonatomic, readonly, copy) NSString *source;     /* this Mac's address for it              */
@property (nonatomic, readonly) NSDate *first_seen;
@property (nonatomic, readonly) BOOL was_open_before;       /* it was there when the list was begun   */

/* What the inspector has found out, kept with the connection. */
@property (nonatomic, copy) NSString *host;                 /* the address's name; @"" for none       */
@property (nonatomic, copy) NSDictionary *location;         /* ip_location.h                          */
@property (nonatomic, copy) NSString *summary;              /* connection_summary.h                   */
@end

@interface connection_program : NSObject <connection_row>
@property (nonatomic, readonly, copy) NSString *path;       /* the app or the file; @"" when unknown  */
@property (nonatomic, readonly) NSImage *icon;
@property (nonatomic, readonly) NSArray<connection *> *shown;   /* those the last arrange… left, in order */
@end

@interface connection_list : NSObject

/* Why nothing can be read, for the user; nil while all is well. */
@property (nonatomic, readonly, copy) NSString *problem;

/* Called after each reading. */
@property (nonatomic, copy) void (^changed)(void);

/*
 * read — read the table once, in the background; `changed` follows.  Nothing
 * happens while a reading is under way.
 */
- (void)read;

/*
 * drop_all — forget every connection.  A reading under way is ignored, and
 * the next begins the list anew.
 */
- (void)drop_all;

/*
 * drop_closed — forget the closed ones.
 */
- (void)drop_closed;

/*
 * arrange:key:ascending: — what to show, in what order.
 *
 * Inputs:
 *   search    — only connections with each of these words in the program, the
 *               address, its name, the port or the protocol
 *   key       — the column to sort by
 *   ascending — which way
 *
 * Output:
 *   the programs with a connection to show, each with those in `shown`.
 */
- (NSArray<connection_program *> *)arrange:(NSString *)search key:(NSString *)key ascending:(BOOL)ascending;

/*
 * open_count — how many connections are open.
 *
 * Output:
 *   the number of sockets.
 */
- (NSUInteger)open_count;

/*
 * take:count:paths:icons:now: — bring the list up to a reading.  For read,
 * and for tests.
 *
 * Inputs:
 *   entries — the sockets
 *   count   — how many
 *   paths   — each process's app or file, by its number
 *   icons   — their icons, by path
 *   now     — when they were read
 */
- (void)take:(const socket_entry *)entries count:(size_t)count paths:(NSDictionary<NSNumber *, NSString *> *)paths
       icons:(NSDictionary<NSString *, NSImage *> *)icons now:(NSDate *)now;

@end

/*
 * connection_cell — what a row shows in a column.
 *
 * Inputs:
 *   row    — a program or a connection
 *   column — connection_column_…
 *
 * Output:
 *   the text.
 */
NSString *connection_cell(id<connection_row> row, NSString *column);
