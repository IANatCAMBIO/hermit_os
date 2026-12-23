/*
 * adblock.m — see adblock.h.
 */

#import "adblock.h"
#import "ui_util.h"
#import "look.h"

#include "browser_paths.h"
#include "filter_list.h"
#include "identity.h"

#include <sys/stat.h>
#include <sys/xattr.h>

NSNotificationName const browser_adblock_changed = @"browser_adblock_changed";
NSNotificationName const browser_adblock_updates_found = @"browser_adblock_updates_found";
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

/* The settings holding the user's choices per site, one per line: the
 * items allowed, "site\titem" (browser_adblock_item), and the elements
 * hidden, "site\tselector".                                                 */
#define SETTING_SITE_ALLOWED "browser_site_allowed"
#define SETTING_SITE_HIDDEN  "browser_site_hidden"

/* The two rule lists the filter lists compile to, as a pair.              */
static NSString *const net_suffix = @".net";
static NSString *const cos_suffix = @".cos";

/* The user list's name: its hidden elements, cos_suffix after it.  No
 * filter list's ident can be it (custom ones start "custom-").             */
static NSString *const user_ident = @"browser-user";

/* The merged rule lists' name: every enabled filter list in one pair,
 * net_suffix and cos_suffix after it.                                      */
static NSString *const merged_ident = @"merged";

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

@interface browser_adblock ()
@property (nonatomic, assign) browser_store *store;
@property (nonatomic, strong) NSMutableArray<browser_filter_list *> *all_lists;
@property (nonatomic, strong) WKContentRuleListStore *rule_store;
@property (nonatomic, copy)   NSString *filters_dir;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *host_blocks;   /* host → blocks_host:, until the store changes */
/* The merge in force: its two halves (either may be nil), what it was
 * made of (merge_key; nil before the first is loaded), the lists in it and
 * their status when not plain "ready".                                     */
@property (nonatomic, strong) WKContentRuleList *merged_network;
@property (nonatomic, strong) WKContentRuleList *merged_cosmetic;
@property (nonatomic, copy)   NSString *in_force_key;
@property (nonatomic, copy)   NSSet<NSString *> *in_force_idents;
@property (nonatomic, copy)   NSString *in_force_note;
/* The merge under way (or the store being read at start): its key, nil
 * when none; its lists; whether it has handed WebKit a compile (and so
 * may have written the store).  A merge started under an older
 * generation is dropped when its callbacks come.                           */
@property (nonatomic, copy)   NSString *running_key;
@property (nonatomic, copy)   NSSet<NSString *> *running_idents;
@property (nonatomic, assign) BOOL running_reached_webkit;
@property (nonatomic, assign) NSUInteger merge_generation;
@property (nonatomic, assign) BOOL merge_pending;               /* another merge once this one is done           */
@property (nonatomic, assign) BOOL merge_deferred;              /* a merge waits for the downloads in flight     */
@property (nonatomic, copy)   NSString *merge_error;            /* the last merge's failure, until the next starts */
@property (nonatomic, assign) NSUInteger downloads;             /* in flight                                     */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *download_status;   /* ident → downloading, its failure, or an update waiting */
@property (nonatomic, assign) NSUInteger checks;                /* launch checks in flight (they are downloads too) */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSData *> *held;   /* ident → newer text a launch check found, until the user answers */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *allowed;   /* site → items allowed */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *hidden;   /* site → selectors */
@property (nonatomic, copy)   NSString *allow_rules;            /* the allows as JSON rules, no brackets: appended to the merged network list */
@property (nonatomic, strong) WKContentRuleList *user_cosmetic; /* the user's hidden elements, or nil  */
@property (nonatomic, assign) NSUInteger user_compiles;         /* user-list compiles in flight        */
@property (nonatomic, assign) NSUInteger user_generation;       /* the latest compile_user_lists       */
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL check_at_launch;
@property (nonatomic, assign) BOOL update_without_asking;
@end

/*
 * setting_on — a "1" / "0" setting's value.
 *
 * Inputs:
 *   store — the store
 *   key   — the setting
 *   def   — its value when unset, "1" or "0"
 *
 * Output:
 *   YES when it is "1".
 */
static BOOL
setting_on(browser_store *store, const char *key, const char *def)
{
    char *value = browser_store_setting(store, key, def);
    BOOL  on    = value != NULL && strcmp(value, "1") == 0;
    free(value);
    return on;
}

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
    _host_blocks     = [NSMutableDictionary dictionary];
    _download_status = [NSMutableDictionary dictionary];
    _held            = [NSMutableDictionary dictionary];
    _allowed         = [NSMutableDictionary dictionary];
    _hidden        = [NSMutableDictionary dictionary];

    _enabled               = setting_on(store, BROWSER_SETTING_ADBLOCK, "1");
    _check_at_launch       = setting_on(store, BROWSER_SETTING_LISTS_CHECK, "1");
    _update_without_asking = setting_on(store, BROWSER_SETTING_LISTS_AUTO, "0");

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
    char *custom = browser_store_setting(self.store, BROWSER_SETTING_LISTS_CUSTOM, "");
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
        list.status  = [self status_for:list];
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
    browser_store_set_setting(self.store, BROWSER_SETTING_LISTS_CUSTOM,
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
 * (an escape it does not know would fail the whole merge's compile).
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
 * merge_inputs — the filter lists a merge is made of now: the enabled ones
 * with text on disk, in the table's order (the order decides only which
 * list a duplicate is counted against).
 *
 * Output:
 *   the lists; empty for none.
 */
- (NSArray<browser_filter_list *> *)
merge_inputs
{
    NSMutableArray<browser_filter_list *> *inputs = [NSMutableArray array];
    for (browser_filter_list *list in self.all_lists) {
        if (list.enabled && [self text_stamp:list] != nil) {
            [inputs addObject:list];
        }
    }
    return inputs;
}

/*
 * key_part:stamp: — one list's part of a merge key.
 *
 * Inputs:
 *   list  — the list
 *   stamp — its text's stamp (text_stamp:)
 *
 * Output:
 *   "ident size mtime".
 */
static NSString *
key_part(browser_filter_list *list, NSString *stamp)
{
    return [NSString stringWithFormat:@"%@ %@", list.ident, stamp];
}

/*
 * merge_key — what a merge made now would be made of, as one line: each
 * input's ident and text stamp, the fingerprint of the allows, then the
 * converter's version, '|'-separated.  Equal keys, equal rules.
 *
 * Output:
 *   the key; "" when there is no input (nothing to compile).
 */
- (NSString *)
merge_key
{
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (browser_filter_list *list in [self merge_inputs]) {
        [parts addObject:key_part(list, [self text_stamp:list])];
    }
    if (parts.count == 0) {
        return @"";
    }
    [parts addObject:[@"allows " stringByAppendingString:rules_fingerprint(self.allow_rules)]];
    [parts addObject:[NSString stringWithFormat:@"converter %d", FILTER_CONVERTER_VERSION]];
    return [parts componentsJoinedByString:@"|"];
}

/*
 * status_for: — the status line a list shows: off; compiling while a
 * merge it is in runs; a download's own news; the merge's error; ready
 * (with the merge's note) once its rules are in force; else waiting or
 * not downloaded.
 *
 * Inputs:
 *   list — the list
 *
 * Output:
 *   the status.
 */
- (NSString *)
status_for:(browser_filter_list *)list
{
    BOOL has_text = list.updated != nil;
    if (!list.enabled) {
        return @"off";
    }
    if (self.running_key != nil && [self.running_idents containsObject:list.ident]) {
        return @"compiling…";
    }
    if (self.download_status[list.ident] != nil) {
        return self.download_status[list.ident];
    }
    if (self.merge_error != nil && has_text) {
        return self.merge_error;
    }
    if ([self.in_force_idents containsObject:list.ident]) {
        return self.in_force_note ?: @"ready";
    }
    return has_text ? @"waiting to compile…" : @"not downloaded";
}

/*
 * refresh_statuses — every list's status line from the state (status_for:).
 */
- (void)
refresh_statuses
{
    for (browser_filter_list *list in self.all_lists) {
        list.status = [self status_for:list];
    }
}

/*
 * merge_stamp_path — the file recording what the compiled merge in
 * WebKit's store was made of: its key, whether it has a cosmetic half, and
 * each input's counts.
 *
 * Output:
 *   the path, or nil without a data directory.
 */
- (NSString *)
merge_stamp_path
{
    return [self.filters_dir stringByAppendingPathComponent:@"merged.stamp"];
}

/*
 * forget_merge_stamp — WebKit's store no longer holds what the stamp
 * says (a dropped merge wrote it, or nothing is compiled): the next start
 * compiles afresh.
 */
- (void)
forget_merge_stamp
{
    [NSFileManager.defaultManager removeItemAtPath:[self merge_stamp_path] error:NULL];
}

/*
 * put_in_force:cosmetic:key:counts:note: — a merge's rule lists become the
 * ones tabs hold, and each list shows its share of them.
 *
 * Inputs:
 *   network  — the network half, or nil for none
 *   cosmetic — the cosmetic half, or nil for none
 *   key      — what they were made of (merge_key)
 *   counts   — ident → @[rules, skipped, duplicates] for each input
 *   note     — the inputs' status when not plain "ready", or nil
 */
- (void)
put_in_force:(WKContentRuleList *)network cosmetic:(WKContentRuleList *)cosmetic key:(NSString *)key
      counts:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)counts note:(NSString *)note
{
    self.merged_network  = network;
    self.merged_cosmetic = cosmetic;
    self.in_force_key    = key;
    self.in_force_idents = [NSSet setWithArray:counts.allKeys];
    self.in_force_note   = note;
    for (browser_filter_list *list in self.all_lists) {
        NSArray<NSNumber *> *c = counts[list.ident];
        list.rules      = c != nil ? c[0].unsignedIntegerValue : 0;
        list.skipped    = c != nil ? c[1].unsignedIntegerValue : 0;
        list.duplicates = c != nil ? c[2].unsignedIntegerValue : 0;
    }
}

/*
 * write_merge_stamp:has_cosmetic:counts: — record what the store now holds.
 *
 * Inputs:
 *   key          — the merge's key
 *   has_cosmetic — whether it has a cosmetic half
 *   counts       — ident → @[rules, skipped, duplicates]
 */
- (void)
write_merge_stamp:(NSString *)key has_cosmetic:(BOOL)has_cosmetic
           counts:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)counts
{
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithObjects:key, has_cosmetic ? @"1" : @"0", nil];
    for (NSString *ident in counts) {
        NSArray<NSNumber *> *c = counts[ident];
        [lines addObject:[NSString stringWithFormat:@"%@ %@ %@ %@", ident, c[0], c[1], c[2]]];
    }
    NSString *record = [lines componentsJoinedByString:@"\n"];
    browser_write_file([self merge_stamp_path].fileSystemRepresentation, record.UTF8String, strlen(record.UTF8String));
}

/*
 * remove_obsolete_rules — take out of WebKit's store and the filters
 * folder what earlier versions kept per filter list (a "<id>.net" and
 * "<id>.cos" rule list and an "<id>.stamp" each), and the merge's
 * cosmetic half when the merge in force has none.
 */
- (void)
remove_obsolete_rules
{
    NSMutableSet<NSString *> *keep = [NSMutableSet setWithObjects:[merged_ident stringByAppendingString:net_suffix],
                                      [user_ident stringByAppendingString:cos_suffix], nil];
    if (self.merged_cosmetic != nil || self.running_key != nil) {
        [keep addObject:[merged_ident stringByAppendingString:cos_suffix]];
    }
    WKContentRuleListStore *store = self.rule_store;
    [store getAvailableContentRuleListIdentifiers:^(NSArray<NSString *> *idents) {
        for (NSString *ident in idents) {
            if (![keep containsObject:ident]) {
                [store removeContentRuleListForIdentifier:ident completionHandler:^(NSError *error) {}];
            }
        }
    }];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.filters_dir error:NULL]) {
        if ([name.pathExtension isEqualToString:@"stamp"] && ![name isEqualToString:@"merged.stamp"]) {
            [NSFileManager.defaultManager removeItemAtPath:[self.filters_dir stringByAppendingPathComponent:name] error:NULL];
        }
    }
}

/*
 * request_merge: — the inputs may have changed: make the merged rule lists
 * match them.  Nothing happens when what is in force already does.  With a
 * merge running, a different key waits for it (merge_pending), and the
 * key in force again (a choice taken back before it was compiled) drops
 * it: WebKit cannot stop a compile, so its result is ignored when it
 * comes, and the stamp goes if it may have written WebKit's store.  A
 * request after a download waits while other downloads are in flight, so
 * a refresh of every list compiles once.
 *
 * Inputs:
 *   after_downloads — YES to wait for the downloads in flight
 */
- (void)
request_merge:(BOOL)after_downloads
{
    if (!self.started) {
        return;   /* start puts the first merge in force */
    }
    if (after_downloads && self.downloads > 0) {
        self.merge_deferred = YES;
        [self refresh_statuses];
        [self publish_status];
        return;
    }
    self.merge_deferred = NO;
    NSString *key = [self merge_key];
    if (self.running_key != nil) {
        if ([key isEqualToString:self.running_key]) {
            self.merge_pending = NO;
        } else if (![key isEqualToString:self.in_force_key]) {
            self.merge_pending = YES;
        } else {
            self.merge_generation++;   /* its callbacks find themselves superseded and return */
            if (self.running_reached_webkit) {
                [self forget_merge_stamp];
            }
            self.running_key   = nil;
            self.merge_pending = NO;
            [self refresh_statuses];
            [self publish];
            return;
        }
        [self refresh_statuses];
        [self publish_status];
        return;
    }
    if ([key isEqualToString:self.in_force_key]) {
        [self refresh_statuses];
        [self publish_status];
        return;
    }
    if (key.length == 0) {
        [self put_in_force:nil cosmetic:nil key:key counts:@{} note:nil];
        [self forget_merge_stamp];
        for (NSString *suffix in @[net_suffix, cos_suffix]) {
            [self.rule_store removeContentRuleListForIdentifier:[merged_ident stringByAppendingString:suffix]
                                              completionHandler:^(NSError *error) {}];
        }
        [self refresh_statuses];
        [self publish];
        return;
    }
    [self start_merge:key flags:0];
}

/*
 * compile_json:suffix:then: — hand one half of the merge to WebKit.
 *
 * Inputs:
 *   json   — the rules; "[]" is not compiled (WebKit refuses an empty
 *            list) and comes back as no list and no error
 *   suffix — net_suffix or cos_suffix
 *   then   — called on the main thread with the result (nil and the error
 *            when WebKit refused the list)
 */
- (void)
compile_json:(NSString *)json suffix:(NSString *)suffix then:(void (^)(WKContentRuleList *rules, NSError *error))then
{
    if ([json isEqualToString:@"[]"]) {
        then(nil, nil);
        return;
    }
    self.running_reached_webkit = YES;
    [self.rule_store compileContentRuleListForIdentifier:[merged_ident stringByAppendingString:suffix]
                                  encodedContentRuleList:json
                                       completionHandler:^(WKContentRuleList *rules, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ then(rules, error); });
    }];
}

/*
 * merge_finished — the running merge is over (however); a merge waiting
 * on it starts.
 */
- (void)
merge_finished
{
    self.running_key = nil;
    if (self.merge_pending) {
        self.merge_pending = NO;
        [self request_merge:NO];
    }
    [self refresh_statuses];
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
 * start_merge:flags: — convert every input into one pair of rule lists on
 * a background queue (filter_converter: duplicates dropped, every list's
 * exceptions after every list's blocks, the allows last), compile both,
 * record the stamp and put them in force.  WebKit compiles ONE merge at a
 * time here: the default set takes about 700 MB of this process for the
 * minute it compiles.  A network half WebKit refuses is converted once more
 * without regex rules (WebKit's regex dialect is narrower than any list of
 * what it accepts) before the merge is given up and what is in force kept;
 * a cosmetic half WebKit refuses is dropped and the network half kept, the
 * status saying so.
 *
 * Inputs:
 *   key   — the inputs' key (merge_key), which must be the inputs' now
 *   flags — filter_converter_new's
 */
- (void)
start_merge:(NSString *)key flags:(unsigned)flags
{
    NSArray<browser_filter_list *> *inputs = [self merge_inputs];
    NSMutableArray<NSString *> *paths  = [NSMutableArray array];
    NSMutableArray<NSString *> *idents = [NSMutableArray array];
    for (browser_filter_list *list in inputs) {
        [paths addObject:[self text_path:list]];
        [idents addObject:list.ident];
    }
    NSString  *allows     = self.allow_rules;
    NSUInteger generation = ++self.merge_generation;
    self.running_key            = key;
    self.running_idents         = [NSSet setWithArray:idents];
    self.running_reached_webkit = NO;
    self.merge_error            = nil;
    [self refresh_statuses];
    [self publish_status];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *counts = [NSMutableDictionary dictionary];
        filter_converter *converter = filter_converter_new(flags);
        int rc = converter != NULL ? 0 : -1;
        for (NSUInteger i = 0; i < paths.count && rc == 0; i++) {
            size_t len  = 0;
            char  *text = browser_read_file(paths[i].fileSystemRepresentation, &len);
            filter_stats stats;
            rc = text != NULL ? filter_converter_add(converter, text, len, &stats) : -1;
            free(text);
            if (rc == 0) {
                counts[idents[i]] = @[@(stats.network + stats.exceptions + stats.cosmetic), @(stats.skipped), @(stats.duplicates)];
            }
        }
        filter_output out = { 0 };
        if (rc == 0) {
            rc = filter_converter_finish(converter, &out);
        }
        filter_converter_free(converter);
        /* The JSON is megabytes: the strings take the converter's buffers
         * over rather than copy them. */
        NSString *net = rc == 0 ? with_rules(adopt_text(out.network_json), allows) : nil;
        NSString *cos = rc == 0 ? adopt_text(out.cosmetic_json) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.merge_generation) {
                return;   /* dropped (request_merge:) */
            }
            if (net == nil || cos == nil) {
                self.merge_error = @"could not read the lists";
                [self merge_finished];
                [self publish_status];
                return;
            }
            [self compile_json:net suffix:net_suffix then:^(WKContentRuleList *network, NSError *error) {
                if (generation != self.merge_generation) {
                    return;
                }
                if (error != nil && !(flags & FILTER_NO_REGEX_RULES)) {
                    NSLog(@"[adblock] WebKit refused the merged lists (%@); retrying without their regex rules",
                          error.localizedDescription);
                    [self start_merge:self.running_key flags:flags | FILTER_NO_REGEX_RULES];
                    return;
                }
                if (error != nil) {
                    self.merge_error = [NSString stringWithFormat:@"rejected by WebKit: %@", error.localizedDescription];
                    [self merge_finished];
                    [self publish_status];
                    return;
                }
                [self compile_json:cos suffix:cos_suffix then:^(WKContentRuleList *cosmetic, NSError *cos_error) {
                    if (generation != self.merge_generation) {
                        return;
                    }
                    NSString *note = cos_error != nil ? [NSString stringWithFormat:@"ready (hiding rules rejected: %@)",
                                                                                   cos_error.localizedDescription]
                                   : (flags & FILTER_NO_REGEX_RULES) ? @"ready (regex rules left out: WebKit refused them)"
                                                                      : nil;
                    NSString *done_key = self.running_key;   /* key, or as restamp:from: moved it */
                    [self put_in_force:network cosmetic:cosmetic key:done_key counts:counts note:note];
                    [self write_merge_stamp:done_key has_cosmetic:cosmetic != nil counts:counts];
                    [self merge_finished];   /* first, so busy is right when tabs hear of it */
                    [self remove_obsolete_rules];
                    [self publish];
                }];
            }];
        });
    });
}

/*
 * load_merged — at start: put the merge in force from WebKit's store when
 * its stamp says it was made of the inputs as they stand; otherwise merge.
 */
- (void)
load_merged
{
    NSString *key    = [self merge_key];
    NSString *record = [NSString stringWithContentsOfFile:[self merge_stamp_path] encoding:NSUTF8StringEncoding error:NULL];
    NSArray<NSString *> *lines = [record componentsSeparatedByString:@"\n"];
    if (key.length == 0 || lines.count < 2 || ![lines[0] isEqualToString:key]) {
        [self request_merge:NO];
        return;
    }
    BOOL has_cosmetic = [lines[1] isEqualToString:@"1"];
    NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *counts = [NSMutableDictionary dictionary];
    for (NSUInteger i = 2; i < lines.count; i++) {
        NSArray<NSString *> *f = [lines[i] componentsSeparatedByString:@" "];
        if (f.count == 4) {
            counts[f[0]] = @[@(f[1].longLongValue), @(f[2].longLongValue), @(f[3].longLongValue)];
        }
    }
    self.running_key    = key;   /* busy while the store is read */
    self.running_idents = [NSSet setWithArray:[[self merge_inputs] valueForKey:@"ident"]];
    NSUInteger generation = ++self.merge_generation;
    [self.rule_store lookUpContentRuleListForIdentifier:[merged_ident stringByAppendingString:net_suffix]
                                      completionHandler:^(WKContentRuleList *network, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            void (^finish)(WKContentRuleList *) = ^(WKContentRuleList *cosmetic) {
                if (generation != self.merge_generation) {
                    return;
                }
                NSString *done_key = self.running_key;   /* key, or as restamp:from: moved it */
                self.running_key = nil;
                if (network == nil || (has_cosmetic && cosmetic == nil)) {
                    self.merge_pending = NO;
                    [self request_merge:NO];
                    return;
                }
                [self put_in_force:network cosmetic:cosmetic key:done_key counts:counts note:nil];
                [self merge_finished];
                [self remove_obsolete_rules];
                [self publish];
            };
            if (!has_cosmetic || network == nil) {
                finish(nil);
                return;
            }
            [self.rule_store lookUpContentRuleListForIdentifier:[merged_ident stringByAppendingString:cos_suffix]
                                              completionHandler:^(WKContentRuleList *cosmetic, NSError *cos_error) {
                dispatch_async(dispatch_get_main_queue(), ^{ finish(cosmetic); });
            }];
        });
    }];
}

/* Which version of a list its text is, as its server named it: the header
 * that asks for anything newer, a line break and its value.  Kept on the
 * text's own file, so it goes when the text is replaced.                    */
static const char text_version_attribute[] = BROWSER_BUNDLE_ID ".list_version";

/*
 * text_version — read that.
 *
 * Inputs:
 *   path — the list's text
 *
 * Output:
 *   the two lines, or nil when the server named no version.
 */
static NSString *
text_version(NSString *path)
{
    char    value[1024];
    ssize_t n = getxattr(path.fileSystemRepresentation, text_version_attribute, value, sizeof value, 0, 0);
    return n > 0 ? [[NSString alloc] initWithBytes:value length:(NSUInteger)n encoding:NSUTF8StringEncoding] : nil;
}

/*
 * set_text_version — record the version a text was downloaded as.  Without
 * one the next check downloads the list in full.
 *
 * Inputs:
 *   path     — the list's text, just written or found to be the same
 *   response — what the server answered with
 */
static void
set_text_version(NSString *path, NSURLResponse *response)
{
    if (![response isKindOfClass:NSHTTPURLResponse.class]) {
        return;                      /* a list in a local file              */
    }
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    NSString *tag  = [http valueForHTTPHeaderField:@"ETag"];
    NSString *date = [http valueForHTTPHeaderField:@"Last-Modified"];
    NSString *line = tag.length > 0 ? [@"If-None-Match\n" stringByAppendingString:tag]
                   : date.length > 0 ? [@"If-Modified-Since\n" stringByAppendingString:date] : @"";
    const char *bytes = line.UTF8String;
    setxattr(path.fileSystemRepresentation, text_version_attribute, bytes, strlen(bytes), 0, 0);
}

/*
 * download:hold: — fetch a list's text; when it arrives, store it and ask
 * for a merge (request_merge:, which waits for the other downloads).  A
 * launch check that asks first (hold) keeps newer text in memory instead,
 * the list's status saying so; when the last check is in and any found
 * newer text, browser_adblock_updates_found is posted.
 *
 * Inputs:
 *   list — the list
 *   hold — YES to hold newer text for the user's answer (install_updates)
 */
- (void)
download:(browser_filter_list *)list hold:(BOOL)hold
{
    NSURL *url = [NSURL URLWithString:list.url];
    if (url == nil || self.filters_dir == nil) {
        self.download_status[list.ident] = @"no URL";
        list.status = [self status_for:list];
        return;
    }
    self.download_status[list.ident] = hold ? @"checking for an update…" : @"downloading…";
    list.status = [self status_for:list];
    self.downloads++;
    if (hold) {
        self.checks++;
    }
    NSString *path   = [self text_path:list];
    NSString *before = [self text_stamp:list];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:browser_look_filter_timeout];
    NSArray<NSString *> *known = before != nil ? [text_version(path) componentsSeparatedByString:@"\n"] : nil;
    if (known.count == 2) {
        [request setValue:known[1] forHTTPHeaderField:known[0]];
    }
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = browser_http_status(response);
        BOOL held = error == nil && code == 304 && known.count == 2;    /* ours is the current one */
        BOOL got  = held || (error == nil && data.length > 0 && code >= 200 && code < 300);
        /* The same bytes as last time (lists change a few lines a day, and
         * not every day): only the text's date moves, and the keys with it
         * (restamp:from:), so the compiled merge stays good as it is. */
        BOOL same = held || (got && [data isEqualToData:[NSData dataWithContentsOfFile:path]]);
        BOOL keep = hold && got && !same;   /* newer text, held for the user */
        BOOL ok   = got && (keep || (same ? [NSFileManager.defaultManager setAttributes:@{ NSFileModificationDate: NSDate.date }
                                                                           ofItemAtPath:path error:NULL]
                                          : browser_write_file(path.fileSystemRepresentation, data.bytes, data.length) == 0));
        if (ok && !keep && !held) {
            set_text_version(path, response);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.downloads--;
            if (hold) {
                self.checks--;
            }
            if (!ok) {
                self.download_status[list.ident] = error != nil
                    ? [NSString stringWithFormat:@"download failed: %@", error.localizedDescription]
                    : [NSString stringWithFormat:@"download failed (HTTP %ld)", (long)code];
            } else if (keep) {
                self.held[list.ident] = data;
                self.download_status[list.ident] = @"update available";
            } else {
                [self.download_status removeObjectForKey:list.ident];
                [self.held removeObjectForKey:list.ident];   /* this text supersedes any held */
                list.updated = [self text_date:list];
                if (same) {
                    [self restamp:list from:before];
                }
            }
            if ((ok && !keep) || (self.downloads == 0 && self.merge_deferred)) {
                [self request_merge:YES];
            } else {
                list.status = [self status_for:list];
                [self publish_status];
            }
            if (hold && self.checks == 0 && self.held.count > 0) {
                [NSNotificationCenter.defaultCenter postNotificationName:browser_adblock_updates_found object:self];
            }
        });
    }];
    [task resume];
}

/*
 * rekeyed — a merge key with one list's part replaced.
 *
 * Inputs:
 *   key  — the key, or nil
 *   from — the part as it was
 *   to   — the part as it is
 *
 * Output:
 *   the key with the part replaced; the key itself when it has no such
 *   part.
 */
static NSString *
rekeyed(NSString *key, NSString *from, NSString *to)
{
    NSMutableArray<NSString *> *parts = [[key componentsSeparatedByString:@"|"] mutableCopy];
    NSUInteger at = [parts indexOfObject:from];
    if (key == nil || at == NSNotFound) {
        return key;
    }
    parts[at] = to;
    return [parts componentsJoinedByString:@"|"];
}

/*
 * restamp:from: — a list's text was touched, not changed: the keys of the
 * merge in force, the running one and the stamp's, which recorded the old
 * text, record the new, so the compiled merge is still found current.
 *
 * Inputs:
 *   list   — the list
 *   before — the stamp the text carried before (text_stamp:), or nil
 */
- (void)
restamp:(browser_filter_list *)list from:(NSString *)before
{
    NSString *now = [self text_stamp:list];
    if (before == nil || now == nil) {
        return;
    }
    NSString *from = key_part(list, before), *to = key_part(list, now);
    self.in_force_key = rekeyed(self.in_force_key, from, to);
    self.running_key  = rekeyed(self.running_key, from, to);
    NSString *record = [NSString stringWithContentsOfFile:[self merge_stamp_path] encoding:NSUTF8StringEncoding error:NULL];
    NSMutableArray<NSString *> *lines = [[record componentsSeparatedByString:@"\n"] mutableCopy];
    if (lines.count >= 2) {
        lines[0] = rekeyed(lines[0], from, to);
        NSString *updated = [lines componentsJoinedByString:@"\n"];
        browser_write_file([self merge_stamp_path].fileSystemRepresentation, updated.UTF8String, strlen(updated.UTF8String));
    }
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
    /* A list with no text is fetched whatever the settings say: without it
     * the blocker has nothing to block with.  The rest are looked at only
     * when the user asked for a check at launch, and their newer text is
     * held for an answer unless they asked for no question. */
    for (browser_filter_list *list in self.all_lists) {
        if (!list.enabled) {
            continue;
        }
        if (list.updated == nil) {
            [self download:list hold:NO];
        } else if (self.check_at_launch) {
            [self download:list hold:!self.update_without_asking];
        }
    }
    [self load_merged];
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
    if (on && list.updated == nil) {
        [self download:list hold:NO];
    }
    [self request_merge:NO];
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
    [self download:list hold:NO];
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
    [self.download_status removeObjectForKey:ident];
    [self save_lists];
    [NSFileManager.defaultManager removeItemAtPath:[self text_path:list] error:NULL];
    [self request_merge:NO];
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
            [self download:list hold:NO];
        }
    }
}

/*
 * set_check_at_launch: — see adblock.h.
 */
- (void)
set_check_at_launch:(BOOL)on
{
    self.check_at_launch = on;
    browser_store_set_setting(self.store, BROWSER_SETTING_LISTS_CHECK, on ? "1" : "0", NULL);
    [self publish_status];
}

/*
 * set_update_without_asking: — see adblock.h.
 */
- (void)
set_update_without_asking:(BOOL)on
{
    self.update_without_asking = on;
    browser_store_set_setting(self.store, BROWSER_SETTING_LISTS_AUTO, on ? "1" : "0", NULL);
    [self publish_status];
}

/*
 * updates_waiting — see adblock.h.
 */
- (NSArray<browser_filter_list *> *)
updates_waiting
{
    NSMutableArray<browser_filter_list *> *lists = [NSMutableArray array];
    for (browser_filter_list *list in self.all_lists) {
        if (list.enabled && self.held[list.ident] != nil) {
            [lists addObject:list];
        }
    }
    return lists;
}

/*
 * install_updates — see adblock.h.
 */
- (void)
install_updates
{
    for (browser_filter_list *list in self.updates_waiting) {
        NSData   *data = self.held[list.ident];
        NSString *path = [self text_path:list];
        if (browser_write_file(path.fileSystemRepresentation, data.bytes, data.length) == 0) {
            [self.download_status removeObjectForKey:list.ident];
            list.updated = [self text_date:list];
        } else {
            self.download_status[list.ident] = @"the update could not be saved";
        }
    }
    [self.held removeAllObjects];
    [self request_merge:YES];
    [self refresh_statuses];
    [self publish_status];
}

/*
 * drop_updates — see adblock.h.
 */
- (void)
drop_updates
{
    for (NSString *ident in self.held) {
        [self.download_status removeObjectForKey:ident];
    }
    [self.held removeAllObjects];
    [self refresh_statuses];
    [self publish_status];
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
        if (self.merged_network != nil) {
            [lists addObject:self.merged_network];
        }
        if (self.merged_cosmetic != nil) {
            [lists addObject:self.merged_cosmetic];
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
    return self.recompiling || self.user_compiles > 0;
}

/*
 * recompiling — see adblock.h.
 */
- (BOOL)
recompiling
{
    return self.running_key != nil || self.merge_pending;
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
    self.allow_rules = [self allows_as_rules];
    [self request_merge:NO];   /* changed back before it was compiled: the merge in force stays */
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
