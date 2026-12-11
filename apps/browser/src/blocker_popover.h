/*
 * blocker_popover — the toolbar's shield: a popover over the current
 * page.  Top to bottom: the site's switch (block ads on it or not); how
 * many items the blocker stopped and from how many domains; the items
 * themselves, under a header per host and shown by
 * their whole path, each with a checkbox, ticked because it was
 * blocked, that unticked allows it on this site from then on (an item the
 * user allowed on the site is listed whether or not this page used it, so
 * the choice can always be taken back); and the Eraser, which hides the
 * element clicked next on the page (by id, class names or name) on this
 * site from then on, beside Restore Hidden, which shows every element
 * hidden on the site again.
 *
 * The tab keeps the figures in a browser_page_report from the page's
 * commit on: WebKit tells the navigation delegate of each load a rule list
 * blocked (browser_window.m).
 */

#import <Cocoa/Cocoa.h>

@class browser_window;

/* Posted on the main thread when a report changes, at once for a reset and
 * at most every browser_look_blocker_report_s for blocks; the object is
 * the report.                                                               */
extern NSNotificationName const browser_page_report_changed;

/*
 * browser_page_report — one page's figures.
 */
@interface browser_page_report : NSObject

/* The items a rule list blocked (browser_adblock_item), A to Z: distinct,
 * since one load matched by two lists is reported once per list, and two
 * loads of one address with different queries are one item.              */
@property (nonatomic, readonly) NSArray<NSString *> *items;

/* items.count.                                                              */
@property (nonatomic, readonly) NSUInteger blocked;

/* The hosts of the blocked items, A to Z.                                  */
@property (nonatomic, readonly) NSArray<NSString *> *hosts;

/*
 * reset — a new page: nothing blocked.
 */
- (void)reset;

/*
 * add_blocked: — a load a rule list blocked: its item joins the items and
 * its host the hosts.
 *
 * Inputs:
 *   url — the load's address
 */
- (void)add_blocked:(NSURL *)url;

@end

/*
 * browser_blocker_popover — the popover over a tab's report, following
 * the report while it is open.  Transient: it closes on a click elsewhere.
 */
@interface browser_blocker_popover : NSPopover

/*
 * init_with_tab: — the popover for a tab's page.
 *
 * Inputs:
 *   tab — the tab (held weakly; the popover closes with it)
 *
 * Output:
 *   the popover.
 */
- (instancetype)init_with_tab:(browser_window *)tab;

@end
