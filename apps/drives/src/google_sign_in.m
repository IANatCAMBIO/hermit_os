/*
 * google_sign_in.m — signing in to Google in the browser.
 */
#import "google_sign_in.h"

#import <CommonCrypto/CommonDigest.h>

#import "credentials.h"
#import "google_session.h"
#import "loopback_server.h"

static NSString *const sign_in_endpoint = @"https://accounts.google.com/o/oauth2/v2/auth";
static NSString *const drive_scope = @"https://www.googleapis.com/auth/drive";
static const NSTimeInterval patience = 5 * 60;
enum { secret_length = 32 };

/*
 * url_base64 — bytes in the base 64 that addresses take.
 *
 * Inputs:
 *   data — the bytes
 *
 * Output: the text, without padding.
 */
static NSString *
url_base64(NSData *data)
{
    NSString *text = [data base64EncodedStringWithOptions:0];

    text = [text stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    text = [text stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return [text stringByReplacingOccurrencesOfString:@"=" withString:@""];
}

/*
 * random_word — a secret nobody can guess.
 *
 * Output: the word.
 */
static NSString *
random_word(void)
{
    uint8_t bytes[secret_length];

    arc4random_buf(bytes, sizeof(bytes));
    return url_base64([NSData dataWithBytes:bytes length:sizeof(bytes)]);
}

/*
 * google_sign_in_page — see google_sign_in.h.
 */
NSURL *
google_sign_in_page(NSString *client_id, NSString *back, NSString *state, NSString *verifier)
{
    NSData *secret = [verifier dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *digest = [NSMutableData dataWithLength:CC_SHA256_DIGEST_LENGTH];
    NSURLComponents *page = [NSURLComponents componentsWithString:sign_in_endpoint];

    CC_SHA256(secret.bytes, (CC_LONG)secret.length, digest.mutableBytes);
    page.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client_id" value:client_id],
        [NSURLQueryItem queryItemWithName:@"redirect_uri" value:back],
        [NSURLQueryItem queryItemWithName:@"response_type" value:@"code"],
        [NSURLQueryItem queryItemWithName:@"scope" value:drive_scope],
        [NSURLQueryItem queryItemWithName:@"state" value:state],
        [NSURLQueryItem queryItemWithName:@"code_challenge" value:url_base64(digest)],
        [NSURLQueryItem queryItemWithName:@"code_challenge_method" value:@"S256"],
        /* Google gives a refresh token only for these two. */
        [NSURLQueryItem queryItemWithName:@"access_type" value:@"offline"],
        [NSURLQueryItem queryItemWithName:@"prompt" value:@"consent"],
    ];
    return page.URL;
}

@implementation google_sign_in {
    loopback_server *_server;
    void (^_done)(NSError *error);      /* nil when no sign-in is under way */
    NSUInteger _attempt;                /* counts them                      */
}

/*
 * start:done: — see google_sign_in.h.
 */
- (void)
start:(void (^)(NSURL *page))open done:(void (^)(NSError *error))done
{
    credentials *stored = [credentials load];
    NSString *state = random_word(), *verifier = random_word();
    NSError *error = nil;
    __weak google_sign_in *weak_self = self;
    NSUInteger attempt;

    [self cancel];
    attempt = ++_attempt;
    if (!stored.has_client) {
        done(google_error_make(google_error_refused, @"Enter your Google client in Settings first."));
        return;
    }
    _server = [[loopback_server alloc] init_with_answer:^NSString *(NSDictionary<NSString *, NSString *> *values) {
        if (![values[@"state"] isEqualToString:state]) {
            return @"This is not the page of a sign-in.";       /* a favicon, a stray visitor */
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weak_self came_back:values verifier:verifier attempt:attempt];
        });
        return values[@"code"] != nil ? @"You can close this page and go back to Drives."
                                      : @"Google did not sign you in. Go back to Drives to try again.";
    } error:&error];
    if (_server == nil) {
        done(error);
        return;
    }
    _done = [done copy];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(patience * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weak_self finish:google_error_make(google_error_refused, @"The sign-in took too long.") attempt:attempt];
    });
    open(google_sign_in_page(stored.client_id, _server.address, state, verifier));
}

/*
 * cancel — see google_sign_in.h.
 */
- (void)
cancel
{
    [self finish:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]
         attempt:_attempt];
}

/*
 * finish:attempt: — the end of a sign-in, unless it has ended already.
 *
 * Inputs:
 *   error   — why it failed; nil if it did not
 *   attempt — which
 */
- (void)
finish:(NSError *)error attempt:(NSUInteger)attempt
{
    void (^done)(NSError *) = _done;

    if (done == nil || attempt != _attempt) {
        return;
    }
    _done = nil;
    [_server stop];
    _server = nil;
    done(error);
}

/*
 * came_back:verifier:attempt: — the browser is back: exchange its code for a
 * sign-in and store that.
 *
 * Inputs:
 *   values   — what it brought
 *   verifier — this sign-in's secret
 *   attempt  — which sign-in
 */
- (void)
came_back:(NSDictionary<NSString *, NSString *> *)values verifier:(NSString *)verifier attempt:(NSUInteger)attempt
{
    credentials *stored = [credentials load];
    NSString *back = _server.address;

    if (_done == nil || attempt != _attempt) {
        return;
    }
    if (values[@"code"] == nil || !stored.has_client) {
        [self finish:google_error_make(google_error_refused, [@"Google did not sign you in: "
                         stringByAppendingString:values[@"error"] ?: @"no reason given"]) attempt:attempt];
        return;
    }
    google_request_tokens(@{
        @"code" : values[@"code"],
        @"client_id" : stored.client_id,
        @"client_secret" : stored.client_secret,
        @"redirect_uri" : back,
        @"grant_type" : @"authorization_code",
        @"code_verifier" : verifier,
    }, ^(NSDictionary *answer, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *problem = error;

            if (self->_done == nil || attempt != self->_attempt) {
                return;
            }
            if (problem == nil && answer[@"refresh_token"] == nil) {
                problem = google_error_make(google_error_refused, @"Google gave no lasting sign-in.");
            }
            if (problem == nil) {
                stored.refresh_token = answer[@"refresh_token"];
                [stored save:&problem];
            }
            [self finish:problem attempt:attempt];
        });
    });
}

@end
