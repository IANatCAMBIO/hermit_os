/*
 * usage_monitor.m — counts the tokens used each day now and then.
 */
#import "usage_monitor.h"

#import "app_prefs.h"

#include "look.h"

@implementation usage_monitor {
    void (^_read)(NSArray<usage_day *> *days);
    NSTimer *_timer;
    dispatch_queue_t _counter;      /* serial: _tokens is on it */
    day_tokens *_tokens;
    BOOL _counting;
}

/*
 * init_with_read: — see usage_monitor.h.
 */
- (instancetype)
init_with_read:(void (^)(NSArray<usage_day *> *days))read
{
    self = [super init];
    if (self == nil) {
        return nil;
    }

    __weak usage_monitor *weak_self = self;

    _read = [read copy];
    _tokens = [[day_tokens alloc] init_with_path:app_prefs_data_path(@"usage.json")];
    _counter = dispatch_queue_create("io.camb.hermit.shepherd.tokens",
                                     dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                             QOS_CLASS_UTILITY, 0));
    _timer = [NSTimer timerWithTimeInterval:look_tokens_s repeats:YES block:^(NSTimer *timer) {
        [weak_self count];
    }];
    _timer.tolerance = look_tokens_s / 5;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self count];
    return self;
}

/*
 * dealloc — stop counting.
 */
- (void)
dealloc
{
    [_timer invalidate];
}

/*
 * count — count the tokens and hand them on, unless that is being done.
 */
- (void)
count
{
    if (_counting) {
        return;
    }
    _counting = YES;
    dispatch_async(_counter, ^{
        NSArray<usage_day *> *days = [self->_tokens read_on:NSDate.date];

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_counting = NO;
            self->_read(days);
        });
    });
}

@end
