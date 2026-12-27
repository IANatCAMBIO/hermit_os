/*
 * alert_window.h — asking about a connection no rule decides.  The program
 * waits until the user answers.  One question is on screen at a time; the
 * others wait behind it.
 */
#import <Cocoa/Cocoa.h>

#import "firewall.h"
#import "threat_list.h"

@interface alert_window : NSWindowController

/*
 * init_with_firewall:threats: — the window, hidden.
 *
 * Inputs:
 *   firewall — whose settings hold the last answer's scope and duration
 *   threats  — the addresses to warn about
 *
 * Output:
 *   the controller.
 */
- (instancetype)init_with_firewall:(firewall *)firewall threats:(threat_list *)threats;

/*
 * ask:reply: — ask about a connection, once those before it are answered.
 *
 * Inputs:
 *   alert — the engine's alert
 *   reply — called with the answer (alert_answer); never if the question is
 *           dropped
 */
- (void)ask:(NSDictionary *)alert reply:(void (^)(NSDictionary *answer))reply;

/*
 * drop_all — take every question off the screen: the engine that asked is
 * gone.
 */
- (void)drop_all;

@end
