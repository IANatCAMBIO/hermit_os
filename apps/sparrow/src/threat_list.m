/*
 * threat_list.m — see threat_list.h.
 */
#import "threat_list.h"

#import "shared_ui.h"

#include "identity.h"
#include "ip_text.h"

#include <arpa/inet.h>

NSNotificationName const threat_list_changed = @"threat_list_changed";

/* "IPQS Abusive IP List", on AlienVault's Open Threat Exchange. */
static NSString *const source = @"https://otx.alienvault.com/api/v1/pulses/5e9a3c5860fa419779a2045e";

static NSString *const enabled_key = @"threat_list";

/* The keys of the copy that is kept, a property list. */
static NSString *const name_key      = @"name";
static NSString *const fetched_key   = @"fetched";
static NSString *const addresses_key = @"addresses";

static const NSTimeInterval max_age       = 24 * 3600;
static const NSTimeInterval check_every   = 3600;
static const NSTimeInterval check_leeway  = 600;    /* lets macOS wake up for several timers at once */
static const int64_t first_wait           = 30;     /* seconds: at the start macOS may put a new extension in
                                                       place, and a connection the old one held is lost */
static const NSTimeInterval fetch_timeout = 600;    /* the firewall holds it until the user has answered */

/*
 * text_in — a text in what was downloaded, which can hold anything.
 *
 * Inputs:
 *   dictionary — the dictionary
 *   key        — the key
 *
 * Output:
 *   the text; nil when there is none.
 */
static NSString *
text_in(NSDictionary *dictionary, NSString *key)
{
    id value = dictionary[key];

    return [value isKindOfClass:NSString.class] ? value : nil;
}

/*
 * threat_list_file — see threat_list.h.
 */
NSString *
threat_list_file(void)
{
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;

    return [caches stringByAppendingPathComponent:@SPARROW_BUNDLE_ID "/threat_list.plist"];
}

/*
 * threat_list_parse — see threat_list.h.
 */
NSSet<NSString *> *
threat_list_parse(NSData *json, NSDate *now, NSString **name)
{
    NSDictionary *pulse = [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL];
    NSMutableSet<NSString *> *addresses = [NSMutableSet set];
    NSDateFormatter *format = [[NSDateFormatter alloc] init];
    NSArray *indicators;
    NSString *now_text;

    if (![pulse isKindOfClass:NSDictionary.class] || ![pulse[@"indicators"] isKindOfClass:NSArray.class]) {
        return nil;
    }
    indicators = pulse[@"indicators"];
    format.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    format.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    format.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss";
    now_text = [format stringFromDate:now];             /* such dates sort as text */
    for (NSDictionary *indicator in indicators) {
        NSString *expiry;
        NSString *address;
        id active;
        char normal[INET6_ADDRSTRLEN];

        if (![indicator isKindOfClass:NSDictionary.class]) {
            continue;
        }
        expiry = text_in(indicator, @"expiration");
        address = text_in(indicator, @"indicator");
        active = indicator[@"is_active"];
        if (([active isKindOfClass:NSNumber.class] && ![active boolValue]) ||
            (expiry.length > 0 && [expiry compare:now_text] == NSOrderedAscending)) {
            continue;
        }
        if (address != nil && ip_normalize(address.UTF8String, normal, sizeof(normal))) {
            [addresses addObject:@(normal)];
        }
    }
    *name = text_in(pulse, @"name") ?: @"Threat list";
    return addresses.count > 0 ? addresses : nil;
}

@implementation threat_list {
    NSString *_path;
    NSSet<NSString *> *_addresses;
    NSDate *_fetched;
    NSString *_failure;             /* of the last download; nil when it went well */
    BOOL _downloading;
    NSTimer *_timer;
}

/*
 * init_with_file: — see threat_list.h.
 */
- (instancetype)
init_with_file:(NSString *)path
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _path = [path copy];
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ enabled_key : @YES }];
    _enabled = [NSUserDefaults.standardUserDefaults boolForKey:enabled_key];
    return self;
}

/*
 * tell_changed — tell Settings and the question on screen.
 */
- (void)
tell_changed
{
    [NSNotificationCenter.defaultCenter postNotificationName:threat_list_changed object:self];
}

/*
 * use:named:from: — take a list into use.
 *
 * Inputs:
 *   addresses — its addresses
 *   name      — its name
 *   fetched   — when it was downloaded
 */
- (void)
use:(NSSet<NSString *> *)addresses named:(NSString *)name from:(NSDate *)fetched
{
    _addresses = addresses;
    _name = [name copy];
    _fetched = fetched;
}

/*
 * setEnabled: — keep the setting; the list is let go of or brought back.
 *
 * Inputs:
 *   enabled — whether to use it
 */
- (void)
setEnabled:(BOOL)enabled
{
    _enabled = enabled;
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:enabled_key];
    [self start];
}

/*
 * start — see threat_list.h.
 */
- (void)
start
{
    NSString *path = _path;

    [_timer invalidate];
    _timer = nil;
    _failure = nil;
    if (!_enabled) {
        [self use:nil named:nil from:nil];
        [self tell_changed];
        return;
    }
    _timer = [NSTimer scheduledTimerWithTimeInterval:check_every target:self selector:@selector(download_if_old)
                                            userInfo:nil repeats:YES];
    _timer.tolerance = check_leeway;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSDictionary *copy = [NSDictionary dictionaryWithContentsOfFile:path];
        NSArray<NSString *> *kept = copy[addresses_key];
        NSSet<NSString *> *addresses = [kept isKindOfClass:NSArray.class] ? [NSSet setWithArray:kept] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_enabled) {
                return;
            }
            if (addresses.count > 0 && self->_addresses == nil && [copy[fetched_key] isKindOfClass:NSDate.class]) {
                [self use:addresses named:text_in(copy, name_key) from:copy[fetched_key]];
            }
            [self tell_changed];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, first_wait * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                [self download_if_old];
            });
        });
    });
}

/*
 * download_if_old — download the list if there is none or it is a day old.
 */
- (void)
download_if_old
{
    if (_enabled && (_fetched == nil || -_fetched.timeIntervalSinceNow > max_age)) {
        [self download];
    }
}

/*
 * download — see threat_list.h.
 */
- (void)
download
{
    NSURLSession *session;
    NSString *path = _path;

    if (_downloading) {
        return;
    }
    _downloading = YES;
    [self tell_changed];
    session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:source]
                                                   cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                               timeoutInterval:fetch_timeout]
                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode
                                                                            : 0;
        NSDate *now = [NSDate date];
        NSString *name = nil;
        NSSet<NSString *> *addresses = status == 200 && data != nil ? threat_list_parse(data, now, &name) : nil;
        NSString *failure = error != nil     ? error.localizedDescription
                          : status != 200    ? [NSString stringWithFormat:@"The server answered with status %ld.",
                                                                          (long)status]
                          : addresses == nil ? @"The answer was not a list of addresses."
                                             : nil;

        if (addresses != nil) {
            NSDictionary *copy = @{ name_key : name, fetched_key : now, addresses_key : addresses.allObjects };

            [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                                    withIntermediateDirectories:YES attributes:nil error:NULL];
            [copy writeToURL:[NSURL fileURLWithPath:path] error:NULL];     /* without it, it is downloaded again */
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_downloading = NO;
            self->_failure = failure;
            if (addresses != nil && self->_enabled) {
                [self use:addresses named:name from:now];
            }
            [self tell_changed];
        });
    }] resume];
    [session finishTasksAndInvalidate];
}

/*
 * contains: — see threat_list.h.
 */
- (BOOL)
contains:(NSString *)address
{
    char normal[INET6_ADDRSTRLEN];

    return address != nil && ip_normalize(address.UTF8String, normal, sizeof(normal)) &&
           [_addresses containsObject:@(normal)];
}

/*
 * status_text — see threat_list.h.
 */
- (NSString *)
status_text
{
    NSString *text;

    if (_downloading) {
        return @"Downloading…";
    }
    text = _addresses == nil ? @"No list yet."
                             : [NSString stringWithFormat:@"%@: %@ addresses, downloaded %@.", _name,
                                [NSNumberFormatter localizedStringFromNumber:@(_addresses.count)
                                                                 numberStyle:NSNumberFormatterDecimalStyle],
                                shared_ui_format_date((int64_t)_fetched.timeIntervalSince1970, shared_ui_date_list)];
    return _failure == nil ? text : [text stringByAppendingFormat:@" The last download failed: %@", _failure];
}

@end
