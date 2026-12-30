/*
 * app_delegate.h — Audit's application delegate.
 */
#import <Cocoa/Cocoa.h>

#import "monitor.h"

@interface app_delegate : NSObject <NSApplicationDelegate>

/*
 * init_with_monitor: — the delegate.
 *
 * Inputs:
 *   watcher — what the app shows
 *
 * Output: the delegate.
 */
- (instancetype)init_with_monitor:(monitor *)watcher;

@end
