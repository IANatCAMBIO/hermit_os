/*
 * google_sign_in.h — signing in to Google in the browser (OAuth 2 for
 * desktop apps: a code sent back to a loopback address, tied to this sign-in
 * with PKCE and a state).  Main thread only.
 */
#import <Foundation/Foundation.h>

@interface google_sign_in : NSObject

/*
 * start:done: — open Google's page in the browser, and store the sign-in
 * when the user has agreed.  Given up after five minutes.
 *
 * Inputs:
 *   open — called with the page's address, to open it
 *   done — called once on the main thread: nil when signed in, else why not
 */
- (void)start:(void (^)(NSURL *page))open done:(void (^)(NSError *error))done;

/*
 * cancel — give up a sign-in under way; its done is called with
 * NSUserCancelledError.
 */
- (void)cancel;

@end

/*
 * google_sign_in_page — the address of Google's page.
 *
 * Inputs:
 *   client_id — the OAuth client
 *   back      — the address the browser comes back to
 *   state     — comes back with it unchanged
 *   verifier  — the secret whose digest is sent along
 *
 * Output: the address.
 */
NSURL *google_sign_in_page(NSString *client_id, NSString *back, NSString *state, NSString *verifier);
