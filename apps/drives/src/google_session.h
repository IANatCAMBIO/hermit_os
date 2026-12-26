/*
 * google_session.h — access tokens for Google Drive, from the stored sign-in
 * (credentials.h).  The app and the extension each have one session.
 */
#import <Foundation/Foundation.h>

/* What goes wrong with the sign-in itself. */
extern NSErrorDomain const google_error_domain;
typedef NS_ERROR_ENUM(google_error_domain, google_error) {
    google_error_signed_out = 1,    /* never signed in, or Google ended the sign-in */
    google_error_refused,           /* Google said no; the description says why     */
};

/*
 * google_error_make — an error of that domain.
 *
 * Inputs:
 *   code — which
 *   why  — a sentence for the user
 *
 * Output: the error.
 */
NSError *google_error_make(google_error code, NSString *why);

/*
 * google_form_body — values as an HTML form sends them.
 *
 * Inputs:
 *   values — the fields
 *
 * Output: the body, its fields in alphabetical order.
 */
NSData *google_form_body(NSDictionary<NSString *, NSString *> *values);

/*
 * google_request_tokens — ask Google's token endpoint.
 *
 * Inputs:
 *   values — the form
 *   done   — called on any thread with the answer, or with an error
 */
void google_request_tokens(NSDictionary<NSString *, NSString *> *values,
                           void (^done)(NSDictionary *answer, NSError *error));

typedef void (^google_token_handler)(NSString *token, NSError *error);

@interface google_session : NSObject

/* The program's session. */
@property (class, nonatomic, readonly) google_session *shared;

/* Whether there is a stored sign-in; reads the keychain. */
@property (nonatomic, readonly) BOOL signed_in;

/* Whether there is a client to sign in with; reads the keychain too. */
@property (nonatomic, readonly) BOOL has_client;

/*
 * token: — an access token that is good for at least another minute.
 * Several callers at once share one request to Google.
 *
 * Inputs:
 *   done — called on any thread, with the token or an error
 */
- (void)token:(google_token_handler)done;

@end
