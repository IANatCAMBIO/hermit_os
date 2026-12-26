/*
 * loopback_server.h — a web server on this Mac alone, for the one page the
 * browser is sent to at the end of a sign-in.
 *
 * Browsers open connections they never use, so each is read by itself and
 * dropped after a few seconds; none keeps the one that matters waiting.
 */
#import <Foundation/Foundation.h>

/*
 * loopback_query — what a browser's request carries.
 *
 * Inputs:
 *   request — the request's text; its first line is "GET /path?a=b HTTP/1.1"
 *
 * Output: the values by name; empty if there are none.
 */
NSDictionary<NSString *, NSString *> *loopback_query(NSString *request);

@interface loopback_server : NSObject

/* The address to send the browser to: http://127.0.0.1:<port>. */
@property (nonatomic, readonly) NSString *address;

/*
 * init_with_answer: — a server that is listening.  It stops with stop.
 *
 * Inputs:
 *   answer — called for each request, on some background thread, with its
 *            values; returns the sentence to show in the browser
 *   error  — receives why there is none; may be NULL
 *
 * Output: the server, or nil.
 */
- (instancetype)init_with_answer:(NSString *(^)(NSDictionary<NSString *, NSString *> *values))answer
                           error:(NSError **)error;

/*
 * stop — listen no more.  May be called twice.
 */
- (void)stop;

@end
