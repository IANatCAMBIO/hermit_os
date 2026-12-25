/*
 * filter_control.h — macOS's side of the firewall: putting the system
 * extension in place, and switching the content filter it provides.  The
 * user approves each once, in System Settings.
 *
 * Every call returns at once; its answer comes on the main queue.  Main
 * thread only.
 */
#import <Foundation/Foundation.h>

@interface filter_control : NSObject

/*
 * activate:done: — have macOS run the extension in this app's bundle, in
 * place of an older one.
 *
 * Inputs:
 *   waiting — called if the user has to approve it in System Settings first
 *   done    — nil once it runs, or why it does not
 */
- (void)activate:(void (^)(void))waiting done:(void (^)(NSString *problem))done;

/*
 * deactivate: — remove the extension from macOS.  It asks for an
 * administrator's password.
 *
 * Inputs:
 *   done — nil once it is gone, or why it is not
 */
- (void)deactivate:(void (^)(NSString *problem))done;

/*
 * switch_filter:done: — switch the filter.
 *
 * Inputs:
 *   on   — whether connections go through the extension
 *   done — nil when done, or why it could not be
 */
- (void)switch_filter:(BOOL)on done:(void (^)(NSString *problem))done;

/*
 * forget_filter: — take the filter out of the Mac's network settings.
 *
 * Inputs:
 *   done — nil when done, or why it could not be
 */
- (void)forget_filter:(void (^)(NSString *problem))done;

@end
