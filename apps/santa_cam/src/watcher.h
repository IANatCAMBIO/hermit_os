/*
 * watcher.h — the camera, and the decision to take a picture.
 *
 * While watching, five frames a second go through the motion detector
 * (motion.h).  A frame is saved when something large has moved in two in a
 * row, or when something smaller has moved and Vision sees a person there.
 *
 * Call everything on the main thread; the blocks are called there too.
 * Frames are handled on a queue of the watcher's own.
 */
#import <AVFoundation/AVFoundation.h>

typedef NS_ENUM(NSInteger, watch_state_t) {
    watch_state_idle,      /* the camera shows a picture, nothing is watched */
    watch_state_leaving,   /* waiting for whoever started it to leave        */
    watch_state_learning,  /* learning what the empty room looks like        */
    watch_state_watching,
};

/* Seconds between Start Watching and the first look at the room. */
extern const double watcher_leave_seconds;

@interface santa_watcher : NSObject

@property (nonatomic, readonly) AVCaptureSession *session;
@property (nonatomic, readonly) NSURL *folder;
@property (nonatomic, readonly) watch_state_t state;
/* Whole seconds until the room is first looked at; 0 unless leaving. */
@property (nonatomic, readonly) NSInteger seconds_left;

/* The state or seconds_left changed, or the camera came on. */
@property (nonatomic, copy) void (^on_state)(void);
/* A picture was saved: what set it off, "Person", "Large object" or "Test". */
@property (nonatomic, copy) void (^on_photo)(NSString *reason);
/* Something failed; a sentence for the user. */
@property (nonatomic, copy) void (^on_problem)(NSString *problem);

/*
 * init_with_folder: — a watcher with the camera still off.
 *
 * Inputs:
 *   folder — where pictures go; created with the first one
 *
 * Output:
 *   the watcher.
 */
- (instancetype)init_with_folder:(NSURL *)folder;

/*
 * start_camera — ask for the camera if need be and turn it on.  A failure
 * goes to on_problem.
 */
- (void)start_camera;

/*
 * set_watching: — start or stop watching.  While watching, the Mac does not
 * go to sleep by itself (its display may).
 *
 * Inputs:
 *   watching — YES to start, after watcher_leave_seconds
 */
- (void)set_watching:(BOOL)watching;

/*
 * take_test_photo — save the next frame, whatever it shows.
 */
- (void)take_test_photo;

/*
 * handle_frame:at: — take one camera frame.  The camera calls it on the
 * watcher's queue; a test calls it with frames of its own instead.
 *
 * Inputs:
 *   frame   — a bi-planar 4:2:0 pixel buffer (brightness in plane 0)
 *   seconds — when it was taken, on any steadily rising clock
 */
- (void)handle_frame:(CVPixelBufferRef)frame at:(double)seconds;

@end
