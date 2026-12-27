/*
 * ip_location.h — roughly where an address is and whose it is, asked of
 * ip-api.com.  That tells ip-api.com the address, unencrypted (its free
 * service has no https), so it is only done when the user asks for it.
 */
#import <Foundation/Foundation.h>

/*
 * ip_location_find — ask for an address's location.
 *
 * Inputs:
 *   address — the address
 *   done    — called on the main thread with the answer (its keys are
 *             ip-api.com's), or with nil and why there is none
 */
void ip_location_find(NSString *address, void (^done)(NSDictionary *location, NSString *problem));

/*
 * ip_location_place, ip_location_owner — an answer in words.
 *
 * Inputs:
 *   location — the answer
 *
 * Output:
 *   "city, region, country"; the network's provider and owner.  @"" when the
 *   answer has neither.
 */
NSString *ip_location_place(NSDictionary *location);
NSString *ip_location_owner(NSDictionary *location);
