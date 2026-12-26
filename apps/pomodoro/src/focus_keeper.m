/*
 * focus_keeper.m — see focus_keeper.h.
 */
#import "focus_keeper.h"

@interface focus_keeper ()
@property (atomic) BOOL wanted;     /* set on the main thread, read on the queue */
@end

@implementation focus_keeper {
    dispatch_queue_t _queue;        /* serial: Control Center takes one hand at a time */
    focus_switch_block _flip;
    /* On the queue only. */
    BOOL _held;                     /* it is on, for all this knows */
    BOOL _ours;                     /* ... and because of us        */
}

/* init_with_switch: — see focus_keeper.h. */
- (instancetype)
init_with_switch:(focus_switch_block)flip
{
    self = [super init];
    if (self != nil) {
        _flip = [flip copy];
        _queue = dispatch_queue_create("io.camb.hermit.pomodoro.focus", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

/* set_wanted: — see focus_keeper.h. */
- (void)
set_wanted:(BOOL)wanted
{
    if (self.wanted == wanted) {
        return;
    }
    self.wanted = wanted;
    dispatch_async(_queue, ^{
        [self settle];
    });
}

/* release_and_wait — see focus_keeper.h. */
- (void)
release_and_wait
{
    self.wanted = NO;
    dispatch_sync(_queue, ^{
        [self settle];
    });
}

/*
 * settle — make it as it is wanted now.  On the queue.  After a failure it
 * counts as off, so that it is not tried over and over.
 */
- (void)
settle
{
    BOOL wanted = self.wanted, changed = NO;

    if (wanted == _held) {
        return;
    }

    NSString *problem = wanted || _ours ? _flip(wanted, &changed) : nil;

    _held = wanted && problem == nil;
    _ours = _held && changed;
    if (problem != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.on_problem != nil) {
                self.on_problem(problem);
            }
        });
    }
}

@end
