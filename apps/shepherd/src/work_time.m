/*
 * work_time.m — how long something was worked on.
 */
#import "work_time.h"

/* A longer silence than this, in seconds, is a break. */
static const int64_t break_s = 5 * 60;

/* A stretch without a break. */
typedef struct {
    int64_t start;
    int64_t end;
} stretch;

@implementation work_time {
    NSMutableData *_stretches;      /* stretch[], in order, a break between each two */
}

/*
 * init — no moments yet.
 *
 * Output: the object.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _stretches = [NSMutableData data];
    }
    return self;
}

/*
 * count — how many stretches there are.
 *
 * Output: the number.
 */
- (NSUInteger)
count
{
    return _stretches.length / sizeof(stretch);
}

/*
 * add: — see work_time.h.
 */
- (void)
add:(int64_t)time
{
    stretch *all = _stretches.mutableBytes;
    NSUInteger count = [self count], i = count;

    /* The first that ends late enough to reach it; from the end, where nearly
     * every moment belongs. */
    while (i > 0 && all[i - 1].end + break_s >= time) {
        i--;
    }
    if (i == count || all[i].start - break_s > time) {
        stretch alone = { time, time };

        [_stretches replaceBytesInRange:NSMakeRange(i * sizeof(stretch), 0) withBytes:&alone length:sizeof(alone)];
        return;
    }
    all[i].start = MIN(all[i].start, time);
    all[i].end = MAX(all[i].end, time);
    if (i + 1 < count && all[i + 1].start - all[i].end <= break_s) {
        all[i].end = all[i + 1].end;
        [_stretches replaceBytesInRange:NSMakeRange((i + 1) * sizeof(stretch), sizeof(stretch)) withBytes:NULL
                                 length:0];
    }
}

/*
 * first — see work_time.h.
 */
- (int64_t)
first
{
    return [self count] > 0 ? ((const stretch *)_stretches.bytes)[0].start : 0;
}

/*
 * last — see work_time.h.
 */
- (int64_t)
last
{
    return [self count] > 0 ? ((const stretch *)_stretches.bytes)[[self count] - 1].end : 0;
}

/*
 * active — see work_time.h.
 */
- (int64_t)
active
{
    const stretch *all = _stretches.bytes;
    int64_t sum = 0;

    for (NSUInteger i = 0; i < [self count]; i++) {
        sum += all[i].end - all[i].start;
    }
    return sum;
}

@end

/*
 * time_text — see work_time.h.
 */
NSString *
time_text(int64_t seconds)
{
    int64_t minutes = seconds / 60, hours = minutes / 60, days = hours / 24;

    if (minutes <= 0) {
        return @"< 1 min";
    }
    if (hours == 0) {
        return [NSString stringWithFormat:@"%lld min", minutes];
    }
    if (days == 0) {
        return minutes % 60 == 0 ? [NSString stringWithFormat:@"%lld h", hours]
                                 : [NSString stringWithFormat:@"%lld h %lld min", hours, minutes % 60];
    }
    return hours % 24 == 0 ? [NSString stringWithFormat:@"%lld d", days]
                           : [NSString stringWithFormat:@"%lld d %lld h", days, hours % 24];
}
