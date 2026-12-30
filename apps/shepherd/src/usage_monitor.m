/*
 * usage_monitor.m — counts the tokens used each day when a transcript changes.
 *
 * macOS says which files changed (FSEvents), so the projects' folders, which
 * hold thousands, are only gone through at the start, at midnight, and when
 * macOS lost count.
 */
#import "usage_monitor.h"

#import "app_prefs.h"
#import "claude_paths.h"

#import <CoreServices/CoreServices.h>

#include <stdlib.h>

#include "look.h"

@interface usage_monitor ()
- (void)files_changed:(NSArray<NSString *> *)paths flags:(const FSEventStreamEventFlags *)flags;
@end

/*
 * stream_event — FSEvents' callback: hand the event to the monitor.
 *
 * Inputs:
 *   stream — not used
 *   info   — the monitor
 *   count  — not used: paths has as many
 *   paths  — a CFArray of the paths
 *   flags  — what happened to each
 *   ids    — not used
 */
static void
stream_event(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
             const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[])
{
    [(__bridge usage_monitor *)info files_changed:(__bridge NSArray<NSString *> *)paths flags:flags];
}

@implementation usage_monitor {
    void (^_read)(NSArray<usage_day *> *days);
    NSTimer *_timer;
    dispatch_queue_t _counter;      /* serial: _tokens is on it */
    day_tokens *_tokens;
    FSEventStreamRef _stream;       /* on the main queue; NULL while there is no folder */
    NSString *_folder;              /* the projects' */
    NSString *_real_folder;         /* what FSEvents calls it: without symbolic links */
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
    _folder = claude_path(@"projects");
    _tokens = [[day_tokens alloc] init_with_path:app_prefs_data_path(@"usage.json")];
    _counter = dispatch_queue_create("io.camb.hermit.shepherd.tokens",
                                     dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                             QOS_CLASS_UTILITY, 0));
    _timer = [NSTimer timerWithTimeInterval:look_tokens_idle_s repeats:YES block:^(NSTimer *timer) {
        [weak_self look_after];
    }];
    _timer.tolerance = look_tokens_idle_s / 5;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    /* Watched first, so that nothing written during the count is missed. */
    [self watch];
    [self count:nil];
    return self;
}

/*
 * dealloc — stop counting.
 */
- (void)
dealloc
{
    [_timer invalidate];
    [self stop_watching];
}

/*
 * watch — have macOS tell of changes in the projects' folder, if there is one.
 *
 * Output: YES if it does.
 */
- (BOOL)
watch
{
    char *real = realpath(_folder.fileSystemRepresentation, NULL);
    FSEventStreamContext context = { .info = (__bridge void *)self };

    if (real == NULL) {
        return NO;
    }
    _real_folder = [NSFileManager.defaultManager stringWithFileSystemRepresentation:real length:strlen(real)];
    free(real);
    _stream = FSEventStreamCreate(NULL, stream_event, &context, (__bridge CFArrayRef)@[ _real_folder ],
                                  kFSEventStreamEventIdSinceNow, look_tokens_s,
                                  kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents |
                                      kFSEventStreamCreateFlagWatchRoot);
    if (_stream == NULL) {
        return NO;
    }
    FSEventStreamSetDispatchQueue(_stream, dispatch_get_main_queue());
    if (!FSEventStreamStart(_stream)) {
        [self stop_watching];
        return NO;
    }
    return YES;
}

/*
 * stop_watching — no longer be told.
 */
- (void)
stop_watching
{
    if (_stream != NULL) {
        FSEventStreamStop(_stream);
        FSEventStreamInvalidate(_stream);
        FSEventStreamRelease(_stream);
        _stream = NULL;
    }
}

/*
 * files_changed:flags: — count what changed; everything, if macOS cannot say
 * what did, or a folder of transcripts was moved in or out.
 *
 * Inputs:
 *   paths — what changed, as FSEvents calls it
 *   flags — how, for each
 */
- (void)
files_changed:(NSArray<NSString *> *)paths flags:(const FSEventStreamEventFlags *)flags
{
    NSMutableArray<NSString *> *changed = [NSMutableArray array];
    BOOL moved = NO, unknown = NO;

    for (NSUInteger i = 0; i < paths.count; i++) {
        moved = moved || (flags[i] & kFSEventStreamEventFlagRootChanged) != 0;
        unknown = unknown || (flags[i] & kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                  ((flags[i] & kFSEventStreamEventFlagItemIsDir) != 0 &&
                   (flags[i] & kFSEventStreamEventFlagItemRenamed) != 0);
        if ([paths[i] hasPrefix:_real_folder]) {
            [changed addObject:[_folder stringByAppendingString:[paths[i] substringFromIndex:_real_folder.length]]];
        }
    }
    if (moved) {
        [self stop_watching];
        [self watch];
    }
    [self count:moved || unknown ? nil : changed];
}

/*
 * look_after — what no change to a file brings about: a new day, the days
 * still to be saved, and a projects' folder that has come to be.
 */
- (void)
look_after
{
    BOOL found = _stream == NULL && [self watch];

    [self count:found ? nil : @[]];
}

/*
 * count: — count the tokens and hand the days on.
 *
 * Inputs:
 *   paths — the files that changed; nil to look at every transcript
 */
- (void)
count:(NSArray<NSString *> *)paths
{
    day_tokens *tokens = _tokens;
    void (^read)(NSArray<usage_day *> *) = _read;

    dispatch_async(_counter, ^{
        NSArray<usage_day *> *days = [tokens read_on:NSDate.date changed:paths];

        dispatch_async(dispatch_get_main_queue(), ^{
            read(days);
        });
    });
}

@end
