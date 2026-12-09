/*
 * favicons — the sites' icons, for the tabs, the bookmarks bar and the
 * Library.  After a page loads, its icon links (or /favicon.ico) are
 * fetched once per host and the image kept, normalised to a small PNG,
 * in the data folder; a lookup is by the URL's host and never waits: it
 * answers from memory, and an icon on disk it has not read yet is read in
 * the background and announced (browser_favicon_changed), so a bar or a
 * list redraws that one icon.  Memory holds a bounded number of icons and
 * known misses (browser_look_favicon_cache).  Private tabs fetch too, but
 * keep the icon in memory only.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

/* Posted on the main queue when a host's icon became known (fetched, or
 * read from disk); userInfo "host".                                       */
extern NSNotificationName const browser_favicon_changed;

/*
 * browser_favicon_host — the host a URL's icon is filed under, so a view
 * can tell which of its rows a browser_favicon_changed is about.
 *
 * Inputs:
 *   url — the URL
 *
 * Output:
 *   the lower-cased host, or nil for a URL without one.
 */
NSString *browser_favicon_host(NSString *url);

@interface browser_favicons : NSObject

/*
 * init_with_directory: — the store over a folder of <host>.png files.
 *
 * Inputs:
 *   directory — the folder, made if missing
 *
 * Output:
 *   the store.
 */
- (instancetype)init_with_directory:(NSString *)directory;

/*
 * icon_for_url: — a site's icon, from memory.  One on disk not yet in
 * memory is read in the background: nil now, browser_favicon_changed when
 * it is in.
 *
 * Inputs:
 *   url — any URL of the site
 *
 * Output:
 *   the icon at the list size, or nil when none is known (yet).
 */
- (NSImage *)icon_for_url:(NSString *)url;

/*
 * fetch_for_web_view:persist: — the loaded page's icon: its <link rel=icon>
 * candidates, else /favicon.ico, downloaded in the background and kept;
 * browser_favicon_changed follows.  A host already tried this session is
 * not tried again.
 *
 * Inputs:
 *   web_view — the view with the page loaded
 *   persist  — write the icon to disk (not for a private tab)
 */
- (void)fetch_for_web_view:(WKWebView *)web_view persist:(BOOL)persist;

/*
 * fetch_for_urls:progress: — the icons of sites no page load has given
 * one, for the Library's Fetch Missing Icons.  For each host among the
 * URLs with no icon in memory or on disk, the URL's page is downloaded
 * (no web view: its HTML is scanned for icon links), then its candidates
 * or /favicon.ico are tried as fetch_for_web_view:persist: does, and the
 * icon kept on disk; browser_favicon_changed follows each.  A few hosts
 * are fetched at a time (browser_look_favicon_parallel).  Hosts already
 * tried this session are tried again: the user asked.
 *
 * Inputs:
 *   urls     — the pages; only http and https ones are fetched, the first
 *              of each host standing for it
 *   progress — optional, on the main thread once at the start and after
 *              each host: done of total hosts, how many icons were
 *              fetched and how many sites have none; done == total is the
 *              last call
 */
- (void)fetch_for_urls:(NSArray<NSString *> *)urls
              progress:(void (^)(NSUInteger done, NSUInteger total, NSUInteger fetched, NSUInteger missing))progress;

/*
 * placeholder — the template globe shown where a site has no icon yet.
 *
 * Output:
 *   the image.
 */
+ (NSImage *)placeholder;

@end
