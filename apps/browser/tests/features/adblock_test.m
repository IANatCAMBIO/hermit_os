/*
 * adblock_test — the content blocker driven through the app's own object,
 * offline: a cached list is converted and compiled into WebKit rules, a
 * list WebKit refuses as written is retried without its regex rules, the
 * compiled rules are found again on the next start (no recompile), the
 * global switch and a site's allowance, a custom list that cannot be
 * downloaded, and the user's own choices on a site: blocked items allowed
 * one by one (whatever their query) and hidden elements, each proved in a
 * web view holding the blocker's rule lists and kept across a restart.
 */

#import "adblock.h"

#include "check.h"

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
    if (!check_wait(^int { return probe.finished; }, 15)) {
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
    return check_wait(^int { return !adblock.busy; }, 60);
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
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        /* Only two default lists on, so nothing is downloaded: both have
         * text in the cache before the blocker looks. */
        browser_store_set_setting(store, BROWSER_SETTING_LISTS, "easylist,ublock-filters", NULL);
        char *dir = browser_data_subdir(BROWSER_FILTERS_DIR);
        NSString *filters = @(dir);
        free(dir);
        [@"! test list\n||ads.example^\n||tracker.example^$third-party\nexample.com##.ad\n##.banner\n@@||ok.example^$document\n"
            writeToFile:[filters stringByAppendingPathComponent:@"easylist.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"||plain.example^\n/a|b/\n"
            writeToFile:[filters stringByAppendingPathComponent:@"ublock-filters.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        browser_adblock *adblock = [[browser_adblock alloc] init_with_store:store];
        check(adblock.enabled, "switch: on by default");
        check(adblock.lists.count >= 9, "lists: the defaults are listed");
        browser_filter_list *easylist = list_named(adblock, @"easylist");
        browser_filter_list *ublock   = list_named(adblock, @"ublock-filters");
        browser_filter_list *privacy  = list_named(adblock, @"easyprivacy");
        check(easylist.enabled && ublock.enabled && !privacy.enabled, "lists: the setting chose which are on");
        check(easylist.updated != nil && privacy.updated == nil, "lists: cached text has a date");
        [adblock start];
        check(wait_for_status(easylist, @"ready", 30), "compile: easylist ready");
        check(easylist.rules == 6 && easylist.skipped == 0, "compile: 3 network + 2 exceptions ($document in both lists) + 2 cosmetic... counted as 6 rules");
        if (easylist.rules != 6) printf("     rules=%lu skipped=%lu status=%s\n", (unsigned long)easylist.rules, (unsigned long)easylist.skipped, easylist.status.UTF8String);
        check(wait_for_status(ublock, @"ready", 30), "compile: a list WebKit refused is retried without its regex rules");
        check(ublock.rules == 1, "compile: the retry kept the plain rule");
        check(privacy.updated == nil && ![privacy.status hasPrefix:@"compiling"], "compile: an off list is left alone");
        NSString *stamp = [filters stringByAppendingPathComponent:@"easylist.stamp"];
        check([NSFileManager.defaultManager fileExistsAtPath:stamp], "stamp: written");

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
        check(list_named(adblock, custom.ident) == nil, "custom: removed");
        [adblock set_list:@"easylist" enabled:NO];
        check(!easylist.enabled && [easylist.status isEqualToString:@"off"], "list: switched off");
        [adblock set_list:@"easylist" enabled:YES];
        check(wait_for_status(easylist, @"ready", 30), "list: switched on, found compiled");

        /* The user's choices on a site.  EasyList blocks ads.example;
         * nothing blocks other.example. */
        NSString *a = @"https://ads.example/a.png", *b = @"https://ads.example/b.png";
        NSString *odd = @"https://ads.example/x(1)+[2]$.png";
        check([browser_adblock_item([NSURL URLWithString:@"HTTPS://user:pw@Ads.Example/a.png?cb=1#top"]) isEqualToString:a],
              "choices: an item is the address without query, fragment or login");
        NSString *both = [@[a, b] componentsJoinedByString:@","];
        check([blocked_on_site(adblock) isEqualToString:both], "choices: the lists block both ads.example items and let other.example through");
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        check(adblock.busy, "choices: an allow recompiles the filter lists");
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"], "choices: the lists recompiled");
        NSString *stamp_text = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:NULL];
        NSArray<NSString *> *stamp_lines = [stamp_text componentsSeparatedByString:@"\n"];
        check(stamp_lines.count == 3 && ![stamp_lines[2] isEqualToString:@"0"], "choices: the stamp records the allows compiled in");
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
        check([[stamp_text componentsSeparatedByString:@"\n"].lastObject isEqualToString:@"0"], "choices: the stamp records no allows");

        /* A second blocker finds the compiled rules through the stamp. */
        browser_adblock *again = [[browser_adblock alloc] init_with_store:store];
        [again start];
        browser_filter_list *easylist2 = list_named(again, @"easylist");
        check(wait_for_status(easylist2, @"ready", 30) && easylist2.rules == 6, "restart: compiled rules reused, counts kept");

        /* Changed back while the lists recompile: the recompile stops and
         * the lists keep the rules they had, whether none had finished or
         * one had and was put in force. */
        NSArray *in_force = [adblock rule_lists_for_host:@"other.example"];
        NSString *easylist_status = easylist.status, *ublock_status = ublock.status;
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        check(adblock.busy && adblock.compile_lists_left == 2, "abort: an allow starts both lists recompiling");
        [adblock set_item:a allowed:NO on_site:@"site.example"];
        check(!adblock.busy && adblock.compile_lists_left == 0 && [adblock allowed_items_on_site:@"site.example"].count == 0
              && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && [easylist.status isEqualToString:easylist_status] && [ublock.status isEqualToString:ublock_status],
              "abort: ticking it again at once stops the recompile; the same rules stay in force");
        check_spin(2.0);   /* WebKit hands back the compile it could not stop */
        check(!adblock.busy && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && [easylist.status isEqualToString:@"ready"] && [blocked_on_site(adblock) isEqualToString:both],
              "abort: the dropped compile's result is ignored when it arrives");
        /* Changed back the moment the first list's new rules go into
         * force, from the blocker's own notice of them. */
        __block BOOL first_in_force = NO, reverted = NO;
        id observer = [NSNotificationCenter.defaultCenter addObserverForName:browser_adblock_changed object:adblock queue:nil
                                                                  usingBlock:^(NSNotification *note) {
            if (reverted || ![note.userInfo[browser_adblock_rules_key] boolValue] || adblock.compile_lists_left != 1) {
                return;
            }
            reverted = YES;
            first_in_force = ![[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force];
            [adblock set_item:a allowed:NO on_site:@"site.example"];
        }];
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        check(check_wait(^int { return reverted; }, 30) && first_in_force, "abort: one list of two recompiled and in force");
        [NSNotificationCenter.defaultCenter removeObserver:observer];
        check(!adblock.busy && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force]
              && [easylist.status isEqualToString:easylist_status] && [ublock.status isEqualToString:ublock_status]
              && [blocked_on_site(adblock) isEqualToString:both],
              "abort: changed back then, the finished list's old rules are put back");
        check_spin(2.0);
        check(!adblock.busy && [[adblock rule_lists_for_host:@"other.example"] isEqualToArray:in_force],
              "abort: and stay when the dropped compile's result arrives");
        check(![NSFileManager.defaultManager fileExistsAtPath:stamp], "abort: easylist's stamp is gone, its stored rules being the dropped ones");
        browser_adblock *after_abort = [[browser_adblock alloc] init_with_store:store];
        [after_abort start];
        browser_filter_list *easylist3 = list_named(after_abort, @"easylist");
        check(wait_for_status(easylist3, @"ready", 30) && easylist3.rules == 6 && [NSFileManager.defaultManager fileExistsAtPath:stamp],
              "abort: the next start compiles that list afresh");
        check_wait(^int { return !after_abort.busy; }, 30);
        stamp_text = [NSString stringWithContentsOfFile:stamp encoding:NSUTF8StringEncoding error:NULL];
        check([[stamp_text componentsSeparatedByString:@"\n"].lastObject isEqualToString:@"0"], "abort: compiled with no allows");

        /* A list compiling for another reason (here its stamp is gone, so
         * switching it on compiles it) when an item is allowed and then
         * handed back: it started with the allows that stand again, so the
         * abort leaves it to finish and queues nothing more. */
        [NSFileManager.defaultManager removeItemAtPath:stamp error:NULL];
        [adblock set_list:@"easylist" enabled:NO];
        [adblock set_list:@"easylist" enabled:YES];
        check(adblock.busy && adblock.compile_lists_left == 1, "abort: a list compiling for its own reason");
        [adblock set_item:a allowed:YES on_site:@"site.example"];
        [adblock set_item:a allowed:NO on_site:@"site.example"];
        check(adblock.busy && adblock.compile_lists_left == 1,
              "abort: changed back at once, that list still compiles and nothing more is queued");
        check(wait_idle(adblock) && [easylist.status isEqualToString:@"ready"] && [blocked_on_site(adblock) isEqualToString:both],
              "abort: it finishes with the rules as they stand");
        browser_store_close(store);
    }
    return check_result();
}
