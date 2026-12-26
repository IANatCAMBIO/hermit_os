/*
 * credentials.h — the Google client and the sign-in, kept in one item of the
 * login keychain.
 *
 * The app writes the item, and its access list names the app and the
 * extension, so both read it without a password prompt.  That needs no
 * keychain access group, which macOS grants only to a program with a
 * provisioning profile.  macOS knows the two by their code signature: with
 * a certificate the access outlives a rebuild.
 *
 * Nothing else is stored: each program asks Google for its own access
 * tokens (google_session.h), so only the app ever writes.
 */
#import <Foundation/Foundation.h>

@interface credentials : NSObject

/* The OAuth client from the Google Cloud console; nil until entered. */
@property (nonatomic, copy) NSString *client_id;
@property (nonatomic, copy) NSString *client_secret;

/* What a sign-in gave; nil when signed out. */
@property (nonatomic, copy) NSString *refresh_token;

/* Whether there is a client to sign in with. */
@property (nonatomic, readonly) BOOL has_client;

/*
 * load — read the item.
 *
 * Output: what it holds; empty if there is none or it cannot be read.
 */
+ (credentials *)load;

/*
 * save: — replace the item with this.  The app alone may call it.
 *
 * Inputs:
 *   error — receives why it failed; may be NULL
 *
 * Output: NO if it failed.
 */
- (BOOL)save:(NSError **)error;

/*
 * read_client_file: — take the client from the JSON file that the Google
 * Cloud console offers for download.
 *
 * Inputs:
 *   data — the file
 *
 * Output: NO, with nothing changed, if it is not that of a desktop client.
 */
- (BOOL)read_client_file:(NSData *)data;

@end
