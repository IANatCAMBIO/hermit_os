/*
 * watcher_test.m — watching, from Start Watching to a saved picture, on
 * frames made here.  No camera is opened.
 *
 * Usage: watcher_test <scratch folder>
 */
#import "watcher.h"

#import "motion.h"
#import "test_check.h"

static const double frame_seconds = 0.25;
static double now;

/*
 * feed — give the watcher frames of a dim room, with or without a visitor.
 *
 * Inputs:
 *   watcher — the watcher
 *   seconds — how much time the frames cover
 *   visitor — YES to put a large bright box in the room
 */
static void
feed(santa_watcher *watcher, double seconds, BOOL visitor)
{
    NSDictionary *attributes = @{ (id)kCVPixelBufferIOSurfacePropertiesKey : @{} };
    CVPixelBufferRef frame = NULL;

    CVPixelBufferCreate(NULL, 960, 540, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                        (__bridge CFDictionaryRef)attributes, &frame);
    CVPixelBufferLockBaseAddress(frame, 0);

    uint8_t *luma = CVPixelBufferGetBaseAddressOfPlane(frame, 0);
    size_t stride = CVPixelBufferGetBytesPerRowOfPlane(frame, 0);

    memset(luma, 20, stride * 540);
    memset(CVPixelBufferGetBaseAddressOfPlane(frame, 1), 128, CVPixelBufferGetBytesPerRowOfPlane(frame, 1) * 270);
    for (size_t row = 180; visitor && row < 480; row++) {
        memset(luma + row * stride + 480, 90, 120);
    }
    CVPixelBufferUnlockBaseAddress(frame, 0);
    for (double end = now + seconds; now < end; now += frame_seconds) {
        [watcher handle_frame:frame at:now];
    }
    CVPixelBufferRelease(frame);
    check_spin(0.1);
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: watcher_test <scratch folder>\n");
            return 1;
        }
        NSURL *folder = [[NSURL fileURLWithPath:@(argv[1])] URLByAppendingPathComponent:@"photos"];
        santa_watcher *watcher = [[santa_watcher alloc] init_with_folder:folder];
        NSMutableArray<NSString *> *photos = [NSMutableArray array], *problems = [NSMutableArray array];
        double learning = MOTION_SETTLE_IMAGES * frame_seconds;

        watcher.on_state = ^{ };
        watcher.on_photo = ^(NSString *reason) { [photos addObject:reason]; };
        watcher.on_problem = ^(NSString *problem) { [problems addObject:problem]; };

        feed(watcher, 5, YES);
        check(photos.count == 0 && watcher.state == watch_state_idle, @"nothing is taken before watching starts");

        [watcher take_test_photo];
        feed(watcher, 1, NO);
        check(photos.count == 1 && [photos.firstObject isEqualToString:@"Test"], @"a test photo is one photo");
        [photos removeAllObjects];

        [watcher set_watching:YES];
        feed(watcher, watcher_leave_seconds, YES);
        check(watcher.seconds_left == 1, @"the seconds are counted down");
        check(photos.count == 0 && watcher.state == watch_state_leaving, @"leaving the room is not photographed");

        feed(watcher, learning + 1, NO);
        check(photos.count == 0 && watcher.state == watch_state_watching, @"the empty room is learned");

        feed(watcher, 3, YES);
        check(photos.count == 1, @"a visitor is photographed");
        feed(watcher, 2, YES);
        check(photos.count == 2, @"and again while they stay");

        [watcher set_watching:NO];
        feed(watcher, 5, YES);
        check(photos.count == 2 && watcher.state == watch_state_idle, @"nothing is taken after watching stops");

        NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL];
        check(files.count == 3 && problems.count == 0, @"every photo is a file");
        check([files filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF ENDSWITH '_test.jpg'"]].count == 1,
              @"a photo's name says what set it off");
    }
    return check_result();
}
