/*
 * ip_location.m — see ip_location.h.
 */
#import "ip_location.h"

#include "ip_text.h"

static NSString *const query_format =
    @"http://ip-api.com/json/%@?fields=status,message,country,regionName,city,lat,lon,isp,org,as";

static const NSTimeInterval query_timeout = 8;

/*
 * ip_location_find — see ip_location.h.
 */
void
ip_location_find(NSString *address, void (^done)(NSDictionary *, NSString *))
{
    NSURLSession *session;

    if (!ip_is_public(address.UTF8String)) {
        done(nil, @"This address is on a private network, so it has no location.");
        return;
    }
    session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:
                                                                   [NSString stringWithFormat:query_format, address]]
                                                   cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                               timeoutInterval:query_timeout]
                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSDictionary *answer = data == nil ? nil : [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        BOOL found = [answer isKindOfClass:NSDictionary.class] && [answer[@"status"] isEqual:@"success"] &&
                     [answer[@"lat"] isKindOfClass:NSNumber.class] && [answer[@"lon"] isKindOfClass:NSNumber.class];
        NSString *problem = found ? nil
                          : error != nil ? error.localizedDescription
                          : ((NSHTTPURLResponse *)response).statusCode == 429
                                ? @"ip-api.com has had too many questions. Try again in a minute."
                                : @"ip-api.com does not know where this address is.";

        dispatch_async(dispatch_get_main_queue(), ^{ done(found ? answer : nil, problem); });
    }] resume];
    [session finishTasksAndInvalidate];
}

/*
 * join_parts — the texts under some keys, each once, those that are there.
 *
 * Inputs:
 *   location  — the answer
 *   keys      — the keys
 *   separator — what goes between them
 *
 * Output:
 *   the text.
 */
static NSString *
join_parts(NSDictionary *location, NSArray<NSString *> *keys, NSString *separator)
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];

    for (NSString *key in keys) {
        NSString *part = location[key];

        if ([part isKindOfClass:NSString.class] && part.length > 0 && ![parts containsObject:part]) {
            [parts addObject:part];
        }
    }
    return [parts componentsJoinedByString:separator];
}

/*
 * ip_location_place, ip_location_owner — see ip_location.h.
 */
NSString *
ip_location_place(NSDictionary *location)
{
    return join_parts(location, @[ @"city", @"regionName", @"country" ], @", ");
}

NSString *
ip_location_owner(NSDictionary *location)
{
    return join_parts(location, @[ @"isp", @"org", @"as" ], @" · ");
}
