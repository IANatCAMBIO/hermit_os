/*
 * activity_window.h — what the mounts cost the Mac, and what macOS logs of
 * them: graphs of the processor and memory used by Drives' extension and by
 * macOS's File Provider, over File Provider's log of the last half hour.
 */
#import <Cocoa/Cocoa.h>

@interface activity_window : NSWindowController

/*
 * shared — the one Activity window, made when first asked for.  It samples
 * only while it is open.
 *
 * Output: its controller.
 */
+ (instancetype)shared;

@end
