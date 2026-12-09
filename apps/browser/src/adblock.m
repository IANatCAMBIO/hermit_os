/*
 * adblock.m — see adblock.h.
 */

#import "adblock.h"
#import "ui_util.h"
#import "look.h"

#include "browser_paths.h"
#include "filter_list.h"

#include <sys/stat.h>

NSNotificationName const browser_adblock_changed = @"browser_adblock_changed";
NSString *const browser_adblock_rules_key = @"rules";

/* uBlock Origin's default list set (its assets.json, group "default" plus
 * the ads, privacy and malware lists it turns on), and the lists it offers
 * but leaves off.  The ident is the file and rule-list name.              */
typedef struct {
    const char *ident;
    const char *title;
    const char *url;
    int         default_on;
} default_list_t;

static const default_list_t default_lists[] = {
    { "ublock-filters",  "uBlock filters – Ads",
      "https://ublockorigin.github.io/uAssets/filters/filters.txt", 1 },
    { "ublock-badware",  "uBlock filters – Badware risks",
      "https://ublockorigin.github.io/uAssets/filters/badware.txt", 1 },
    { "ublock-privacy",  "uBlock filters – Privacy",
      "https://ublockorigin.github.io/uAssets/filters/privacy.txt", 1 },
    { "ublock-unbreak",  "uBlock filters – Unbreak",
      "https://ublockorigin.github.io/uAssets/filters/unbreak.txt", 1 },
    { "ublock-quick-fixes", "uBlock filters – Quick fixes",
      "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt", 1 },
    { "easylist",        "EasyList",
      "https://ublockorigin.github.io/uAssets/thirdparties/easylist.txt", 1 },
    { "easyprivacy",     "EasyPrivacy",
      "https://ublockorigin.github.io/uAssets/thirdparties/easyprivacy.txt", 1 },
    { "peter-lowe",      "Peter Lowe’s Ad and tracking server list",
      "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext", 1 },
    /* uBlock turns this one on; here it is off: its hundreds of thousands
     * of full-URL rules compile to ~150 MB of WebKit bytecode, mapped by
     * the network process for every request.                               */
    { "urlhaus",         "Online Malicious URL Blocklist",
      "https://malware-filter.gitlab.io/urlhaus-filter/urlhaus-filter-vivaldi-online.txt", 0 },
    { "adguard-generic", "AdGuard – Ads",
      "https://filters.adtidy.org/extension/ublock/filters/2_without_easylist.txt", 0 },
    { "adguard-mobile",  "AdGuard – Mobile Ads",
      "https://filters.adtidy.org/extension/ublock/filters/11.txt", 0 },
    { "block-lan",       "Block Outsider Intrusion into LAN",
      "https://ublockorigin.github.io/uAssets/filters/lan-block.txt", 0 },
    { "curben-phishing", "Phishing URL Blocklist",
      "https://malware-filter.gitlab.io/phishing-filter/phishing-filter.txt", 0 },
};
#define DEFAULT_LIST_COUNT (sizeof default_lists / sizeof default_lists[0])

/* The setting holding the user's custom lists: one per line,
 * "ident\ttitle\turl".                                                     */
#define SETTING_CUSTOM_LISTS "browser_lists_custom"

/* The settings holding the user's choices per site, one per line: the
 * items allowed, "site\titem" (browser_adblock_item), and the elements
 * hidden, "site\tselector".                                                 */
#define SETTING_SITE_ALLOWED "browser_site_allowed"
#define SETTING_SITE_HIDDEN  "browser_site_hidden"

/* The two rule lists a filter list compiles to.                            */
static NSString *const net_suffix = @".net";
static NSString *const cos_suffix = @".cos";

/* The user list's name: its hidden elements, cos_suffix after it.  No
 * filter list's ident can be it (custom ones start "custom-").             */
static NSString *const user_ident = @"browser-user";

@implementation browser_filter_list
@end

/*
 * browser_adblock_item — see adblock.h.
 */
NSString *
browser_adblock_item(NSURL *url)
{
    NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    if (parts.host.length == 0) {
        return url.absoluteString ?: @"";
    }
    parts.scheme   = parts.scheme.lowercaseString;
    parts.host     = parts.host.lowercaseString;
    parts.query    = nil;
    parts.fragment = nil;
    parts.user     = nil;
    parts.password = nil;
    return parts.string ?: url.absoluteString ?: @"";
}

/* What is compiled and in force for one list.                               */
@interface compiled_list : NSObject
@property (nonatomic, strong) WKContentRuleList *network;
@property (nonatomic, strong) WKContentRuleList *cosmetic;    /* may be nil */
@end
@implementation compiled_list
@end

/* A conversion waiting its turn in compile_queue.                           */
@interface compile_job : NSObject
@property (nonatomic, copy)   NSString *ident;            /* its list's               */
@property (nonatomic, assign) unsigned long long weight;  /* its text's bytes          */
@property (nonatomic, assign) BOOL for_allows;            /* queued by an allow change */
@property (nonatomic, copy)   dispatch_block_t run;
@end
@implementation compile_job
@end

/* What a list had in force before an allow change recompiled it, for
 * abort_allow_recompile to put back.                                        */
@interface list_before : NSObject
@property (nonatomic, strong) compiled_list *in_force;    /* nil for none */
@property (nonatomic, assign) NSUInteger rules;
@property (nonatomic, assign) NSUInteger skipped;
@property (nonatomic, copy)   NSString *status;
@end
@implementation list_before
@end

@interface browser_adblock ()
@property (nonatomic, assign) browser_store *store;
@property (nonatomic, strong) NSMutableArray<browser_filter_list *> *all_lists;
@property (nonatomic, strong) NSMutableDictionary<NSString *, compiled_list *> *compiled;
@property (nonatomic, strong) WKContentRuleListStore *rule_store;
@property (nonatomic, copy)   NSString *filters_dir;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableArray<compile_job *> *compile_queue;   /* conversions waiting their turn */
@property (nonatomic, assign) BOOL compiling;
@property (nonatomic, copy)   NSString *running_ident;          /* the running conversion's list, or nil            */
@property (nonatomic, copy)   NSString *running_allows;         /* the allows it carries into its rules              */
@property (nonatomic, assign) BOOL running_for_allows;          /* it was queued by an allow change                  */
@property (nonatomic, assign) NSUInteger compile_generation;    /* a conversion started under an older one is dropped */
@property (nonatomic, assign) NSUInteger jobs_total;            /* conversions queued since the queue was last idle */
@property (nonatomic, assign) NSUInteger jobs_done;             /* of those, finished                               */
@property (nonatomic, assign) unsigned long long weight_total;  /* their texts' bytes, for compile_progress         */
@property (nonatomic, assign) unsigned long long weight_done;
@property (nonatomic, assign) unsigned long long running_weight; /* the running conversion's bytes                  */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *host_blocks;   /* host → blocks_host:, until the store changes */
@property (nonatomic, strong) NSMutableSet<NSString *> *waiting;   /* idents in compile_queue */
/* An allow change's recompile, while it runs: the allows the lists' rules
 * carried before it (nil when none runs), what its lists had in force,
 * and the lists whose compile for it started (and so may have written
 * WebKit's store).  A change back to those allows aborts it.               */
@property (nonatomic, copy)   NSString *batch_allows;
@property (nonatomic, strong) NSMutableDictionary<NSString *, list_before *> *batch_before;
@property (nonatomic, strong) NSMutableSet<NSString *> *batch_started;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *allowed;   /* site → items allowed */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *hidden;   /* site → selectors */
@property (nonatomic, copy)   NSString *allow_rules;            /* the allows as JSON rules, no brackets: appended to every network list */
@property (nonatomic, strong) WKContentRuleList *user_cosmetic; /* the user's hidden elements, or nil  */
@property (nonatomic, assign) NSUInteger user_compiles;         /* user-list compiles in flight        */
@property (nonatomic, assign) NSUInteger user_generation;       /* the latest compile_user_lists       */
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL enabled;
@end

@implementation browser_adblock

/*
 * init_with_store: — see adblock.h.
 */
- (instancetype)
init_with_store:(browser_store *)store
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store     = store;
    _all_lists = [NSMutableArray array];
    _compiled  = [NSMutableDictionary dictionary];
    _compile_queue = [NSMutableArray array];
    _host_blocks   = [NSMutableDictionary dictionary];
    _waiting       = [NSMutableSet set];
    _batch_started = [NSMutableSet set];
    _batch_before  = [NSMutableDictionary dictionary];
    _allowed       = [NSMutableDictionary dictionary];
    _hidden        = [NSMutableDictionary dictionary];

    char *flag = browser_store_setting(store, BROWSER_SETTING_ADBLOCK, "1");
    _enabled = flag != NULL && strcmp(flag, "1") == 0;
    free(flag);

    char *dir = browser_data_subdir(BROWSER_FILTERS_DIR);
    _filters_dir = dir != NULL ? browser_string(dir) : nil;
    free(dir);
    char *rules = browser_data_subdir(BROWSER_RULES_DIR);
    _rule_store = rules != NULL ? [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:browser_string(rules)]]
                                : WKContentRuleListStore.defaultStore;
    free(rules);

    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest = browser_look_filter_timeout;
    _session = [NSURLSession sessionWithConfiguration:config];

    [self load_lists];
    [self load_site_choices];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(store_changed:)
                                               name:browser_store_changed_note object:nil];
    return self;
}

/*
 * dealloc — stop listening.
 */
- (void)
dealloc
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

/*
 * store_changed: — the store changed, maybe a site's choice from another
 * app or window: the per-host answers are stale.
 *
 * Inputs:
 *   note — browser_store_changed_note
 */
- (void)
store_changed:(NSNotification *)note
{
    [self.host_blocks removeAllObjects];
}

/*
 * load_lists — the table of lists: the defaults, then the custom ones from
 * their setting, each with its enabled flag (BROWSER_SETTING_LISTS: unset
 * means the defaults) and the date of its cached text.
 */
- (void)
load_lists
{
    [self.all_lists removeAllObjects];
    char *set = browser_store_setting(self.store, BROWSER_SETTING_LISTS, NULL);
    NSSet<NSString *> *enabled = set != NULL ? [NSSet setWithArray:[@(set) componentsSeparatedByString:@","]] : nil;
    free(set);

    for (size_t i = 0; i < DEFAULT_LIST_COUNT; i++) {
        browser_filter_list *list = [[browser_filter_list alloc] init];
        list.ident      = @(default_lists[i].ident);
        list.title      = @(default_lists[i].title);
        list.url        = @(default_lists[i].url);
        list.default_on = default_lists[i].default_on != 0;
        list.enabled    = enabled != nil ? [enabled containsObject:list.ident] : list.default_on;
        [self.all_lists addObject:list];
    }
    char *custom = browser_store_setting(self.store, SETTING_CUSTOM_LISTS, "");
    for (NSString *line in [@(custom) componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
        if (parts.count != 3 || parts[0].length == 0) {
            continue;
        }
        browser_filter_list *list = [[browser_filter_list alloc] init];
        list.ident   = parts[0];
        list.title   = parts[1];
        list.url     = parts[2];
        list.custom  = YES;
        list.enabled = enabled != nil ? [enabled containsObject:list.ident] : YES;
        [self.all_lists addObject:list];
    }
    free(custom);
    for (browser_filter_list *list in self.all_lists) {
        list.updated = [self text_date:list];
        list.status  = list.updated == nil ? @"not downloaded" : list.enabled ? @"compiling…" : @"off";
    }
}

/*
 * save_lists — write the enabled set and the custom lists back.
 */
- (void)
save_lists
{
    NSMutableArray<NSString *> *on     = [NSMutableArray array];
    NSMutableArray<NSString *> *custom = [NSMutableArray array];
    for (browser_filter_list *list in self.all_lists) {
        if (list.enabled) {
            [on addObject:list.ident];
        }
        if (list.custom) {
            [custom addObject:[NSString stringWithFormat:@"%@\t%@\t%@", list.ident, list.title, list.url]];
        }
    }
    browser_store_set_setting(self.store, BROWSER_SETTING_LISTS, [on componentsJoinedByString:@","].UTF8String, NULL);
    browser_store_set_setting(self.store, SETTING_CUSTOM_LISTS,
                              custom.count > 0 ? [custom componentsJoinedByString:@"\n"].UTF8String : NULL, NULL);
}

/* ── The user's choices per site ────────────────────────────────────────── */

/*
 * setting_lines — a setting's lines split at tabs, those with `fields`
 * fields and none blank.
 *
 * Inputs:
 *   store  — the store
 *   key    — the setting
 *   fields — how many fields a line has
 *
 * Output:
 *   the lines' fields.
 */
static NSArray<NSArray<NSString *> *> *
setting_lines(browser_store *store, const char *key, NSUInteger fields)
{
    NSMutableArray<NSArray<NSString *> *> *lines = [NSMutableArray array];
    char *text = browser_store_setting(store, key, "");
    for (NSString *line in [@(text ?: "") componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *parts = [line componentsSeparatedByString:@"\t"];
        if (parts.count == fields && ![parts containsObject:@""]) {
            [lines addObject:parts];
        }
    }
    free(text);
    return lines;
}

/*
 * save_setting_lines — write lines of tab-separated fields to a setting;
 * none removes it.
 *
 * Inputs:
 *   store — the store
 *   key   — the setting
 *   lines — the lines, each already joined
 */
static void
save_setting_lines(browser_store *store, const char *key, NSArray<NSString *> *lines)
{
    browser_store_set_setting(store, key, lines.count > 0 ? [lines componentsJoinedByString:@"\n"].UTF8String : NULL, NULL);
}

/*
 * site_rule — one content rule for pages of a site (the site and its
 * subdomains) and loads whose URL matches a pattern.
 *
 * Inputs:
 *   filter — the url-filter
 *   site   — the page's host
 *   action — the rule's action
 *
 * Output:
 *   the rule, ready for NSJSONSerialization.
 */
static NSDictionary *
site_rule(NSString *filter, NSString *site, NSDictionary *action)
{
    return @{
        @"trigger": @{ @"url-filter": filter, @"if-domain": @[[@"*" stringByAppendingString:site]] },
        @"action":  action,
    };
}

/*
 * item_filter — the url-filter for every load of one item: its address
 * exactly, with or without a query.  WebKit's patterns are a small regex
 * dialect; every character it gives a meaning is escaped, nothing else
 * (an escape it does not know would fail the whole list's compile, and
 * an allow is compiled into every filter list).
 *
 * Inputs:
 *   item — the item (browser_adblock_item)
 *
 * Output:
 *   the pattern.
 */
static NSString *
item_filter(NSString *item)
{
    NSMutableString *pattern = [NSMutableString stringWithString:@"^"];
    NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@".*+?^$()[]{}|\\"];
    for (NSUInteger i = 0; i < item.length; i++) {
        unichar c = [item characterAtIndex:i];
        if ([special characterIsMember:c]) {
            [pattern appendString:@"\\"];
        }
        [pattern appendFormat:@"%C", c];
    }
    [pattern appendString:@"([?].*)?$"];
    return pattern;
}

/*
 * rules_json — rules as the JSON WebKit compiles.
 *
 * Inputs:
 *   rules — rule dictionaries
 *
 * Output:
 *   the JSON array.
 */
static NSString *
rules_json(NSArray<NSDictionary *> *rules)
{
    NSData *data = [NSJSONSerialization dataWithJSONObject:rules options:0 error:NULL];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"[]";
}

/*
 * with_rules — a list's JSON array with more rules at its end, where an
 * exception reaches every rule before it.
 *
 * Inputs:
 *   json  — the list's array
 *   extra — rules without the brackets ("{…},{…}"); empty for none
 *
 * Output:
 *   the array.
 */
static NSString *
with_rules(NSString *json, NSString *extra)
{
    NSRange close = [json rangeOfString:@"]" options:NSBackwardsSearch];
    if (extra.length == 0 || close.location == NSNotFound) {
        return json;
    }
    NSString *head  = [json substringToIndex:close.location];
    BOOL      empty = [[head stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] hasSuffix:@"["];
    return [NSString stringWithFormat:@"%@%@%@]", head, empty ? @"" : @",", extra];
}

/*
 * rules_fingerprint — a short, stable name for a set of appended rules,
 * kept in a list's stamp so its compiled rules are known to hold them
 * (FNV-1a over the UTF-8).
 *
 * Inputs:
 *   rules — the rules; empty for none
 *
 * Output:
 *   "0" for none, else 16 hex digits.
 */
static NSString *
rules_fingerprint(NSString *rules)
{
    if (rules.length == 0) {
        return @"0";
    }
    uint64_t hash = 1469598103934665603ULL;
    for (const unsigned char *p = (const unsigned char *)rules.UTF8String; *p != '\0'; p++) {
        hash ^= *p;
        hash *= 1099511628211ULL;
    }
    return [NSString stringWithFormat:@"%016llx", (unsigned long long)hash];
}

/*
 * per_site — setting lines of two fields as site → second fields, in the
 * order they were saved.
 *
 * Inputs:
 *   store — the store
 *   key   — the setting
 *
 * Output:
 *   the map.
 */
static NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *
per_site(browser_store *store, const char *key)
{
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *map = [NSMutableDictionary dictionary];
    for (NSArray<NSString *> *parts in setting_lines(store, key, 2)) {
        NSMutableArray<NSString *> *values = map[parts[0]];
        if (values == nil) {
            values = map[parts[0]] = [NSMutableArray array];
        }
        [values addObject:parts[1]];
    }
    return map;
}

/*
 * save_per_site — write a site → values map back as setting lines, sites
 * A to Z, each site's values in their order.
 *
 * Inputs:
 *   store — the store
 *   key   — the setting
 *   map   — the map
 */
static void
save_per_site(browser_store *store, const char *key, NSDictionary<NSString *, NSArray<NSString *> *> *map)
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *site in [map.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        for (NSString *value in map[site]) {
            [lines addObject:[NSString stringWithFormat:@"%@\t%@", site, value]];
        }
    }
    save_setting_lines(store, key, lines);
}

/*
 * load_site_choices — the allowed items and hidden elements from their
 * settings, and the allows as rules.
 */
- (void)
load_site_choices
{
    self.allowed = per_site(self.store, SETTING_SITE_ALLOWED);
    self.hidden  = per_site(self.store, SETTING_SITE_HIDDEN);
    self.allow_rules = [self allows_as_rules];
}

/*
 * save_site_choices — write the allowed items and hidden elements back.
 */
- (void)
save_site_choices
{
    save_per_site(self.store, SETTING_SITE_ALLOWED, self.allowed);
    save_per_site(self.store, SETTING_SITE_HIDDEN, self.hidden);
}

/*
 * allows_as_rules — the allowed items as ignore-previous-rules rules, JSON
 * without the brackets, for with_rules; sites A to Z and each site's
 * items A to Z, so the same choices give the same JSON (and fingerprint).
 *
 * Output:
 *   the rules; empty for none.
 */
- (NSString *)
allows_as_rules
{
    NSMutableArray<NSDictionary *> *rules = [NSMutableArray array];
    for (NSString *site in [self.allowed.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        for (NSString *item in [self.allowed[site] sortedArrayUsingSelector:@selector(compare:)]) {
            [rules addObject:site_rule(item_filter(item), site, @{ @"type": @"ignore-previous-rules" })];
        }
    }
    if (rules.count == 0) {
        return @"";
    }
    NSString *json = rules_json(rules);
    return [json substringWithRange:NSMakeRange(1, json.length - 2)];
}

/*
 * compile_user_list — compile the user list from the hidden elements as
 * they stand, a css-display-none rule per selector (one bad selector then
 * spoils only itself), or drop it when there are none.  Posts
 * browser_adblock_changed when it is in force; a later call supersedes
 * one still compiling.
 */
- (void)
compile_user_list
{
    NSMutableArray<NSDictionary *> *cosmetic = [NSMutableArray array];
    for (NSString *site in [self.hidden.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        for (NSString *selector in self.hidden[site]) {
            [cosmetic addObject:site_rule(@".*", site, @{ @"type": @"css-display-none", @"selector": selector })];
        }
    }
    NSUInteger generation = ++self.user_generation;
    NSString  *ident      = [user_ident stringByAppendingString:cos_suffix];
    if (cosmetic.count == 0) {
        self.user_cosmetic = nil;
        [self.rule_store removeContentRuleListForIdentifier:ident completionHandler:^(NSError *error) {}];
        return;
    }
    self.user_compiles++;
    [self.rule_store compileContentRuleListForIdentifier:ident encodedContentRuleList:rules_json(cosmetic)
                                       completionHandler:^(WKContentRuleList *list, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.user_compiles--;
            if (generation == self.user_generation) {
                if (list == nil) {
                    NSLog(@"[adblock] %@: WebKit refused the user's rules (%@)", ident, error.localizedDescription);
                }
                self.user_cosmetic = list;
            }
            [self publish];
        });
    }];
}

/*
 * recompile_filter_lists — the allows changed: every enabled list with
 * text converts and compiles again, carrying them (convert_now:flags:).
 * A list newly queued joins the allow change's batch, what it has in
 * force kept the first time; one already waiting stays as it was queued
 * (for another reason, it compiles whatever happens).
 */
- (void)
recompile_filter_lists
{
    for (browser_filter_list *list in self.all_lists) {
        if (!list.enabled || list.updated == nil) {
            continue;
        }
        BOOL queued_before = [self.waiting containsObject:list.ident];
        if (!queued_before && self.batch_before[list.ident] == nil) {
            list_before *before = [[list_before alloc] init];
            before.in_force = self.compiled[list.ident];
            before.rules    = list.rules;
            before.skipped  = list.skipped;
            before.status   = list.status;
            self.batch_before[list.ident] = before;
        }
        [self convert_and_compile:list for_allows:YES];
    }
    [self publish_status];
}

/*
 * abort_allow_recompile — the allows are back to what the lists' rules
 * carried before the change being compiled: the conversions it queued
 * leave the queue, its running one's result is dropped when WebKit hands
 * it back (WebKit cannot stop a compile), and each list keeps or gets back
 * the rules it had in force.  A list whose compile for the change started
 * loses its stamp, since WebKit's store may now hold the dropped rules:
 * the next start compiles it afresh.  Conversions queued for other
 * reasons stay; one running is queued again only if it carries the
 * dropped allows.
 */
- (void)
abort_allow_recompile
{
    /* Copies: compile_done below ends the batch when nothing is left. */
    NSDictionary<NSString *, list_before *> *befores = [self.batch_before copy];
    NSSet<NSString *> *started = [self.batch_started copy];
    [self end_allow_batch];

    NSMutableArray<compile_job *> *kept = [NSMutableArray array];
    for (compile_job *job in self.compile_queue) {
        if (job.for_allows) {
            [self.waiting removeObject:job.ident];
            self.jobs_total--;
            self.weight_total -= job.weight;
        } else {
            [kept addObject:job];
        }
    }
    [self.compile_queue setArray:kept];

    NSString *running = self.compiling ? self.running_ident : nil;
    if (running != nil && self.running_for_allows) {
        self.compile_generation++;   /* its callbacks find themselves superseded and return */
        running = nil;
        /* Counted now: the next kept conversion may start while WebKit
         * finishes the dropped one, two at once only in that rare case. */
        [self compile_done];
    }
    for (NSString *ident in befores) {
        browser_filter_list *list = [self list_with_ident:ident];
        if (list == nil || [ident isEqualToString:running]) {
            continue;   /* gone, or compiling for another reason and reporting for itself */
        }
        list_before *before = befores[ident];
        if (before.in_force != nil) {
            self.compiled[ident] = before.in_force;
        } else {
            [self.compiled removeObjectForKey:ident];
        }
        list.rules   = before.rules;
        list.skipped = before.skipped;
        list.status  = before.status;
        if ([started containsObject:ident]) {
            [NSFileManager.defaultManager removeItemAtPath:[self stamp_path:list] error:NULL];
        }
    }
    if (running != nil && ![self.running_allows isEqualToString:self.allow_rules]) {
        /* Started for another reason after the change, so with the dropped allows in its rules: again, with these. */
        [self convert_and_compile:[self list_with_ident:running] for_allows:NO];
    }
    if (!self.compiling && self.compile_queue.count == 0) {
        self.jobs_total = self.jobs_done = 0;
        self.weight_total = self.weight_done = 0;
    }
    [self publish];
}

/*
 * end_allow_batch — no allow change is being compiled any more.
 */
- (void)
end_allow_batch
{
    self.batch_allows = nil;
    [self.batch_before removeAllObjects];
    [self.batch_started removeAllObjects];
}

/* ── Files ──────────────────────────────────────────────────────────────── */

/*
 * text_path: — where a list's downloaded text is kept.
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   the path, or nil without a data directory.
 */
- (NSString *)
text_path:(browser_filter_list *)list
{
    return [self.filters_dir stringByAppendingPathComponent:[list.ident stringByAppendingPathExtension:@"txt"]];
}

/*
 * stamp_path: — the file recording what was compiled from the text: its
 * size and mtime, the rule and skipped counts, and the fingerprint of the
 * allows appended to it (rules_fingerprint).
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   the path.
 */
- (NSString *)
stamp_path:(browser_filter_list *)list
{
    return [self.filters_dir stringByAppendingPathComponent:[list.ident stringByAppendingPathExtension:@"stamp"]];
}

/*
 * text_stat:into: — stat a list's downloaded text.
 *
 * Inputs:
 *   list — the list
 *   st   — filled in on success
 *
 * Output:
 *   YES when the text exists, NO without it or a data directory.
 */
- (BOOL)
text_stat:(browser_filter_list *)list into:(struct stat *)st
{
    return self.filters_dir != nil && stat([self text_path:list].fileSystemRepresentation, st) == 0;
}

/*
 * text_date: — when a list's text was downloaded (its mtime).
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   the date, or nil when there is no text.
 */
- (NSDate *)
text_date:(browser_filter_list *)list
{
    struct stat st;
    if (![self text_stat:list into:&st]) {
        return nil;
    }
    return [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)st.st_mtime];
}

/*
 * text_stamp: — the stamp the current text would carry: "size mtime".
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   the stamp, or nil when there is no text.
 */
- (NSString *)
text_stamp:(browser_filter_list *)list
{
    struct stat st;
    if (![self text_stat:list into:&st]) {
        return nil;
    }
    return [NSString stringWithFormat:@"%lld %lld", (long long)st.st_size, (long long)st.st_mtime];
}

/* ── Compiling ──────────────────────────────────────────────────────────── */

/*
 * publish — the rule lists tabs should hold changed: every tab re-applies
 * (and Settings redraws).
 */
- (void)
publish
{
    [self notify:YES];
}

/*
 * publish_status — only a list's status line changed: Settings redraws,
 * tabs keep what they hold.
 */
- (void)
publish_status
{
    [self notify:NO];
}

/*
 * notify: — post browser_adblock_changed.
 *
 * Inputs:
 *   rules — whether the rule lists changed (browser_adblock_rules_key)
 */
- (void)
notify:(BOOL)rules
{
    [NSNotificationCenter.defaultCenter postNotificationName:browser_adblock_changed object:self
                                                    userInfo:@{ browser_adblock_rules_key: @(rules) }];
}

/*
 * compile:json:suffix:then: — hand one JSON rule list to WebKit.
 *
 * Inputs:
 *   list   — the filter list
 *   json   — the rules
 *   suffix — net_suffix or cos_suffix
 *   then   — called on the main thread with the result (nil and the error
 *            when WebKit refused the list)
 */
- (void)
compile:(browser_filter_list *)list json:(NSString *)json suffix:(NSString *)suffix
   then:(void (^)(WKContentRuleList *rules, NSError *error))then
{
    [self.rule_store compileContentRuleListForIdentifier:[list.ident stringByAppendingString:suffix]
                                  encodedContentRuleList:json
                                       completionHandler:^(WKContentRuleList *rules, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ then(rules, error); });
    }];
}

/*
 * next_compile — start the next waiting conversion, if none is running.
 * Lists compile ONE AT A TIME: WebKit compiles a list in this process, and
 * a big one takes hundreds of megabytes while it does; nine at once took
 * the app close to a gigabyte.
 */
- (void)
next_compile
{
    if (self.compiling || self.compile_queue.count == 0) {
        return;
    }
    self.compiling = YES;
    compile_job *job = self.compile_queue.firstObject;
    [self.compile_queue removeObjectAtIndex:0];
    self.running_ident      = job.ident;
    self.running_for_allows = job.for_allows;
    if (job.for_allows) {
        [self.batch_started addObject:job.ident];
    }
    job.run();
}

/*
 * compile_done — a conversion finished (however): it counts as done for
 * compile_progress, and the next may start; with none left, an allow
 * change's batch is over.
 */
- (void)
compile_done
{
    self.compiling = NO;
    self.running_ident      = nil;
    self.running_allows     = nil;
    self.running_for_allows = NO;
    self.jobs_done++;
    self.weight_done += self.running_weight;
    self.running_weight = 0;
    [self next_compile];
    if (!self.compiling && self.compile_queue.count == 0) {
        [self end_allow_batch];
    }
}

/*
 * wanted: — whether a list's compile result is still wanted: the list is
 * still one of ours and still on.  A list removed or switched off while it
 * compiled must not come back as "ready" with rules on disk.
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   YES to keep the result.
 */
- (BOOL)
wanted:(browser_filter_list *)list
{
    return list.enabled && [self list_with_ident:list.ident] == list;
}

/*
 * adopt_text — an NSString over malloc'd UTF-8, which it frees.
 *
 * Inputs:
 *   text — the bytes, NUL-terminated; the string owns them from here
 *
 * Output:
 *   the string, or nil for NULL or bytes that are not UTF-8 (then freed).
 */
static NSString *
adopt_text(char *text)
{
    if (text == NULL) {
        return nil;
    }
    NSString *string = [[NSString alloc] initWithBytesNoCopy:text length:strlen(text) encoding:NSUTF8StringEncoding
                                                freeWhenDone:YES];
    if (string == nil) {
        free(text);
    }
    return string;
}

/*
 * convert_and_compile:for_allows: — queue a list for conversion (next_compile).
 * When its turn comes: read its text, convert it on a background queue,
 * compile both rule lists, record the stamp and put the result in force.  A network list WebKit refuses is converted once more
 * without its regex rules (WebKit's regex dialect is narrower than any
 * list of what it accepts) before the list is given up; a cosmetic list
 * WebKit refuses (one selector it will not parse) is dropped and the
 * network list kept, the status saying so.
 *
 * Inputs:
 *   list       — the list, with text on disk
 *   for_allows — an allow change queued it (abort_allow_recompile drops it)
 */
- (void)
convert_and_compile:(browser_filter_list *)list for_allows:(BOOL)for_allows
{
    if ([self.waiting containsObject:list.ident]) {
        return;   /* already waiting: it converts what stands when its turn comes */
    }
    if (!self.compiling && self.compile_queue.count == 0) {
        self.jobs_total = self.jobs_done = 0;
        self.weight_total = self.weight_done = 0;
    }
    struct stat st;
    unsigned long long weight = [self text_stat:list into:&st] && st.st_size > 0 ? (unsigned long long)st.st_size : 1;
    self.jobs_total++;
    self.weight_total += weight;
    list.status = @"waiting to compile…";
    [self.waiting addObject:list.ident];
    __weak browser_adblock *weak_self = self;
    compile_job *job = [[compile_job alloc] init];
    job.ident  = list.ident;
    job.weight     = weight;
    job.for_allows = for_allows;
    job.run        = ^{
        weak_self.running_weight = weight;
        [weak_self.waiting removeObject:list.ident];
        [weak_self convert_now:list flags:0];
    };
    [self.compile_queue addObject:job];
    [self next_compile];
}

/*
 * convert_now:flags: — the conversion itself (see convert_and_compile:for_allows:).
 *
 * Inputs:
 *   list  — the list
 *   flags — filter_list_convert's
 */
- (void)
convert_now:(browser_filter_list *)list flags:(unsigned)flags
{
    NSString *path   = [self text_path:list];
    NSString *stamp  = [self text_stamp:list];
    NSString *allows = self.allow_rules;
    NSUInteger generation = self.compile_generation;
    self.running_allows = allows;
    list.status = @"compiling…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        size_t len  = 0;
        char  *text = browser_read_file(path.fileSystemRepresentation, &len);
        filter_output out;
        int rc = text != NULL ? filter_list_convert(text, len, flags, &out) : -1;
        free(text);
        /* The JSON is megabytes: the strings take the converter's buffers
         * over rather than copy them. */
        NSString *net = rc == 0 ? with_rules(adopt_text(out.network_json), allows) : nil;
        NSString *cos = rc == 0 ? adopt_text(out.cosmetic_json) : nil;
        filter_stats stats = rc == 0 ? out.stats : (filter_stats){ 0 };
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.compile_generation) {
                return;   /* aborted (abort_allow_recompile): already counted done */
            }
            if (![self wanted:list]) {
                [self compile_done];
                return;
            }
            if (net == nil || cos == nil) {
                list.status = @"could not read the list";
                [self publish_status];
                [self compile_done];
                return;
            }
            [self compile:list json:net suffix:net_suffix then:^(WKContentRuleList *network, NSError *error) {
                if (generation != self.compile_generation) {
                    return;   /* aborted (abort_allow_recompile): already counted done */
                }
                if (![self wanted:list]) {
                    [self compile_done];
                    return;
                }
                if (network == nil && !(flags & FILTER_NO_REGEX_RULES)) {
                    NSLog(@"[adblock] %@: WebKit refused the list (%@); retrying without its regex rules",
                          list.ident, error.localizedDescription);
                    [self convert_now:list flags:flags | FILTER_NO_REGEX_RULES];
                    return;
                }
                if (network == nil) {
                    list.status = [NSString stringWithFormat:@"rejected by WebKit: %@", error.localizedDescription];
                    [self.compiled removeObjectForKey:list.ident];
                    [self compile_done];
                    [self publish];
                    return;
                }
                [self compile:list json:cos suffix:cos_suffix then:^(WKContentRuleList *cosmetic, NSError *cos_error) {
                    if (generation != self.compile_generation) {
                        return;   /* aborted (abort_allow_recompile): already counted done */
                    }
                    if (![self wanted:list]) {
                        [self compile_done];
                        return;
                    }
                    compiled_list *done = [[compiled_list alloc] init];
                    done.network  = network;
                    done.cosmetic = cosmetic;
                    self.compiled[list.ident] = done;
                    list.rules   = stats.network + stats.exceptions + (cosmetic != nil ? stats.cosmetic : 0);
                    list.skipped = stats.skipped;
                    list.status  = cosmetic != nil ? @"ready"
                                 : [NSString stringWithFormat:@"ready (hiding rules rejected: %@)", cos_error.localizedDescription];
                    NSString *record = [NSString stringWithFormat:@"%@\n%lu %lu %d\n%@", stamp,
                                        (unsigned long)list.rules, (unsigned long)list.skipped, cosmetic != nil,
                                        rules_fingerprint(allows)];
                    browser_write_file([self stamp_path:list].fileSystemRepresentation, record.UTF8String,
                                       strlen(record.UTF8String));
                    [self compile_done];   /* first, so busy is right when tabs hear of it */
                    [self publish];
                }];
            }];
        });
    });
}

/*
 * load_compiled: — put a list in force from WebKit's store when its stamp
 * says the compiled rules are the text's with the allows as they stand;
 * otherwise convert and compile.
 *
 * Inputs:
 *   list — an enabled list with text on disk
 */
- (void)
load_compiled:(browser_filter_list *)list
{
    NSString *stamp  = [self text_stamp:list];
    NSString *record = [NSString stringWithContentsOfFile:[self stamp_path:list] encoding:NSUTF8StringEncoding error:NULL];
    NSArray<NSString *> *lines = [record componentsSeparatedByString:@"\n"];
    NSString *allows = lines.count >= 3 ? lines[2] : @"0";   /* a stamp from before the allows has none */
    if (stamp == nil || lines.count < 2 || ![lines[0] isEqualToString:stamp]
        || ![allows isEqualToString:rules_fingerprint(self.allow_rules)]) {
        [self convert_and_compile:list for_allows:NO];
        return;
    }
    NSArray<NSString *> *counts = [lines[1] componentsSeparatedByString:@" "];
    BOOL had_cosmetic = counts.count >= 3 && [counts[2] isEqualToString:@"1"];
    [self.rule_store lookUpContentRuleListForIdentifier:[list.ident stringByAppendingString:net_suffix]
                                      completionHandler:^(WKContentRuleList *network, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![self wanted:list]) {
                return;
            }
            if (network == nil) {
                [self convert_and_compile:list for_allows:NO];
                return;
            }
            void (^finish)(WKContentRuleList *) = ^(WKContentRuleList *cosmetic) {
                if (![self wanted:list]) {
                    return;
                }
                compiled_list *done = [[compiled_list alloc] init];
                done.network  = network;
                done.cosmetic = cosmetic;
                self.compiled[list.ident] = done;
                list.rules   = (NSUInteger)[counts[0] integerValue];
                list.skipped = counts.count >= 2 ? (NSUInteger)[counts[1] integerValue] : 0;
                list.status  = @"ready";
                [self publish];
            };
            if (!had_cosmetic) {
                finish(nil);
                return;
            }
            [self.rule_store lookUpContentRuleListForIdentifier:[list.ident stringByAppendingString:cos_suffix]
                                              completionHandler:^(WKContentRuleList *cosmetic, NSError *cos_error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (cosmetic == nil) {
                        [self convert_and_compile:list for_allows:NO];
                    } else {
                        finish(cosmetic);
                    }
                });
            }];
        });
    }];
}

/*
 * download: — fetch a list's text; when it arrives, store it and compile.
 *
 * Inputs:
 *   list — the list
 */
- (void)
download:(browser_filter_list *)list
{
    NSURL *url = [NSURL URLWithString:list.url];
    if (url == nil || self.filters_dir == nil) {
        list.status = @"no URL";
        return;
    }
    list.status = @"downloading…";
    NSString *path   = [self text_path:list];
    NSString *before = [self text_stamp:list];
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = browser_http_status(response);
        BOOL got  = error == nil && data.length > 0 && code >= 200 && code < 300;
        /* The same bytes as last time (lists change a few lines a day, and
         * not every day): only the text's date moves, and the stamp with
         * it (restamp:from:), so the compiled rules stay good as they are. */
        BOOL same = got && [data isEqualToData:[NSData dataWithContentsOfFile:path]];
        BOOL ok   = got && (same ? [NSFileManager.defaultManager setAttributes:@{ NSFileModificationDate: NSDate.date }
                                                                   ofItemAtPath:path error:NULL]
                                 : browser_write_file(path.fileSystemRepresentation, data.bytes, data.length) == 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                list.status = error != nil ? [NSString stringWithFormat:@"download failed: %@", error.localizedDescription]
                            : [NSString stringWithFormat:@"download failed (HTTP %ld)", (long)code];
                [self publish_status];
                return;
            }
            list.updated = [self text_date:list];
            if (same) {
                [self restamp:list from:before];
            }
            if (!list.enabled) {
                list.status = @"off";
                [self publish_status];
            } else if (same && self.compiled[list.ident] != nil) {
                list.status = @"ready";
                [self publish_status];
            } else if (same && ![list.status isEqualToString:@"downloading…"]) {
                [self publish_status];               /* a compile or lookup of it is under way */
            } else {
                [self convert_and_compile:list for_allows:NO];
            }
        });
    }];
    [task resume];
}

/*
 * restamp:from: — the text was touched, not changed: a stamp that recorded
 * the old text records the new, so load_compiled still finds the rules
 * current.
 *
 * Inputs:
 *   list   — the list
 *   before — the stamp the text carried before (text_stamp:), or nil
 */
- (void)
restamp:(browser_filter_list *)list from:(NSString *)before
{
    NSString *record = [NSString stringWithContentsOfFile:[self stamp_path:list] encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray<NSString *> *lines = [[record componentsSeparatedByString:@"\n"] mutableCopy];
    NSString *now = [self text_stamp:list];
    if (before == nil || now == nil || lines.count < 2 || ![lines[0] isEqualToString:before]) {
        return;
    }
    lines[0] = now;
    NSString *updated = [lines componentsJoinedByString:@"\n"];
    browser_write_file([self stamp_path:list].fileSystemRepresentation, updated.UTF8String, strlen(updated.UTF8String));
}

/* ── The public interface ───────────────────────────────────────────────── */

/*
 * lists — see adblock.h.
 */
- (NSArray<browser_filter_list *> *)
lists
{
    return self.all_lists;
}

/*
 * start — see adblock.h.
 */
- (void)
start
{
    if (self.started) {
        return;
    }
    self.started = YES;
    [self compile_user_list];
    NSDate *stale = [NSDate dateWithTimeIntervalSinceNow:-browser_look_filter_max_age];
    for (browser_filter_list *list in self.all_lists) {
        if (!list.enabled) {
            continue;
        }
        if (list.updated == nil) {
            [self download:list];
        } else {
            [self load_compiled:list];
            if ([list.updated compare:stale] == NSOrderedAscending) {
                [self download:list];
            }
        }
    }
}

/*
 * set_enabled: — see adblock.h.
 */
- (void)
set_enabled:(BOOL)on
{
    self.enabled = on;
    browser_store_set_setting(self.store, BROWSER_SETTING_ADBLOCK, on ? "1" : "0", NULL);
    [self publish];
}

/*
 * list_with_ident: — a list by name.
 *
 * Inputs:
 *   ident — the name
 *
 * Output:
 *   the list, or nil.
 */
- (browser_filter_list *)
list_with_ident:(NSString *)ident
{
    for (browser_filter_list *list in self.all_lists) {
        if ([list.ident isEqualToString:ident]) {
            return list;
        }
    }
    return nil;
}

/*
 * set_list:enabled: — see adblock.h.
 */
- (void)
set_list:(NSString *)ident enabled:(BOOL)on
{
    browser_filter_list *list = [self list_with_ident:ident];
    if (list == nil || list.enabled == on) {
        return;
    }
    list.enabled = on;
    [self save_lists];
    if (!on) {
        [self.compiled removeObjectForKey:ident];
        list.status = @"off";
        [self publish];
    } else if (list.updated == nil) {
        [self download:list];
    } else {
        [self load_compiled:list];
    }
}

/*
 * add_list_with_url:title: — see adblock.h.
 */
- (browser_filter_list *)
add_list_with_url:(NSString *)url title:(NSString *)title
{
    NSURL *parsed = [NSURL URLWithString:url];
    if (parsed == nil || parsed.host == nil) {
        return nil;
    }
    for (browser_filter_list *list in self.all_lists) {
        if ([list.url isEqualToString:url]) {
            return nil;
        }
    }
    /* The ident is a file name: the URL's letters and digits, hyphens for
     * the rest, kept unique.                                              */
    NSMutableString *ident = [NSMutableString stringWithString:@"custom-"];
    for (NSUInteger i = 0; i < url.length && ident.length < 60; i++) {
        unichar c = [url characterAtIndex:i];
        [ident appendFormat:@"%c", (c < 128 && isalnum((int)c)) ? (char)tolower((int)c) : '-'];
    }
    NSString *base = ident;
    for (NSUInteger n = 2; [self list_with_ident:ident] != nil; n++) {
        ident = [NSMutableString stringWithFormat:@"%@-%lu", base, (unsigned long)n];
    }
    browser_filter_list *list = [[browser_filter_list alloc] init];
    list.ident   = ident;
    list.title   = title.length > 0 ? title : url;
    list.url     = url;
    list.custom  = YES;
    list.enabled = YES;
    list.status  = @"not downloaded";
    [self.all_lists addObject:list];
    [self save_lists];
    [self download:list];
    return list;
}

/*
 * remove_list: — see adblock.h.
 */
- (void)
remove_list:(NSString *)ident
{
    browser_filter_list *list = [self list_with_ident:ident];
    if (list == nil || !list.custom) {
        return;
    }
    [self.all_lists removeObject:list];
    [self.compiled removeObjectForKey:ident];
    [self save_lists];
    [NSFileManager.defaultManager removeItemAtPath:[self text_path:list] error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:[self stamp_path:list] error:NULL];
    for (NSString *suffix in @[net_suffix, cos_suffix]) {
        [self.rule_store removeContentRuleListForIdentifier:[ident stringByAppendingString:suffix]
                                          completionHandler:^(NSError *error) {}];
    }
    [self publish];
}

/*
 * update_now — see adblock.h.
 */
- (void)
update_now
{
    for (browser_filter_list *list in self.all_lists) {
        if (list.enabled) {
            [self download:list];
        }
    }
}

/*
 * rule_lists_for_host: — see adblock.h.
 */
- (NSArray<WKContentRuleList *> *)
rule_lists_for_host:(NSString *)host
{
    NSMutableArray<WKContentRuleList *> *lists = [NSMutableArray array];
    if (!self.enabled) {
        return lists;
    }
    if ([self blocks_host:host]) {
        for (browser_filter_list *list in self.all_lists) {
            compiled_list *done = list.enabled ? self.compiled[list.ident] : nil;
            if (done == nil) {
                continue;
            }
            [lists addObject:done.network];
            if (done.cosmetic != nil) {
                [lists addObject:done.cosmetic];
            }
        }
    }
    if (self.user_cosmetic != nil) {
        [lists addObject:self.user_cosmetic];
    }
    return lists;
}

/*
 * blocks_host: — see adblock.h.
 */
- (BOOL)
blocks_host:(NSString *)host
{
    if (!self.enabled) {
        return NO;
    }
    if (host.length == 0) {
        return YES;
    }
    NSNumber *known = self.host_blocks[host];
    if (known == nil) {
        int block = 1;
        browser_store_site_block_ads(self.store, host.UTF8String, &block, NULL);
        known = @(block != 0);
        self.host_blocks[host] = known;
    }
    return known.boolValue;
}

/*
 * set_host:blocks: — see adblock.h.
 */
- (void)
set_host:(NSString *)host blocks:(BOOL)blocks
{
    if (host.length == 0) {
        return;
    }
    browser_store_site_set_block_ads(self.store, host.UTF8String, blocks ? 1 : 0, NULL);
    [self.host_blocks removeObjectForKey:host];
    [self publish];
}

/*
 * busy — see adblock.h.
 */
- (BOOL)
busy
{
    return self.compiling || self.compile_queue.count > 0 || self.user_compiles > 0;
}

/*
 * compile_progress — see adblock.h.  Weighted by the lists' text sizes:
 * WebKit's compile time follows a list's size, and EasyList is many times
 * Quick fixes.
 */
- (double)
compile_progress
{
    if (self.jobs_total == 0 || self.jobs_done >= self.jobs_total || self.weight_total == 0) {
        return -1.0;
    }
    return (double)self.weight_done / (double)self.weight_total;
}

/*
 * compile_lists_left — see adblock.h.
 */
- (NSUInteger)
compile_lists_left
{
    return self.jobs_total > self.jobs_done ? self.jobs_total - self.jobs_done : 0;
}

/*
 * allows_item:on_site: — see adblock.h.
 */
- (BOOL)
allows_item:(NSString *)item on_site:(NSString *)site
{
    return item.length > 0 && site.length > 0 && [self.allowed[site] containsObject:item];
}

/*
 * allowed_items_on_site: — see adblock.h.
 */
- (NSArray<NSString *> *)
allowed_items_on_site:(NSString *)site
{
    return site.length > 0 && self.allowed[site] != nil ? [self.allowed[site] copy] : @[];
}

/*
 * set_item:allowed:on_site: — see adblock.h.  The post comes at once as
 * well as when the compiles finish, so whoever waits on one (with busy
 * YES until then) always hears.
 */
- (void)
set_item:(NSString *)item allowed:(BOOL)allowed on_site:(NSString *)site
{
    if (item.length == 0 || site.length == 0 || [self allows_item:item on_site:site] == allowed) {
        [self publish];
        return;
    }
    NSMutableArray<NSString *> *items = self.allowed[site];
    if (allowed) {
        if (items == nil) {
            items = self.allowed[site] = [NSMutableArray array];
        }
        [items addObject:item];
    } else {
        [items removeObject:item];
        if (items.count == 0) {
            [self.allowed removeObjectForKey:site];
        }
    }
    [self save_site_choices];
    NSString *before = self.allow_rules;
    self.allow_rules = [self allows_as_rules];
    if (self.batch_allows != nil && [self.allow_rules isEqualToString:self.batch_allows]) {
        [self abort_allow_recompile];   /* changed back before the lists had compiled the change */
        return;
    }
    if (self.batch_allows == nil) {
        self.batch_allows = before;
    }
    [self recompile_filter_lists];
    [self publish];
}

/*
 * hidden_on_site: — see adblock.h.
 */
- (NSArray<NSString *> *)
hidden_on_site:(NSString *)site
{
    return site.length > 0 && self.hidden[site] != nil ? [self.hidden[site] copy] : @[];
}

/*
 * hide_selector:on_site: — see adblock.h.
 */
- (void)
hide_selector:(NSString *)selector on_site:(NSString *)site
{
    NSString *clean = [[[selector componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "]
                       stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
    clean = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (clean.length == 0 || site.length == 0 || [self.hidden[site] containsObject:clean]) {
        [self publish];
        return;
    }
    NSMutableArray<NSString *> *selectors = self.hidden[site];
    if (selectors == nil) {
        selectors = self.hidden[site] = [NSMutableArray array];
    }
    [selectors addObject:clean];
    [self save_site_choices];
    [self compile_user_list];
    [self publish];
}

/*
 * unhide_all_on_site: — see adblock.h.
 */
- (void)
unhide_all_on_site:(NSString *)site
{
    if (site.length > 0 && self.hidden[site] != nil) {
        [self.hidden removeObjectForKey:site];
        [self save_site_choices];
        [self compile_user_list];
    }
    [self publish];
}

@end
