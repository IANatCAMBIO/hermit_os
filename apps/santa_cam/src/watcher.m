/*
 * watcher.m — see watcher.h.
 */
#import "watcher.h"

#import <CoreImage/CoreImage.h>
#import <Vision/Vision.h>
#import <stdatomic.h>

#import "motion.h"

const double watcher_leave_seconds = 20.0;

static const double look_interval = 0.2;     /* seconds between frames looked at */
static const double photo_interval = 4.0;    /* ... between pictures             */
static const double restart_delay = 5.0;     /* ... before retrying the camera   */

/* Sizes as a share of the picture.  An adult across a living room fills
 * about 5 %; a cat there well under 1 %. */
static const double large_area = 0.025;
static const double smallest_area = 0.004;   /* worth asking Vision about */
static const int large_frames = 2;           /* in a row, so a flash is not enough */

@interface santa_watcher () <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

@implementation santa_watcher {
    dispatch_queue_t _queue;
    id<NSObject> _activity;       /* keeps the Mac awake while watching */
    atomic_bool _wanted;          /* watching is switched on   */
    atomic_bool _test_wanted;     /* the next frame is a test photo */

    /* The rest belongs to the queue that handles frames. */
    watch_state_t _queue_state;
    NSInteger _queue_seconds_left;
    motion_model_t _model;
    double _leave_until, _next_look, _next_photo;
    int _large_seen;
    CIContext *_context;
    NSDateFormatter *_names;
}

- (instancetype)
init_with_folder:(NSURL *)folder
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _folder = folder;
    _session = [[AVCaptureSession alloc] init];
    _queue = dispatch_queue_create("santa_cam.frames", DISPATCH_QUEUE_SERIAL);
    _context = [CIContext context];
    _names = [[NSDateFormatter alloc] init];
    _names.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    _names.dateFormat = @"yyyy-MM-dd_HH-mm-ss-SSS";
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(session_failed:)
                                               name:AVCaptureSessionRuntimeErrorNotification
                                             object:_session];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(session_started:)
                                               name:AVCaptureSessionDidStartRunningNotification
                                             object:_session];
    return self;
}

/* ── The camera ─────────────────────────────────────────────────────────── */

- (void)
start_camera
{
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *problem = granted ? [self connect_camera]
                : @"Santa Cam may not use the camera. Allow it in System Settings ▸ Privacy & Security ▸ "
                  @"Camera, then open Santa Cam again.";

            if (problem != nil) {
                self.on_problem(problem);
                return;
            }
            [self run_session];
        });
    }];
}

/*
 * connect_camera — set the session up with the Mac's preferred camera.
 *
 * Output:
 *   nil, or what went wrong.
 */
- (NSString *)
connect_camera
{
    AVCaptureDevice *camera = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    NSError *error = nil;

    if (camera == nil) {
        return @"No camera was found.";
    }

    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:camera error:&error];
    AVCaptureVideoDataOutput *output = [[AVCaptureVideoDataOutput alloc] init];

    if (input == nil) {
        return error.localizedDescription;
    }
    output.videoSettings = @{ (id)kCVPixelBufferPixelFormatTypeKey :
                                  @(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) };
    [output setSampleBufferDelegate:self queue:_queue];
    if (![_session canAddInput:input] || ![_session canAddOutput:output]) {
        return @"The camera could not be connected.";
    }
    [_session beginConfiguration];
    [_session addInput:input];
    [_session addOutput:output];
    [_session commitConfiguration];
    return nil;
}

/*
 * run_session — turn the camera on, off the main thread: it takes a moment.
 */
- (void)
run_session
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self.session startRunning];
    });
}

/*
 * session_failed: — the camera stopped with an error.  Say so and try again:
 * nobody is there to do it in the middle of the night.
 *
 * Inputs:
 *   note — carries the error
 */
- (void)
session_failed:(NSNotification *)note
{
    NSError *error = note.userInfo[AVCaptureSessionErrorKey];
    NSString *problem = [NSString stringWithFormat:@"The camera stopped: %@ Trying again.",
                                                   error.localizedDescription];

    dispatch_async(dispatch_get_main_queue(), ^{
        self.on_problem(problem);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(restart_delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self run_session];
    });
}

/*
 * session_started: — the camera is on: the window can offer its commands,
 * and an earlier failure no longer holds.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
session_started:(NSNotification *)note
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.on_state();
    });
}

/*
 * captureOutput:didOutputSampleBuffer:fromConnection: — a frame arrived.
 *
 * Inputs:
 *   output     — the session's output
 *   sample     — the frame
 *   connection — where it came from
 */
- (void)
captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
fromConnection:(AVCaptureConnection *)connection
{
    CVPixelBufferRef frame = CMSampleBufferGetImageBuffer(sample);

    if (frame != NULL) {
        [self handle_frame:frame at:CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))];
    }
}

/* ── Requests from the window ───────────────────────────────────────────── */

- (void)
set_watching:(BOOL)watching
{
    atomic_store(&_wanted, watching);
    if (watching && _activity == nil) {
        _activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated
                                                                 reason:@"Watching for Santa Claus"];
    } else if (!watching && _activity != nil) {
        [NSProcessInfo.processInfo endActivity:_activity];
        _activity = nil;
    }
}

- (void)
take_test_photo
{
    atomic_store(&_test_wanted, true);
}

/* ── Frames ─────────────────────────────────────────────────────────────── */

- (void)
handle_frame:(CVPixelBufferRef)frame at:(double)seconds
{
    if (atomic_exchange(&_test_wanted, false)) {
        [self save_frame:frame reason:@"Test"];
    }
    if (!atomic_load(&_wanted)) {
        [self enter:watch_state_idle seconds_left:0];
        return;
    }
    if (_queue_state == watch_state_idle) {
        _leave_until = seconds + watcher_leave_seconds;
        _next_look = 0;
    }
    if (seconds < _leave_until) {
        [self enter:watch_state_leaving seconds_left:(NSInteger)ceil(_leave_until - seconds)];
        return;
    }
    if (seconds < _next_look) {
        return;
    }
    if (_queue_state == watch_state_leaving) {
        _model = (motion_model_t){ 0 };
        _next_photo = 0;
        _large_seen = 0;
        [self enter:watch_state_learning seconds_left:0];
    }
    _next_look = seconds + look_interval;

    motion_object_t object = [self look_at:frame];

    if (_queue_state == watch_state_learning && _model.images >= MOTION_SETTLE_IMAGES) {
        [self enter:watch_state_watching seconds_left:0];
    }
    _large_seen = object.area >= large_area ? _large_seen + 1 : 0;
    if (object.area < smallest_area || seconds < _next_photo) {
        return;
    }

    NSString *reason = [self person_in:frame at:object] ? @"Person"
                     : _large_seen >= large_frames      ? @"Large object" : nil;

    if (reason != nil) {
        _next_photo = seconds + photo_interval;
        [self save_frame:frame reason:reason];
    }
}

/*
 * enter:seconds_left: — change state or count down, telling the window when
 * either is new.
 *
 * Inputs:
 *   state        — the state
 *   seconds_left — as the property
 */
- (void)
enter:(watch_state_t)state seconds_left:(NSInteger)seconds_left
{
    if (state == _queue_state && seconds_left == _queue_seconds_left) {
        return;
    }
    _queue_state = state;
    _queue_seconds_left = seconds_left;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_state = state;
        self->_seconds_left = seconds_left;
        self.on_state();
    });
}

/*
 * look_at: — run a frame through the motion detector.
 *
 * Inputs:
 *   frame — the frame
 *
 * Output:
 *   the largest moving object, all zeroes for none.
 */
- (motion_object_t)
look_at:(CVPixelBufferRef)frame
{
    motion_object_t object = { 0 };

    if (CVPixelBufferLockBaseAddress(frame, kCVPixelBufferLock_ReadOnly) == kCVReturnSuccess) {
        object = motion_update(&_model, CVPixelBufferGetBaseAddressOfPlane(frame, 0),
                               CVPixelBufferGetWidthOfPlane(frame, 0), CVPixelBufferGetHeightOfPlane(frame, 0),
                               CVPixelBufferGetBytesPerRowOfPlane(frame, 0));
        CVPixelBufferUnlockBaseAddress(frame, kCVPixelBufferLock_ReadOnly);
    }
    return object;
}

/*
 * person_in:at: — whether a person is where something moved.  Someone asleep
 * on the sofa while the cat walks past does not count.
 *
 * Inputs:
 *   frame  — the frame
 *   object — what moved
 *
 * Output:
 *   YES for a person; NO for none, or when Vision fails (a large object is
 *   photographed without its help).
 */
- (BOOL)
person_in:(CVPixelBufferRef)frame at:(motion_object_t)object
{
    VNDetectHumanRectanglesRequest *request = [[VNDetectHumanRectanglesRequest alloc] init];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCVPixelBuffer:frame options:@{}];
    /* Vision measures from the bottom left, the detector from the top left. */
    CGRect moved = CGRectMake(object.left, 1.0 - object.bottom,
                              object.right - object.left, object.bottom - object.top);

    if (![handler performRequests:@[ request ] error:NULL]) {
        return NO;
    }
    for (VNHumanObservation *person in request.results) {
        if (CGRectIntersectsRect(person.boundingBox, moved)) {
            return YES;
        }
    }
    return NO;
}

/*
 * save_frame:reason: — write a frame to the folder as a JPEG named for the
 * time and the reason, and report it or the failure.
 *
 * Inputs:
 *   frame  — the frame
 *   reason — what set it off, as on_photo
 */
- (void)
save_frame:(CVPixelBufferRef)frame reason:(NSString *)reason
{
    NSString *suffix = [reason.lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    NSString *name = [NSString stringWithFormat:@"santa_%@_%@.jpg", [_names stringFromDate:NSDate.date], suffix];
    CIImage *image = [CIImage imageWithCVPixelBuffer:frame];
    CGColorSpaceRef colours = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    NSError *error = nil;
    BOOL saved = [NSFileManager.defaultManager createDirectoryAtURL:_folder withIntermediateDirectories:YES
                                                         attributes:nil error:&error] &&
                 [_context writeJPEGRepresentationOfImage:image toURL:[_folder URLByAppendingPathComponent:name]
                                               colorSpace:colours options:@{} error:&error];

    CGColorSpaceRelease(colours);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (saved) {
            self.on_photo(reason);
        } else {
            self.on_problem([NSString stringWithFormat:@"A picture could not be saved: %@",
                                                       error.localizedDescription]);
        }
    });
}

@end
