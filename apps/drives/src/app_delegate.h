/*
 * app_delegate.h — Drives' application delegate.
 */
#import <Cocoa/Cocoa.h>

#import "drive_library.h"

@interface app_delegate : NSObject <NSApplicationDelegate>

/*
 * init_with_library: — the delegate.
 *
 * Inputs:
 *   library — the drives the app shows
 *
 * Output: the delegate.
 */
- (instancetype)init_with_library:(drive_library *)library;

@end
