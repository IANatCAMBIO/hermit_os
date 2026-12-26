/*
 * provider_health.m — how a mount fares with Google.
 */
#import "provider_health.h"

#import "provider_error.h"

#include "identity.h"

/*
 * provider_health_log — see provider_health.h.
 */
os_log_t
provider_health_log(void)
{
    static os_log_t log;
    static dispatch_once_t once;

    dispatch_once(&once, ^{ log = os_log_create(DRIVES_EXTENSION_ID, "mount"); });
    return log;
}

@implementation provider_health {
    provider_signal _signal;
    NSTimeInterval _spacing;
    NSMutableSet<NSNumber *> *_held;    /* the codes macOS may be holding items back for */
    NSDate *_told;                      /* when it was last told; nil if never           */
}

/*
 * init_with_signal:spacing: — see provider_health.h.
 */
- (instancetype)
init_with_signal:(provider_signal)signal spacing:(NSTimeInterval)spacing
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _signal = [signal copy];
    _spacing = spacing;
    _held = [NSMutableSet setWithObjects:@(NSFileProviderErrorNotAuthenticated),
                                         @(NSFileProviderErrorServerUnreachable), nil];
    return self;
}

/*
 * failed:ident:doing: — see provider_health.h.  A file that is gone and a
 * request macOS took back are everyday matters, and not logged.
 */
- (NSError *)
failed:(NSError *)error ident:(NSFileProviderItemIdentifier)ident doing:(NSString *)what
{
    NSError *answer = provider_error(error, ident);
    BOOL ours = [answer.domain isEqualToString:NSFileProviderErrorDomain];

    if (answer == nil || (ours && answer.code == NSFileProviderErrorNoSuchItem) ||
        (!ours && answer.code == NSUserCancelledError)) {
        return answer;
    }
    os_log_error(provider_health_log(), "%{public}@ failed for %{public}@: %{public}@ (%ld)", what, ident,
                 answer.localizedDescription, (long)answer.code);
    if (ours && (answer.code == NSFileProviderErrorNotAuthenticated ||
                 answer.code == NSFileProviderErrorServerUnreachable)) {
        @synchronized (self) {
            [_held addObject:@(answer.code)];
        }
    }
    return answer;
}

/*
 * worked — see provider_health.h.  What macOS could not be told is told
 * after a later success.
 */
- (void)
worked
{
    NSArray<NSNumber *> *codes;

    @synchronized (self) {
        if (_held.count == 0 || (_told != nil && -_told.timeIntervalSinceNow < _spacing)) {
            return;
        }
        codes = _held.allObjects;
        [_held removeAllObjects];
        _told = [NSDate date];
    }
    for (NSNumber *code in codes) {
        _signal((NSFileProviderErrorCode)code.integerValue, ^(NSError *error) {
            if (error != nil) {
                os_log_error(provider_health_log(), "macOS could not be told that trouble %ld is over: %{public}@",
                             (long)code.integerValue, error.localizedDescription);
                @synchronized (self) {
                    [self->_held addObject:code];
                }
            } else {
                os_log(provider_health_log(), "asked macOS to try again what trouble %ld held back",
                       (long)code.integerValue);
            }
        });
    }
}

@end
