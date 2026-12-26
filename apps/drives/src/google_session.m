/*
 * google_session.m — access tokens for Google Drive.
 */
#import "google_session.h"

#import "credentials.h"

NSErrorDomain const google_error_domain = @"google_error";

static NSString *const token_endpoint = @"https://oauth2.googleapis.com/token";
static const NSTimeInterval token_margin = 60;      /* a token this close to its end is renewed */
static const NSTimeInterval token_life = 3600;      /* if Google does not say                   */

/*
 * google_error_make — see google_session.h.
 */
NSError *
google_error_make(google_error code, NSString *why)
{
    return [NSError errorWithDomain:google_error_domain code:code userInfo:@{ NSLocalizedDescriptionKey : why }];
}

/*
 * google_form_body — see google_session.h.
 */
NSData *
google_form_body(NSDictionary<NSString *, NSString *> *values)
{
    NSMutableCharacterSet *plain = [NSMutableCharacterSet characterSetWithCharactersInString:@"-._~"];
    NSMutableArray<NSString *> *fields = [NSMutableArray array];

    [plain addCharactersInRange:NSMakeRange('0', 10)];
    [plain addCharactersInRange:NSMakeRange('A', 26)];
    [plain addCharactersInRange:NSMakeRange('a', 26)];
    for (NSString *name in [values.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [fields addObject:[NSString stringWithFormat:@"%@=%@", name,
                              [values[name] stringByAddingPercentEncodingWithAllowedCharacters:plain]]];
    }
    return [[fields componentsJoinedByString:@"&"] dataUsingEncoding:NSUTF8StringEncoding];
}

/*
 * google_request_tokens — see google_session.h.
 */
void
google_request_tokens(NSDictionary<NSString *, NSString *> *values, void (^done)(NSDictionary *answer, NSError *error))
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:token_endpoint]];

    request.HTTPMethod = @"POST";
    request.HTTPBody = google_form_body(values);
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response,
                                                                                 NSError *error) {
        NSDictionary *answer = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSInteger status = ((NSHTTPURLResponse *)response).statusCode;

        if (error != nil) {
            done(nil, error);
        } else if (status == 200 && [answer isKindOfClass:NSDictionary.class] &&
                   [answer[@"access_token"] isKindOfClass:NSString.class]) {
            done(answer, nil);
        } else if ([answer isKindOfClass:NSDictionary.class] && [answer[@"error"] isEqual:@"invalid_grant"]) {
            done(nil, google_error_make(google_error_signed_out, @"Google ended this sign-in. Sign in again."));
        } else {
            NSString *why = [answer isKindOfClass:NSDictionary.class] ? answer[@"error_description"] ?: answer[@"error"]
                                                                      : nil;

            done(nil, google_error_make(google_error_refused, [NSString stringWithFormat:@"Google answered %ld: %@",
                                                                   (long)status, why ?: @"no reason given"]));
        }
    }] resume];
}

@implementation google_session {
    dispatch_queue_t _queue;        /* serial: a renewal holds it, so others wait for that one */
    NSString *_token;               /* on _queue, as are the two below */
    NSString *_token_from;          /* the refresh token it came from  */
    NSDate *_token_ends;
}

/*
 * shared — see google_session.h.
 */
+ (google_session *)
shared
{
    static google_session *session;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        session = [[google_session alloc] init];
    });
    return session;
}

/*
 * init — a session with no token yet.
 *
 * Output: the session.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _queue = dispatch_queue_create("io.camb.hermit.drives.session", DISPATCH_QUEUE_SERIAL);
    return self;
}

/*
 * signed_in — see google_session.h.
 */
- (BOOL)
signed_in
{
    return [credentials load].refresh_token != nil;
}

/*
 * has_client — see google_session.h.
 */
- (BOOL)
has_client
{
    return [credentials load].has_client;
}

/*
 * token: — see google_session.h.  The keychain is read each time, so the
 * extension stops the moment the user signs out in the app.
 */
- (void)
token:(google_token_handler)done
{
    dispatch_async(_queue, ^{
        credentials *stored = [credentials load];
        dispatch_semaphore_t answered = dispatch_semaphore_create(0);
        __block NSDictionary *answer;
        __block NSError *error;

        if (stored.refresh_token == nil || !stored.has_client) {
            done(nil, google_error_make(google_error_signed_out, @"You are not signed in to Google."));
            return;
        }
        if (self->_token != nil && [self->_token_from isEqualToString:stored.refresh_token] &&
            self->_token_ends.timeIntervalSinceNow > token_margin) {
            done(self->_token, nil);
            return;
        }
        google_request_tokens(@{
            @"client_id" : stored.client_id,
            @"client_secret" : stored.client_secret,
            @"refresh_token" : stored.refresh_token,
            @"grant_type" : @"refresh_token",
        }, ^(NSDictionary *tokens, NSError *failure) {
            answer = tokens;
            error = failure;
            dispatch_semaphore_signal(answered);
        });
        dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
        self->_token = answer[@"access_token"];
        self->_token_from = stored.refresh_token;
        self->_token_ends = [NSDate dateWithTimeIntervalSinceNow:[answer[@"expires_in"] doubleValue] ?: token_life];
        done(self->_token, error);
    });
}

@end
