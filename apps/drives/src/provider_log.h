/*
 * provider_log.h — what macOS's File Provider writes in the system log.
 */
#import <Foundation/Foundation.h>

/* How a line of it reads. */
typedef NS_ENUM(NSInteger, log_line_kind) {
    log_line_plain,
    log_line_error,         /* an error of some kind, macOS's or another provider's */
    log_line_mount_error,   /* one of Drives' mounts failing                        */
};

/*
 * provider_log_kind — how to take a line.  Errors macOS settles by itself
 * (an item asked for that is gone, a version that is out of date, a file
 * kept out of the sync) are not a mount failing.
 *
 * Inputs:
 *   line — the line
 *
 * Output: its kind.
 */
log_line_kind provider_log_kind(NSString *line);

/*
 * provider_log_read — the latest of the log.  Blocks for some seconds: call
 * it off the main thread.
 *
 * Inputs:
 *   minutes — how far back
 *
 * Output: its lines; empty if there are none, nil if it could not be read.
 */
NSArray<NSString *> *provider_log_read(NSInteger minutes);
