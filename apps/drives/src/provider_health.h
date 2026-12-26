/*
 * provider_health.h — how a mount fares with Google: its failures, in
 * macOS's terms and in the system log, and word to macOS once they are over.
 *
 * macOS holds back an item that failed because Google could not be reached
 * or the sign-in was missing, for longer each time, unless it is told that
 * the trouble has passed.  It remembers that across restarts of the
 * extension, which therefore says so at its first success too.
 */
#import <FileProvider/FileProvider.h>
#import <os/log.h>

/* Tells macOS that errors of a code are over; done takes why it could not. */
typedef void (^provider_signal)(NSFileProviderErrorCode code, void (^done)(NSError *error));

/*
 * provider_health_log — the extension's part of the system log.  Names of
 * files are private in it.
 *
 * Output: the log.
 */
os_log_t provider_health_log(void);

@interface provider_health : NSObject

/*
 * init_with_signal:spacing: — a mount's health.
 *
 * Inputs:
 *   signal  — tells macOS
 *   spacing — the least time between two rounds of that, so that trouble
 *             that comes and goes does not have everything tried at once
 *
 * Output: the health.
 */
- (instancetype)init_with_signal:(provider_signal)signal spacing:(NSTimeInterval)spacing;

/*
 * failed:ident:doing: — something did not work: log it, and remember it if
 * macOS will hold the item back for it.
 *
 * Inputs:
 *   error — the client's or the session's error; nil is no failure
 *   ident — the item it is about
 *   what  — what was being done, for the log
 *
 * Output: the error to answer macOS with; nil for nil.
 */
- (NSError *)failed:(NSError *)error ident:(NSFileProviderItemIdentifier)ident doing:(NSString *)what;

/*
 * worked — Google answered as it should: earlier trouble is over.
 */
- (void)worked;

@end
