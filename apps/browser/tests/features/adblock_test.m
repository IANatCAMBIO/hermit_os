/*
 * adblock_test — the content blocker driven through the app's own object,
 * offline: two cached lists merged into one pair of WebKit rule lists,
 * their shared rule counted once, the rules earlier versions kept per list
 * cleared away, the merge found again on the next start (no recompile), a
 * list switched off and on again at once (nothing recompiled), the global
 * switch and a site's allowance, a custom list that cannot be downloaded,
 * the user's own choices on a site (blocked items allowed one by one,
 * whatever their query, and hidden elements, each proved in a web view
 * holding the blocker's rule lists and kept across a restart), a choice
 * taken back before it compiled, two choices in a row compiled as one more
 * merge, and an exception in one list cancelling another list's block.
 */

#import "adblock.h"
#include "filter_list.h"

#include <sys/stat.h>

#include "check.h"
#include "test_server.h"

/*
 * block_probe — a navigation delegate that notes the loads the rule lists
 * blocked (WebKit's private report, as the tab hears it) and when a page
 * finished.
 */
@interface block_probe : NSObject <WKNavigationDelegate>
@property (nonatomic, strong) NSMutableSet<NSString *> *blocked_items;
@property (nonatomic, assign) BOOL finished;
@end

@implementation block_probe

/*
 * _webView:contentRuleListWithIdentifier:performedAction:forURL: — a rule
 * list acted on a load: note its item when it was blocked.
 *
 * Inputs:
 *   view   — the web view (unused)
 *   ident  — the rule list (unused)
 *   action — what it did
 *   url    — the load
 */
- (void)
_webView:(WKWebView *)view contentRuleListWithIdentifier:(NSString *)ident performedAction:(id)action forURL:(NSURL *)url
{
    if ([[action valueForKey:@"blockedLoad"] boolValue]) {
        [self.blocked_items addObject:browser_adblock_item(url)];
    }
}

/*
 * webView:didFinishNavigation: — the page is done.
 *
 * Inputs:
 *   view       — the web view (unused)
 *   navigation — unused
 */
- (void)
webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation
{
    self.finished = YES;
}

/*
 * webView:didFailNavigation:withError: — the page is done, badly.
 *
 * Inputs:
 *   view       — the web view (unused)
 *   navigation — unused
 *   error      — unused
 */
- (void)
webView:(WKWebView *)view didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    self.finished = YES;
}

@end

/*
 * blocked_on_site — load a page on https://site.example/ with three
 * images, two from ads.example (one with a query) and one from
 * other.example, in a web view holding the rule lists the blocker gives
 * that site, and report which items were blocked.
 *
 * Inputs:
 *   adblock — the blocker
 *
 * Output:
 *   the blocked items, sorted and joined with ","; "timeout" when the page
 *   never finished.
 */
static NSString *
blocked_on_site(browser_adblock *adblock)
{
    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    for (WKContentRuleList *list in [adblock rule_lists_for_host:@"site.example"]) {
        [config.userContentController addContentRuleList:list];
    }
    WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300) configuration:config];
    block_probe *probe = [[block_probe alloc] init];
    probe.blocked_items = [NSMutableSet set];
    view.navigationDelegate = probe;
    [view loadHTMLString:@"<img src=\"https://ads.example/a.png?cb=17\"><img src=\"https://ads.example/b.png\">"
                         @"<img src=\"https://other.example/c.png\">"
                 baseURL:[NSURL URLWithString:@"https://site.example/"]];
    if (!check_wait(^bool { return probe.finished; }, 15)) {
        return @"timeout";
    }
    return [[probe.blocked_items.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
}

/*
 * wait_idle — spin until the blocker has nothing compiling.
 *
 * Inputs:
 *   adblock — the blocker
 *
 * Output:
 *   YES when it went idle within a minute.
 */
static BOOL
wait_idle(browser_adblock *adblock)
{
    return check_wait(^bool { return !adblock.busy; }, 60);
}

/*
 * wait_for_status — spin the run loop until a list reports a status, or
 * give up.
 *
 * Inputs:
 *   list   — the list
 *   status — the status waited for
 *   limit  — seconds
 *
 * Output:
 *   YES when it arrived.
 */
static BOOL
wait_for_status(browser_filter_list *list, NSString *status, double limit)
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:limit];
    while (![list.status hasPrefix:status] && [deadline timeIntervalSinceNow] > 0) {
        check_spin(0.1);
    }
    return [list.status hasPrefix:status];
}

/*
 * stamp_mtime — when a file was last written, to the nanosecond.
 *
 * Inputs:
 *   path — the file
 *
 * Output:
 *   the time in nanoseconds, or -1 when it does not exist.
 */
static long long
stamp_mtime(NSString *path)
{
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        return -1;
    }
    return (long long)st.st_mtimespec.tv_sec * 1000000000LL + st.st_mtimespec.tv_nsec;
}

/*
 * store_idents — the rule lists in a WebKit store.
 *
 * Inputs:
 *   store — the store
 *
 * Output:
 *   their identifiers; empty when the store did not answer in time.
 */
static NSArray<NSString *> *
store_idents(WKContentRuleListStore *store)
{
    __block NSArray<NSString *> *found = nil;
    [store getAvailableContentRuleListIdentifiers:^(NSArray<NSString *> *idents) { found = idents ?: @[]; }];
    check_wait(^bool { return found != nil; }, 10);
    return found ?: @[];
}

/*
 * list_named — a list of the blocker by ident.
 */
static browser_filter_list *
list_named(browser_adblock *adblock, NSString *ident)
{
    for (browser_filter_list *list in adblock.lists) {
        if ([list.ident isEqualToString:ident]) {
            return list;
        }
    }
    return nil;
}

int
main(void)
{
    @autoreleasepool {
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSString *no_allows = [NSString stringWithFormat:@"|allows 0|converter %d", FILTER_CONVERTER_VERSION];
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        /* Only two default lists on, so nothing is downloaded: both have
         * text in the cache before the blocker looks, and no check at
         * launch looks for newer.  They share one rule. */
        browser_store_set_setting(store, BROWSER_SETTING_LISTS, "easylist,ublock-filters", NULL);
        browser_store_set_setting(store, BROWSER_SETTING_LISTS_CHECK, "0", NULL);
        char *dir = browser_data_subdir(BROWSER_FILTERS_DIR);
        NSString *filters = @(dir);
        free(dir);
        NSString *easylist_path = [filters stringByAppendingPathComponent:@"easylist.txt"];
        NSString *ublock_path   = [filters stringByAppendingPathComponent:@"ublock-filters.txt"];
        [@"! test list\n||ads.example^\n||tracker.example^$third-party\nexample.com##.ad\n##.banner\n@@||ok.example^$document\n"
            writeToFile:easylist_path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"||plain.example^\n||ads.example^\n/a|b/\n"
            writeToFile:ublock_path atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        /* What an earlier version kept per list: a stamp and a rule list. */
        NSString *old_stamp = [filters stringByAppendingPathComponent:@"easylist.stamp"];
        [@"0 0\n6 0 1\n0" writeToFile:old_stamp atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        char *rules_dir = browser_data_subdir(BROWSER_RULES_DIR);
        WKContentRuleListStore *rule_store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:@(rules_dir)]];
        free(rules_dir);
        __block BOOL old_compiled = NO;
        [rule_store compileContentRuleListForIdentifier:@"easylist.net"
                                 encodedContentRuleList:@"[{\"trigger\":{\"url-filter\":\"x\"},\"action\":{\"type\":\"block\"}}]"
                                      completionHandler:^(WKContentRuleList *list, NSError *error) { old_compiled = list != nil; }];
        check(check_wait(^bool { return old_compiled; }, 10), "setup: an old per-list rule list in the store");

        browser_adblock *adblock = [[browser_adblock alloc] init_with_store:store];
        check(adblock.enabled, "switch: on by default");
        check(adblock.lists.count >= 9, "lists: the defaults are listed");
        browser_filter_list *easylist = list_named(adblock, @"easylist");
        browser_filter_list *ublock   = list_named(adblock, @"ublock-filters");
        browser_filter_list *privacy  = list_named(adblock, @"easyprivacy");
        check(easylist.enabled && ublock.enabled && !privacy.enabled, "lists: the setting chose which are on");
        check(easylist.updated != nil && privacy.updated == nil, "lists: cached text has a date");
        [adblock start];
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"] && [ublock.status isEqualToString:@"ready"],
              "merge: both lists ready");
        /* uBlock's lists come first in the table, so the shared rule is
         * ublock's and easylist's copy the duplicate. */
        check(ublock.rules == 2 && ublock.duplicates == 0 && ublock.skipped == 1, "merge: ublock's 2 network rules, its regex skipped");
        check(easylist.rules == 5 && easylist.skipped == 0 && easylist.duplicates == 1,
              "merge: easylist's 1 new network + 2 exceptions ($document in both lists) + 2 hiding = 5 rules, the shared one a duplicate");
        if (easylist.rules != 5) printf("     rules=%lu dup=%lu status=%s\n", (unsigned long)easylist.rules, (unsigned long)easylist.duplicates, easylist.status.UTF8String);
        check(privacy.updated == nil && [privacy.status isEqualToString:@"off"], "merge: an off list is left alone");
        NSString *stamp = [filters stringByAppendingPathComponent:@"merged.stamp"];
        NSString *stamp_text = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:NULL];
        NSString *stamp_key  = [stamp_text componentsSeparatedByString:@"\n"].firstObject;
        check([stamp_key hasPrefix:@"ublock-filters "] && [stamp_key containsString:@"|easylist "] && [stamp_key hasSuffix:no_allows],
              "stamp: records both lists' texts and no allows");
        check([adblock rule_lists_for_host:@"site.example"].count == 2, "merge: tabs hold one network and one hiding list");
        check(check_wait(^bool { return ![NSFileManager.defaultManager fileExistsAtPath:old_stamp]
                                       && ![store_idents(rule_store) containsObject:@"easylist.net"]; }, 10),
              "merge: the old per-list stamp and rule list are gone");
        check([store_idents(rule_store) containsObject:@"merged.net"], "merge: the merged list is in WebKit's store");

        /* Sites. */
        check([adblock blocks_host:@"anything.example"], "site: blocked by default");
        [adblock set_host:@"anything.example" blocks:NO];
        check(![adblock blocks_host:@"anything.example"] && [adblock blocks_host:@"other.example"], "site: allowed, others not");
        check([adblock rule_lists_for_host:@"anything.example"].count == 0, "lists: none for an allowed site");
        [adblock set_host:@"anything.example" blocks:YES];
        check([adblock blocks_host:@"anything.example"], "site: blocked again");
        NSArray *rule_lists = [adblock rule_lists_for_host:@"anything.example"];
        check(rule_lists.count > 0 && [rule_lists isEqualToArray:[adblock rule_lists_for_host:@"anything.example"]],
              "lists: the compiled lists, the same objects while nothing changes");
        [adblock set_enabled:NO];
        check(!adblock.enabled && ![adblock blocks_host:@"x.example"], "switch: off blocks nothing");
        [adblock set_enabled:YES];
        char *flag = browser_store_setting(store, BROWSER_SETTING_ADBLOCK, "?");
        check(strcmp(flag, "1") == 0, "switch: remembered");
        free(flag);

        /* A custom list that cannot be fetched reports the failure. */
        browser_filter_list *custom = [adblock add_list_with_url:@"http://127.0.0.1:1/none.txt" title:@""];
        check(custom != nil && custom.custom && [custom.title isEqualToString:@"http://127.0.0.1:1/none.txt"], "custom: added, titled by its URL");
        check([adblock add_list_with_url:@"http://127.0.0.1:1/none.txt" title:@"again"] == nil, "custom: not twice");
        check([adblock add_list_with_url:@"not a url" title:@""] == nil, "custom: a non-URL is refused");
        check(wait_for_status(custom, @"download failed", 30), "custom: the download failure is its status");
        char *lists = browser_store_setting(store, BROWSER_SETTING_LISTS, "");
        check(strstr(lists, custom.ident.UTF8String) != NULL, "custom: in the enabled set");
        free(lists);
        [adblock remove_list:custom.ident];
        check(list_named(adblock, custom.ident) == nil && !adblock.busy, "custom: removed, nothing to recompile");

        /* A list switched off and straight back on: the merge it started
         * is dropped and the one in force stays, stamp and all. */
        NSArray *in_force = [adblock rule_lists_for_host:@"other.example"];
        long long stamped = stamp_mtime(stamp);
        [adblock set_list:@"easylist" enabled:NO];
        check(!easylist.enabled && [easylist.status isEqualToString:@"off"] && adblock.busy && adblock.recompiling,
              "list: switched off, the merge recompiles");
        [adblock set_list:@"easylist" enabled:YES];
        check(!adblock.busy && [easylist.status isEqualToString:@"ready"] && [ublock.status isEqualToString:@"ready"]
              && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force],
              "list: back on at once, the recompile is dropped and the merge in force stays");
        check_spin(2.0);   /* the dropped merge's work comes back and is ignored */
        check(!adblock.busy && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && stamp_mtime(stamp) == stamped, "list: the dropped merge left the stamp and the lists alone");

        /* Off for good: the other list carries the shared rule now. */
        [adblock set_list:@"easylist" enabled:NO];
        check(wait_idle(adblock) && [ublock.status isEqualToString:@"ready"] && ublock.rules == 2 && easylist.rules == 0
              && [blocked_on_site(adblock) isEqualToString:[@[@"https://ads.example/a.png", @"https://ads.example/b.png"] componentsJoinedByString:@","]],
              "list: off, the merge is ublock's alone and still blocks the shared rule's loads");
        check([adblock rule_lists_for_host:@"other.example"].count == 1, "list: ublock hides nothing, so no hiding list");
        [adblock set_list:@"easylist" enabled:YES];
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"] && easylist.rules == 5 && easylist.duplicates == 1,
              "list: on again, merged as before");

        /* The user's choices on a site.  EasyList blocks ads.example;
         * nothing blocks other.example. */
        NSString *a = @"https://ads.example/a.png", *b = @"https://ads.example/b.png";
        NSString *odd = @"https://ads.example/x(1)+[2]$.png";
        check([browser_adblock_item([NSURL URLWithString:@"HTTPS://user:pw@Ads.Example/a.png?cb=1#top"]) isEqualToString:a],
              "choices: an item is the address without query, fragment or login");
        NSString *both = [@[a, b] componentsJoinedByString:@","];
        check([blocked_on_site(adblock) isEqualToString:both], "choices: the lists block both ads.example items and let other.example through");
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        check(adblock.busy && adblock.recompiling, "choices: an allow recompiles the merge");
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"], "choices: the merge recompiled");
        stamp_text = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:NULL];
        check(![[stamp_text componentsSeparatedByString:@"\n"].firstObject hasSuffix:no_allows],
              "choices: the stamp records the allows compiled in");
        check([blocked_on_site(adblock) isEqualToString:b], "choices: the allowed item loads, with its query; the other stays blocked");
        [adblock set_item:odd allowed:YES on_site:@"site.example"];
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"], "choices: an item full of pattern characters compiles");
        check([adblock allows_item:a on_site:@"site.example"] && ![adblock allows_item:b on_site:@"site.example"]
              && ![adblock allows_item:a on_site:@"elsewhere.example"]
              && [[adblock allowed_items_on_site:@"site.example"] isEqualToArray:@[a, odd]],
              "choices: kept per site, in the order allowed");
        NSUInteger with_user = [adblock rule_lists_for_host:@"site.example"].count;
        [adblock hide_selector:@"#banner\t" on_site:@"site.example"];
        check(wait_idle(adblock) && [[adblock hidden_on_site:@"site.example"] isEqualToArray:@[@"#banner"]]
              && [adblock rule_lists_for_host:@"site.example"].count == with_user + 1,
              "choices: a hidden element, cleaned, adds the user's hiding list");
        check(!adblock.recompiling, "choices: a hidden element does not recompile the merge");
        [adblock set_host:@"site.example" blocks:NO];
        check([adblock rule_lists_for_host:@"site.example"].count == 1, "choices: hidden elements stay while the site's ads are allowed");
        [adblock set_host:@"site.example" blocks:YES];

        browser_adblock *restarted = [[browser_adblock alloc] init_with_store:store];
        check([[restarted allowed_items_on_site:@"site.example"] isEqualToArray:@[a, odd]]
              && [[restarted hidden_on_site:@"site.example"] isEqualToArray:@[@"#banner"]],
              "choices: remembered across a restart");

        [adblock unhide_all_on_site:@"site.example"];
        [adblock set_item:a allowed:NO on_site:@"site.example"];
        [adblock set_item:odd allowed:NO on_site:@"site.example"];
        check(wait_idle(adblock) && [adblock hidden_on_site:@"site.example"].count == 0
              && [adblock allowed_items_on_site:@"site.example"].count == 0, "choices: all handed back");
        check([blocked_on_site(adblock) isEqualToString:both], "choices: the lists decide again");
        stamp_text = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:NULL];
        check([[stamp_text componentsSeparatedByString:@"\n"].firstObject hasSuffix:no_allows], "choices: the stamp records no allows");

        /* A second blocker finds the merge through the stamp, compiling nothing. */
        stamped = stamp_mtime(stamp);
        browser_adblock *again = [[browser_adblock alloc] init_with_store:store];
        [again start];
        browser_filter_list *easylist2 = list_named(again, @"easylist");
        check(wait_idle(again) && [easylist2.status isEqualToString:@"ready"] && easylist2.rules == 5 && easylist2.duplicates == 1
              && list_named(again, @"ublock-filters").rules == 2 && [again rule_lists_for_host:@"x.example"].count == 2,
              "restart: the merge found compiled, counts kept");
        check(stamp_mtime(stamp) == stamped, "restart: nothing recompiled");

        /* An allow taken back before the merge compiled it: dropped. */
        in_force = [adblock rule_lists_for_host:@"other.example"];
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        check(adblock.busy, "abort: an allow starts a recompile");
        [adblock set_item:a allowed:NO on_site:@"site.example"];
        check(!adblock.busy && [adblock allowed_items_on_site:@"site.example"].count == 0
              && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && [easylist.status isEqualToString:@"ready"] && [ublock.status isEqualToString:@"ready"],
              "abort: ticking it again at once stops the recompile; the same rules stay in force");
        check_spin(2.0);
        check(!adblock.busy && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && [blocked_on_site(adblock) isEqualToString:both], "abort: the dropped merge's result is ignored when it arrives");

        /* Two allows in a row: the second waits for the first's merge and
         * compiles once more, with both. */
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        [adblock set_item:b allowed:YES on_site:@"site.example"];
        check(adblock.busy, "pending: two allows, a recompile");
        check(wait_idle(adblock) && [blocked_on_site(adblock) isEqualToString:@""], "pending: both allows in force at the end");
        [adblock set_item:a allowed:NO on_site:@"site.example"];
        [adblock set_item:b allowed:NO on_site:@"site.example"];
        check(wait_idle(adblock) && [blocked_on_site(adblock) isEqualToString:both], "pending: both handed back");

        /* The reason for merging: an exception in one list cancels a block
         * from another (WebKit's exceptions reach only their own rule list). */
        [@"||plain.example^\n||ads.example^\n/a|b/\n@@||ads.example/b.png\n"
            writeToFile:ublock_path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [adblock set_list:@"ublock-filters" enabled:NO];
        [adblock set_list:@"ublock-filters" enabled:YES];
        check(wait_idle(adblock) && [ublock.status isEqualToString:@"ready"]
              && [blocked_on_site(adblock) isEqualToString:a],
              "merge: ublock's exception lets through an item easylist blocks");

        /* Checks at launch, on two lists served from files, one of which
         * never changes.  The built-in lists are off: a check would fetch
         * them from the internet, and find them newer than the stand-ins. */
        NSString *remote     = [[filters stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"remote-list.txt"];
        NSString *local_text = [filters stringByAppendingPathComponent:@"custom-test.txt"];
        NSString *v1 = @"||held.example^\n", *v2 = @"||held.example^\n||newer.example^\n";
        NSString *v3 = @"||third.example^\n", *v4 = @"||fourth.example^\n";
        [v1 writeToFile:remote atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *steady = [[filters stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"steady-list.txt"];
        [@"||steady.example^\n" writeToFile:steady atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *custom_line = [NSString stringWithFormat:@"custom-test\tTest list\t%@\ncustom-steady\tSteady list\t%@",
                                 [NSURL fileURLWithPath:remote].absoluteString, [NSURL fileURLWithPath:steady].absoluteString];
        browser_store_set_setting(store, BROWSER_SETTING_LISTS_CUSTOM, custom_line.UTF8String, NULL);
        browser_store_set_setting(store, BROWSER_SETTING_LISTS, "custom-test,custom-steady", NULL);
        __block NSUInteger found = 0;
        id watcher = [NSNotificationCenter.defaultCenter addObserverForName:browser_adblock_updates_found object:nil
                                                                     queue:nil usingBlock:^(NSNotification *note) { found++; }];
        NSString *(^local)(void) = ^NSString *{
            return [NSString stringWithContentsOfFile:local_text encoding:NSUTF8StringEncoding error:NULL];
        };

        browser_adblock *first = [[browser_adblock alloc] init_with_store:store];
        check(!first.check_at_launch, "check: the setting is read");
        [first start];
        check(check_wait(^bool { return [local() isEqualToString:v1]; }, 10) && wait_idle(first)
              && [list_named(first, @"custom-test").status isEqualToString:@"ready"],
              "check off: a list with no text is downloaded all the same");

        [v2 writeToFile:remote atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        browser_adblock *asking = [[browser_adblock alloc] init_with_store:store];
        [asking set_check_at_launch:YES];
        [asking start];
        check(check_wait(^bool { return found == 1; }, 10), "ask: newer text found is announced once");
        check(asking.updates_waiting.count == 1 && [asking.updates_waiting[0].ident isEqualToString:@"custom-test"]
              && [list_named(asking, @"custom-test").status isEqualToString:@"update available"],
              "ask: only the changed list waits, and says so");
        check([local() isEqualToString:v1], "ask: nothing is written before the answer");
        [asking install_updates];
        check([local() isEqualToString:v2] && asking.updates_waiting.count == 0, "ask: Update writes the newer text");
        check(wait_idle(asking) && [list_named(asking, @"custom-test").status isEqualToString:@"ready"],
              "ask: and compiles it");

        [v3 writeToFile:remote atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        browser_adblock *quiet = [[browser_adblock alloc] init_with_store:store];
        check(quiet.check_at_launch, "check: the setting is kept");
        [quiet set_update_without_asking:YES];
        [quiet start];
        check(check_wait(^bool { return [local() isEqualToString:v3]; }, 10) && wait_idle(quiet)
              && [list_named(quiet, @"custom-test").status isEqualToString:@"ready"] && found == 1,
              "without asking: newer text is installed and compiled, nothing announced");

        [v4 writeToFile:remote atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        browser_adblock *later = [[browser_adblock alloc] init_with_store:store];
        [later set_update_without_asking:NO];
        [later start];
        check(check_wait(^bool { return found == 2; }, 10), "later: announced");
        [later drop_updates];
        check(later.updates_waiting.count == 0 && [local() isEqualToString:v3]
              && ![list_named(later, @"custom-test").status isEqualToString:@"update available"],
              "later: the held text is forgotten, the list left as it was");
        [NSNotificationCenter.defaultCenter removeObserver:watcher];

        /* A list from a web server that has not changed there is not sent
         * again: the text here, made different, would otherwise go back. */
        NSInteger port   = 0;
        NSTask   *server = start_test_server(steady.stringByDeletingLastPathComponent, &port);
        NSString *served = [filters stringByAppendingPathComponent:@"custom-served.txt"];
        browser_store_set_setting(store, BROWSER_SETTING_LISTS_CUSTOM,
            [NSString stringWithFormat:@"custom-served\tServed list\thttp://127.0.0.1:%ld/steady-list.txt", (long)port].UTF8String, NULL);
        browser_store_set_setting(store, BROWSER_SETTING_LISTS, "custom-served", NULL);
        browser_adblock *fetching = [[browser_adblock alloc] init_with_store:store];
        [fetching start];
        check(check_wait(^bool { return [NSFileManager.defaultManager fileExistsAtPath:served]; }, 10) && wait_idle(fetching),
              "unchanged: the list is downloaded once");
        [v4 writeToFile:served atomically:NO encoding:NSUTF8StringEncoding error:NULL];
        browser_adblock *rechecking = [[browser_adblock alloc] init_with_store:store];
        [rechecking set_update_without_asking:YES];
        [rechecking start];
        browser_filter_list *list = list_named(rechecking, @"custom-served");
        check(check_wait(^bool { return ![list.status containsString:@"downloading"] && ![list.status containsString:@"checking"]; }, 10)
              && wait_idle(rechecking) && [list.status isEqualToString:@"ready"]
              && [[NSString stringWithContentsOfFile:served encoding:NSUTF8StringEncoding error:NULL] isEqualToString:v4],
              "unchanged: the next check asks only whether it changed");
        [server terminate];
        browser_store_close(store);
    }
    return check_result();
}
