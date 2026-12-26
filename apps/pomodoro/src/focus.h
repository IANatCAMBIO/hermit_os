/*
 * focus.h — switch the macOS Do Not Disturb Focus on and off.
 *
 * macOS has no public API for Focus, and its private one answers only
 * programs signed by Apple.  So this does what a person would: it opens
 * Control Center and its Focus list, presses Do Not Disturb and closes the
 * panel, through the Accessibility API.  That needs the Accessibility
 * permission, and shows the panel for a second or so.
 */
#import <Foundation/Foundation.h>

/*
 * focus_permitted — whether the app has the Accessibility permission.  When
 * it does not, macOS shows its own prompt, the first time.
 *
 * Output:
 *   YES if it has.
 */
BOOL focus_permitted(void);

/*
 * focus_switch — put Do Not Disturb in a state and wait until it is, which
 * can take some seconds: not for the main thread, but when quitting.
 *
 * Inputs:
 *   on      — the state wanted
 *   changed — receives whether the switch had to be pressed: NO when Do Not
 *             Disturb was in that state already
 *
 * Output:
 *   nil when it is in that state, else what went wrong, for the user.
 */
NSString *focus_switch(BOOL on, BOOL *changed);
