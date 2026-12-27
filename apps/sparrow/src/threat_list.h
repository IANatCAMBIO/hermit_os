/*
 * threat_list.h — a public list of addresses known for attacks and abuse.
 * It is downloaded once a day and searched here: no address a program
 * connects to is sent anywhere.  Main thread only.
 */
#import <Foundation/Foundation.h>

/* Posted when the list or what is known of its download has changed. */
extern NSNotificationName const threat_list_changed;

@interface threat_list : NSObject

/* Whether it is downloaded and used: the user's setting, on at first. */
@property (nonatomic, assign) BOOL enabled;

/* What the list calls itself; nil before there is one. */
@property (nonatomic, readonly, copy) NSString *name;

/*
 * init_with_file: — the list, empty until it is started.
 *
 * Inputs:
 *   path — where its last good copy is kept
 *
 * Output:
 *   the list.
 */
- (instancetype)init_with_file:(NSString *)path;

/*
 * start — read the copy kept, and keep it up to date from then on.
 */
- (void)start;

/*
 * download — get the list now.  On failure the one there is stays in use.
 */
- (void)download;

/*
 * contains: — whether an address is on the list.
 *
 * Inputs:
 *   address — an IPv4 or IPv6 address; anything else is on no list
 *
 * Output:
 *   YES if so; NO while the list is not enabled.
 */
- (BOOL)contains:(NSString *)address;

/*
 * status_text — what is loaded and from when, and what went wrong.
 *
 * Output:
 *   a line for Settings.
 */
- (NSString *)status_text;

@end

/*
 * threat_list_file — where the app keeps its copy.
 *
 * Output:
 *   the path, in the user's Caches folder.
 */
NSString *threat_list_file(void);

/*
 * threat_list_parse — the addresses in a "pulse", as AlienVault's Open Threat
 * Exchange publishes them: those in force, each in its canonical form.
 *
 * Inputs:
 *   json — the pulse
 *   now  — the time to judge expiry by
 *   name — receives the pulse's name
 *
 * Output:
 *   the addresses; nil when it is no pulse, or one without any.
 */
NSSet<NSString *> *threat_list_parse(NSData *json, NSDate *now, NSString **name);
