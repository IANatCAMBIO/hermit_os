/*
 * adblock — the built-in content blocker: uBlock Origin's default filter
 * lists, downloaded and kept fresh, converted (filter_list.h) and compiled
 * into WebKit content rules (WKContentRuleListStore), which WebKit's
 * network process applies to every request of every tab the rules are
 * given to.  Nothing runs per request in the app; blocking is WebKit's,
 * exactly as Safari's content blockers are.
 *
 * Every enabled filter list is converted into ONE pair of rule lists,
 * "merged.net" (blocking) and "merged.cos" (hiding elements), so an
 * exception in one list (uBlock's Unbreak list, its fixes for EasyList)
 * reaches the blocks of every other: WebKit's ignore-previous-rules reaches
 * only the rules of its own list (measured).  A rule in more than one list
 * is written once.  WebKit then checks each load against two lists rather
 * than two per filter list (a page of 3,000 loads: 90 ms of blocking work
 * with the default set kept apart, 15 ms merged; macOS 26).  The lists
 * stay apart in Settings, each downloaded, dated and counted on its own.
 * The downloaded text lives in the data directory's filters/ folder, with
 * merged.stamp recording what the compiled merge was made of; the compiled
 * rules in rules/ (WebKit's own files).  At launch the merge is found
 * compiled (or compiled from the cached text) before any download, so
 * blocking is in force from the first page.  Lists are then looked at
 * again only if the user asked for a check at launch (newer text either
 * installed at once or held until they answer, as they chose), or through
 * update_now; when the text changed, the merge is compiled once more once
 * every download is in.
 *
 * The global switch and the enabled list set are shared settings
 * (BROWSER_SETTING_ADBLOCK, BROWSER_SETTING_LISTS); a site allowed to show
 * ads is a browser_site row (store.h).  Main thread only; the conversion
 * runs on a background queue and WebKit compiles on its own.
 *
 * THE USER'S OWN CHOICES, per site, kept in settings of the blocker's:
 * blocked items allowed on a site (an item is a load's address without
 * its query, browser_adblock_item, so an ad's cache-busting parameters do
 * not make it a new item each time), and elements hidden on a site by the
 * Eraser (by id, class names or name).  Hidden elements are a small rule
 * list of their own ("browser-user.cos"), compiled in milliseconds.  An
 * allow cannot be, since it must follow the blocks it cancels: the allows
 * are appended to the merged network list, and changing one recompiles the
 * merge (about 50 s for the default set, and some 700 MB of this process
 * while WebKit compiles).  The merge in force stays in force meanwhile.
 * Any change to the inputs (a list on or off, new text, an allow) is a
 * merge; one asked for while another runs waits for it, and one that puts
 * the inputs back as they are in force drops the one running.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#include "store.h"

/* Posted on the main thread when the blocker changes.  Its userInfo's
 * browser_adblock_rules_key is @YES when the rule lists tabs should hold
 * changed (a list compiled or dropped, the switch, a site's choice), @NO
 * when only a list's status line did (downloading, an error).              */
extern NSNotificationName const browser_adblock_changed;

/* Posted on the main thread when a launch check (check_at_launch, not
 * update_without_asking) found newer text for one or more lists and holds
 * it for the user's answer: updates_waiting, install_updates, drop_updates. */
extern NSNotificationName const browser_adblock_updates_found;
extern NSString *const browser_adblock_rules_key;

/*
 * browser_adblock_item — the item a load is, as the shield lists it and an
 * allow names it: the address without its query, fragment or login, the
 * scheme and host in lower case.
 *
 * Inputs:
 *   url — the load's address
 *
 * Output:
 *   the item; an address with no host is itself.
 */
NSString *browser_adblock_item(NSURL *url);

/* One filter list, as Settings shows it.                                    */
@interface browser_filter_list : NSObject
@property (nonatomic, copy)   NSString  *ident;       /* file and rule-list name  */
@property (nonatomic, copy)   NSString  *title;
@property (nonatomic, copy)   NSString  *url;
@property (nonatomic, assign) BOOL       default_on;  /* on until the user says   */
@property (nonatomic, assign) BOOL       custom;      /* added by the user        */
@property (nonatomic, assign) BOOL       enabled;
@property (nonatomic, assign) NSUInteger rules;       /* its rules in the merge in force */
@property (nonatomic, assign) NSUInteger skipped;     /* lines not expressed      */
@property (nonatomic, assign) NSUInteger duplicates;  /* lines whose rule an earlier
                                                         list (or line) already had */
@property (nonatomic, strong) NSDate    *updated;     /* the text's date; nil = never */
@property (nonatomic, copy)   NSString  *status;      /* one line: ready, compiling, an error */
@end

@interface browser_adblock : NSObject

/*
 * init_with_store: — the blocker over the app's store.  Nothing is loaded
 * until start.
 *
 * Inputs:
 *   store — the app's store (outlives the blocker)
 *
 * Output:
 *   the blocker.
 */
- (instancetype)init_with_store:(browser_store *)store;

/* The lists, defaults first then custom ones.                               */
@property (nonatomic, readonly) NSArray<browser_filter_list *> *lists;

/* The global switch (BROWSER_SETTING_ADBLOCK).                              */
@property (nonatomic, readonly) BOOL enabled;

/*
 * start — compile what is cached, download what is missing, and check the
 * rest for newer text when check_at_launch is on.  Once.
 */
- (void)start;

/*
 * set_enabled: — the global switch.
 *
 * Inputs:
 *   on — YES to block
 */
- (void)set_enabled:(BOOL)on;

/*
 * set_list:enabled: — switch one list on or off.  A list switched on that
 * has no text yet is downloaded.
 *
 * Inputs:
 *   ident — the list
 *   on    — YES to use it
 */
- (void)set_list:(NSString *)ident enabled:(BOOL)on;

/*
 * add_list_with_url:title: — a custom list, enabled and downloaded at once.
 *
 * Inputs:
 *   url   — where the list's text is
 *   title — what to call it; empty = the URL
 *
 * Output:
 *   the new list, or nil when the URL is not one or already listed.
 */
- (browser_filter_list *)add_list_with_url:(NSString *)url title:(NSString *)title;

/*
 * remove_list: — remove a custom list, its text and its rules.
 *
 * Inputs:
 *   ident — the list (a default list is not removed, only switched off)
 */
- (void)remove_list:(NSString *)ident;

/*
 * update_now — download every enabled list again, whatever its age.
 */
- (void)update_now;

/* Look for newer filter lists at launch (BROWSER_SETTING_LISTS_CHECK, on
 * by default); with it off, lists change only through update_now.  A list
 * with no text is downloaded at launch either way.                          */
@property (nonatomic, readonly) BOOL check_at_launch;

/*
 * set_check_at_launch: — the setting, from the next launch.
 *
 * Inputs:
 *   on — YES to look at launch
 */
- (void)set_check_at_launch:(BOOL)on;

/* Install the newer lists a launch check finds without asking
 * (BROWSER_SETTING_LISTS_AUTO, off by default): off, they are held and
 * browser_adblock_updates_found is posted.                                  */
@property (nonatomic, readonly) BOOL update_without_asking;

/*
 * set_update_without_asking: — the setting, from the next launch.
 *
 * Inputs:
 *   on — YES to install without asking
 */
- (void)set_update_without_asking:(BOOL)on;

/* The enabled lists whose newer text a launch check holds, in table order;
 * their status reads "update available".                                    */
@property (nonatomic, readonly) NSArray<browser_filter_list *> *updates_waiting;

/*
 * install_updates — write the held text of updates_waiting and compile
 * the merge with it, in the background as any change.
 */
- (void)install_updates;

/*
 * drop_updates — forget the held text: the lists stay as they are until
 * the next launch's check or update_now.
 */
- (void)drop_updates;

/*
 * rule_lists_for_host: — the rule lists a tab should hold for a page on
 * `host`: the merge's network list (the allowed items at its end) and its
 * cosmetic list, then the user's hidden elements; only those when the site
 * is allowed; none when the switch is off.  The same objects each time while
 * nothing has changed, so a tab compares and skips a re-apply.
 *
 * Inputs:
 *   host — the page's host, lower case; nil for no host (about:blank)
 *
 * Output:
 *   the lists, in order.
 */
- (NSArray<WKContentRuleList *> *)rule_lists_for_host:(NSString *)host;

/*
 * blocks_host: — are ads blocked on a host (the switch on and the site not
 * allowed)?
 *
 * Inputs:
 *   host — the host; nil answers the switch alone
 *
 * Output:
 *   YES when blocked.
 */
- (BOOL)blocks_host:(NSString *)host;

/*
 * set_host:blocks: — allow or block ads on one site.
 *
 * Inputs:
 *   host   — the host
 *   blocks — NO to allow the site's ads
 */
- (void)set_host:(NSString *)host blocks:(BOOL)blocks;

/* A compile is under way or waiting: the merge's or the user list's.  A
 * change that waits on one is in force once the blocker posts
 * browser_adblock_changed (rules) with this NO.                             */
@property (nonatomic, readonly) BOOL busy;

/* The merge is compiling or waiting to (about a minute), not just the
 * user list (milliseconds).                                                 */
@property (nonatomic, readonly) BOOL recompiling;

/*
 * allows_item:on_site: — did the user allow an item on pages of a site?
 *
 * Inputs:
 *   item — the item (browser_adblock_item)
 *   site — the page's host
 *
 * Output:
 *   YES when allowed.
 */
- (BOOL)allows_item:(NSString *)item on_site:(NSString *)site;

/*
 * allowed_items_on_site: — the items the user allowed on a site.
 *
 * Inputs:
 *   site — the page's host
 *
 * Output:
 *   the items, in the order they were allowed; empty for none.
 */
- (NSArray<NSString *> *)allowed_items_on_site:(NSString *)site;

/*
 * set_item:allowed:on_site: — let an item load on a site's pages whatever
 * the lists say, or hand it back to them.  Either way the merge recompiles
 * (busy), and the change is in force once it has.  A change that puts the
 * allows back as they were before a recompile still under way drops it
 * instead: the merge in force stays, and busy goes NO at once unless
 * something else is compiling.  Posts browser_adblock_changed.
 *
 * Inputs:
 *   item    — the item (browser_adblock_item)
 *   allowed — YES to allow it, NO to let the lists block it again
 *   site    — the page's host, lower case
 */
- (void)set_item:(NSString *)item allowed:(BOOL)allowed on_site:(NSString *)site;

/*
 * hidden_on_site: — the selectors of the elements hidden on a site.
 *
 * Inputs:
 *   site — the page's host
 *
 * Output:
 *   the selectors, in the order they were picked; empty for none.
 */
- (NSArray<NSString *> *)hidden_on_site:(NSString *)site;

/*
 * hide_selector:on_site: — hide the elements a selector matches on a
 * site's pages, from the user list's next compile on.  Hidden elements stay
 * hidden while the site's ads are allowed; only the global switch shows
 * them.  Posts browser_adblock_changed.
 *
 * Inputs:
 *   selector — a CSS selector (the picker's); tabs and line breaks are
 *              dropped
 *   site     — the page's host
 */
- (void)hide_selector:(NSString *)selector on_site:(NSString *)site;

/*
 * unhide_all_on_site: — show every element hidden on a site again.  Posts
 * browser_adblock_changed.
 *
 * Inputs:
 *   site — the page's host
 */
- (void)unhide_all_on_site:(NSString *)site;

@end
