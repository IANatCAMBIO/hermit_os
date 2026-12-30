/*
 * helper_client.h — talking to the helper (helper.c has what is said).
 * Waits for nothing: an idle connection costs no work at all.
 */
#import <Foundation/Foundation.h>

@interface helper_client : NSObject

/* Called on the main thread when the connection is made or lost. */
@property (nonatomic, copy) void (^connection_changed)(BOOL connected);

/* Called on the main thread with what the helper says: the first word, and
 * the rest — of the line, or for "snapshot" and "history" every record. */
@property (nonatomic, copy) void (^heard)(NSString *topic, NSString *text);

/*
 * init_with_socket: — a client, not yet connected.
 *
 * Inputs:
 *   path — the helper's socket
 *
 * Output: the client.
 */
- (instancetype)init_with_socket:(NSString *)path;

/*
 * connect — connect if there is no connection.  Tries once; a helper that
 * goes away is tried again a few times by itself, as launchd restarts it.
 */
- (void)connect;

/*
 * send: — ask the helper something.  Lost when there is no connection.
 *
 * Inputs:
 *   line — the line, without its end
 */
- (void)send:(NSString *)line;

@end
