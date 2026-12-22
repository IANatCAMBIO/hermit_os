/*
 * favicons.m — see favicons.h.
 */

#import "favicons.h"
#import "ui_util.h"
#import "look.h"
#import "shared_ui.h"

NSNotificationName const browser_favicon_changed = @"browser_favicon_changed";

/* The script that lists a page's icon links: href, rel and sizes each.  */
static NSString *const icon_links_script =
    @"(function () {"
    @"  var out = [], links = document.querySelectorAll('link[rel~=\"icon\"], link[rel=\"apple-touch-icon\"], link[rel=\"apple-touch-icon-precomposed\"]');"
    @"  for (var i = 0; i < links.length; i++) {"
    @"    out.push({ href: links[i].href, rel: links[i].rel, sizes: links[i].getAttribute('sizes') || '' });"
    @"  }"
    @"  return out;"
    @"})()";

@interface browser_favicons ()
@property (nonatomic, copy)   NSString *directory;
@property (nonatomic, strong) NSCache<NSString *, id> *icons;     /* host → icon, or NSNull for "not on disk" */
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<void (^)(BOOL)> *> *loading;   /* host → who waits for its disk read */
@property (nonatomic, strong) NSMutableSet<NSString *> *tried;    /* hosts fetched this session */
@property (nonatomic, strong) NSURLSession *session;              /* keeps no cookies and no cache: private windows use it too */
@end

/* One Fetch Missing Icons run (fetch_for_urls:progress:): the hosts left,
 * how many are in flight, and the counts its progress reports.          */
@interface favicon_batch : NSObject
@property (nonatomic, strong) NSMutableArray<NSArray<NSString *> *> *pending;   /* [host, page URL] each */
@property (nonatomic, assign) NSUInteger running;
@property (nonatomic, assign) NSUInteger done;
@property (nonatomic, assign) NSUInteger total;
@property (nonatomic, assign) NSUInteger fetched;
@property (nonatomic, assign) NSUInteger missing;
@property (nonatomic, copy)   void (^progress)(NSUInteger, NSUInteger, NSUInteger, NSUInteger);
@end
@implementation favicon_batch
@end

@implementation browser_favicons

/*
 * init_with_directory: — see favicons.h.
 */
- (instancetype)
init_with_directory:(NSString *)directory
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _directory = [directory copy];
    _icons     = [[NSCache alloc] init];
    _icons.countLimit = browser_look_favicon_cache;
    _loading   = [NSMutableDictionary dictionary];
    _tried     = [NSMutableSet set];
    _session   = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    return self;
}

/* browser_favicon_host — see favicons.h.                                    */
NSString *
browser_favicon_host(NSString *url)
{
    NSString *host = [NSURL URLWithString:url].host.lowercaseString;
    return host.length > 0 ? host : nil;
}

/*
 * icon_path — where a host's icon is kept.
 */
- (NSString *)
icon_path:(NSString *)host
{
    return [self.directory stringByAppendingPathComponent:[host stringByAppendingPathExtension:@"png"]];
}

/*
 * icon_for_url: — see favicons.h.
 */
- (NSImage *)
icon_for_url:(NSString *)url
{
    NSString *host = browser_favicon_host(url);
    if (host == nil) {
        return nil;
    }
    id known = [self.icons objectForKey:host];
    if (known == nil) {
        [self read_from_disk:host then:nil];
    }
    return [known isKindOfClass:NSImage.class] ? known : nil;
}

/*
 * read_from_disk:then: — read a host's icon file on a background queue,
 * one read per host at a time: the result goes in memory (the icon, or
 * NSNull for no file), a found icon is announced, and `then` runs on the
 * main thread with whether one was found.
 *
 * Inputs:
 *   host — the site
 *   then — optional: what to do once known
 */
- (void)
read_from_disk:(NSString *)host then:(void (^)(BOOL found))then
{
    NSMutableArray<void (^)(BOOL)> *waiting = self.loading[host];
    if (waiting != nil) {
        if (then != nil) {
            [waiting addObject:then];
        }
        return;
    }
    waiting = then != nil ? [NSMutableArray arrayWithObject:then] : [NSMutableArray array];
    self.loading[host] = waiting;
    NSString *path = [self icon_path:host];
    __weak browser_favicons *weak_self = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSImage *icon = [[NSImage alloc] initWithContentsOfFile:path];
        dispatch_async(dispatch_get_main_queue(), ^{
            browser_favicons *self = weak_self;
            if (self == nil) {
                return;
            }
            if (icon != nil) {
                icon.size = NSMakeSize(browser_look_favicon, browser_look_favicon);
                [self.icons setObject:icon forKey:host];
                [NSNotificationCenter.defaultCenter postNotificationName:browser_favicon_changed object:self userInfo:@{ @"host": host }];
            } else {
                [self.icons setObject:NSNull.null forKey:host];
            }
            NSArray<void (^)(BOOL)> *blocks = self.loading[host];
            [self.loading removeObjectForKey:host];
            for (void (^block)(BOOL) in blocks) {
                block(icon != nil);
            }
        });
    });
}

/*
 * placeholder — see favicons.h.
 */
+ (NSImage *)
placeholder
{
    return shared_ui_symbol(@"globe", browser_look_favicon);
}

/*
 * normalised — an icon as a square PNG of the stored size, whatever it
 * came as (ICO, PNG, SVG, a multi-size file).
 *
 * Inputs:
 *   data — the downloaded bytes
 *
 * Output:
 *   the PNG, or nil when the bytes are not an image.
 */
static NSData *
normalised(NSData *data)
{
    NSImage *image = [[NSImage alloc] initWithData:data];
    if (image == nil || !image.valid || image.size.width <= 0) {
        return nil;
    }
    CGFloat size = browser_look_favicon_store;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)size pixelsHigh:(NSInteger)size
                                                                 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    rep.size = NSMakeSize(size, size);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [image drawInRect:NSMakeRect(0, 0, size, size) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

/*
 * candidate_rank — the order icon links are tried in: a sized icon near
 * the stored size first, then any icon, then Apple's touch icon.
 *
 * Inputs:
 *   link — href, rel, sizes
 *
 * Output:
 *   lower is better.
 */
static NSInteger
candidate_rank(NSDictionary *link)
{
    NSString *rel   = [link[@"rel"] lowercaseString] ?: @"";
    NSString *sizes = [link[@"sizes"] lowercaseString] ?: @"";
    NSString *href  = [link[@"href"] lowercaseString] ?: @"";
    if ([href hasSuffix:@".svg"]) {
        return 4;
    }
    if ([rel containsString:@"apple-touch-icon"]) {
        return 3;
    }
    if ([sizes containsString:@"32x32"] || [sizes containsString:@"48x48"] || [sizes containsString:@"64x64"]) {
        return 0;
    }
    return sizes.length == 0 || [sizes isEqualToString:@"any"] ? 1 : 2;
}

/*
 * candidate_urls — the icon URLs to try for a page, best first: its icon
 * links ranked by candidate_rank, then /favicon.ico for an http(s) page.
 * The links may come from the page itself, so anything not shaped like
 * { href, rel?, sizes? } strings is dropped.
 *
 * Inputs:
 *   links — the page's icon links (href, rel, sizes); relative hrefs are
 *           taken against the page
 *   page  — the page's URL
 *
 * Output:
 *   the URLs, without repeats.
 */
static NSArray<NSURL *> *
candidate_urls(NSArray *links, NSURL *page)
{
    NSMutableArray<NSDictionary *> *valid = [NSMutableArray array];
    for (id link in links) {
        if ([link isKindOfClass:NSDictionary.class] && [link[@"href"] isKindOfClass:NSString.class]
            && (link[@"rel"] == nil || [link[@"rel"] isKindOfClass:NSString.class])
            && (link[@"sizes"] == nil || [link[@"sizes"] isKindOfClass:NSString.class])) {
            [valid addObject:link];
        }
    }
    NSArray *ordered = [valid sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger ra = candidate_rank(a), rb = candidate_rank(b);
        return ra < rb ? NSOrderedAscending : ra > rb ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray<NSURL *> *candidates = [NSMutableArray array];
    for (NSDictionary *link in ordered) {
        NSURL *url = [NSURL URLWithString:link[@"href"] relativeToURL:page].absoluteURL;
        if (url != nil && ![candidates containsObject:url]) {
            [candidates addObject:url];
        }
    }
    if ([page.scheme isEqualToString:@"http"] || [page.scheme isEqualToString:@"https"]) {
        NSURL *fallback = [NSURL URLWithString:@"/favicon.ico" relativeToURL:page].absoluteURL;
        if (fallback != nil && ![candidates containsObject:fallback]) {
            [candidates addObject:fallback];
        }
    }
    return candidates;
}

/*
 * html_attribute_text — an attribute's value as written in HTML: quotes
 * off, the entities an href is likely to carry decoded.
 *
 * Inputs:
 *   raw — the value as matched, quoted or bare
 *
 * Output:
 *   the text.
 */
static NSString *
html_attribute_text(NSString *raw)
{
    if (raw.length >= 2 && ([raw hasPrefix:@"\""] || [raw hasPrefix:@"'"])) {
        raw = [raw substringWithRange:NSMakeRange(1, raw.length - 2)];
    }
    raw = [raw stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    raw = [raw stringByReplacingOccurrencesOfString:@"&#39;"  withString:@"'"];
    raw = [raw stringByReplacingOccurrencesOfString:@"&#x2F;" withString:@"/"];
    return [raw stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
}

/*
 * html_icon_links — the icon links in a page's HTML, without a web view:
 * the <link> tags in its head whose rel names an icon (the tokens the
 * page script's selector matches).  Pages that add their icon links from
 * script are missed; their /favicon.ico is still tried.
 *
 * Inputs:
 *   data — the page's bytes (only the first browser_look_favicon_page_bytes
 *          are read); safe on any thread
 *
 * Output:
 *   href, rel and sizes of each, as icon_links_script returns them; empty
 *   when there are none.
 */
static NSArray<NSDictionary *> *
html_icon_links(NSData *data)
{
    static NSRegularExpression *tag_re, *attr_re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tag_re  = [NSRegularExpression regularExpressionWithPattern:@"<link\\b[^>]*>"
                                                            options:NSRegularExpressionCaseInsensitive error:NULL];
        attr_re = [NSRegularExpression regularExpressionWithPattern:@"([a-zA-Z_:-]+)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)"
                                                            options:0 error:NULL];
    });
    NSData   *head = data.length > (NSUInteger)browser_look_favicon_page_bytes
                   ? [data subdataWithRange:NSMakeRange(0, (NSUInteger)browser_look_favicon_page_bytes)] : data;
    NSString *html = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding]
                  ?: [[NSString alloc] initWithData:head encoding:NSISOLatin1StringEncoding];
    NSRange   end  = [html rangeOfString:@"</head" options:NSCaseInsensitiveSearch];
    if (end.location != NSNotFound) {
        html = [html substringToIndex:end.location];
    }
    NSSet *icon_rels = [NSSet setWithArray:@[@"icon", @"apple-touch-icon", @"apple-touch-icon-precomposed"]];
    NSMutableArray<NSDictionary *> *links = [NSMutableArray array];
    for (NSTextCheckingResult *tag in [tag_re matchesInString:html options:0 range:NSMakeRange(0, html.length)]) {
        NSString *text = [html substringWithRange:tag.range];
        NSMutableDictionary<NSString *, NSString *> *attrs = [NSMutableDictionary dictionary];
        for (NSTextCheckingResult *attr in [attr_re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            attrs[[text substringWithRange:[attr rangeAtIndex:1]].lowercaseString] =
                html_attribute_text([text substringWithRange:[attr rangeAtIndex:2]]);
        }
        NSString *rel  = attrs[@"rel"].lowercaseString ?: @"";
        NSSet    *rels = [NSSet setWithArray:[rel componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        if (attrs[@"href"].length > 0 && [rels intersectsSet:icon_rels]) {
            [links addObject:@{ @"href": attrs[@"href"], @"rel": rel, @"sizes": attrs[@"sizes"] ?: @"" }];
        }
    }
    return links;
}

/*
 * fetch_for_web_view:persist: — see favicons.h.
 */
- (void)
fetch_for_web_view:(WKWebView *)web_view persist:(BOOL)persist
{
    NSURL    *page = web_view.URL;
    NSString *host = browser_favicon_host(page.absoluteString);
    id        known = host != nil ? [self.icons objectForKey:host] : nil;
    if (host == nil || [self.tried containsObject:host] || [known isKindOfClass:NSImage.class]) {
        return;
    }
    [self.tried addObject:host];
    __weak browser_favicons *weak_self = self;
    if (known == NSNull.null) {
        [self fetch_links:web_view page:page host:host persist:persist];
        return;
    }
    [self read_from_disk:host then:^(BOOL found) {
        if (!found) {
            [weak_self fetch_links:web_view page:page host:host persist:persist];
        }
    }];
}

/*
 * fetch_links:page:host:persist: — the fetch itself (fetch_for_web_view:
 * persist:), once the disk is known not to have the icon.
 *
 * Inputs:
 *   web_view — the view with the page loaded
 *   page     — its URL
 *   host     — the site
 *   persist  — write the icon to disk
 */
- (void)
fetch_links:(WKWebView *)web_view page:(NSURL *)page host:(NSString *)host persist:(BOOL)persist
{
    __weak browser_favicons *weak_self = self;
    [web_view evaluateJavaScript:icon_links_script completionHandler:^(id result, NSError *error) {
        /* The script ran in the page's world, so the page shaped the
         * result: candidate_urls keeps only well-formed links. */
        NSArray<NSURL *> *candidates = candidate_urls([result isKindOfClass:NSArray.class] ? result : @[], page);
        [weak_self try_candidates:candidates host:host persist:persist then:nil];
    }];
}

/*
 * try_candidates:host:persist:then: — download the candidates in turn
 * until one is an image, then keep it.
 *
 * Inputs:
 *   candidates — the URLs left to try
 *   host       — the site
 *   persist    — write to disk
 *   then       — optional: on the main thread, whether an icon was kept
 */
- (void)
try_candidates:(NSArray<NSURL *> *)candidates host:(NSString *)host persist:(BOOL)persist then:(void (^)(BOOL found))then
{
    if (candidates.count == 0) {
        if (then != nil) {
            then(NO);
        }
        return;
    }
    NSURL *url = candidates.firstObject;
    NSArray<NSURL *> *rest = [candidates subarrayWithRange:NSMakeRange(1, candidates.count - 1)];
    __weak browser_favicons *weak_self = self;
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy
                                         timeoutInterval:browser_look_favicon_timeout];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = browser_http_status(response);
        NSData *png = error == nil && status < 400 && data.length > 0 ? normalised(data) : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (png == nil) {
                [weak_self try_candidates:rest host:host persist:persist then:then];
                return;
            }
            [weak_self keep_icon:png host:host persist:persist];
            if (then != nil) {
                then(YES);
            }
        });
    }];
    [task resume];
}

/*
 * fetch_for_urls:progress: — see favicons.h.
 */
- (void)
fetch_for_urls:(NSArray<NSString *> *)urls
      progress:(void (^)(NSUInteger done, NSUInteger total, NSUInteger fetched, NSUInteger missing))progress
{
    favicon_batch *batch = [[favicon_batch alloc] init];
    batch.pending  = [NSMutableArray array];
    batch.progress = progress;
    NSMutableSet<NSString *> *hosts = [NSMutableSet set];
    for (NSString *url in urls) {
        NSString *scheme = [NSURL URLWithString:url].scheme.lowercaseString;
        NSString *host   = browser_favicon_host(url);
        if (host != nil && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])
            && ![hosts containsObject:host]) {
            [hosts addObject:host];
            [batch.pending addObject:@[host, url]];
        }
    }
    batch.total = batch.pending.count;
    if (progress != nil) {
        progress(0, batch.total, 0, 0);
    }
    [self batch_next:batch];
}

/*
 * batch_next: — start hosts of a Fetch Missing Icons run until
 * browser_look_favicon_parallel are in flight.  A host with an icon in
 * memory or on disk is done without a download; the rest have their page
 * scanned (fetch_page:host:then:).
 *
 * Inputs:
 *   batch — the run
 */
- (void)
batch_next:(favicon_batch *)batch
{
    __weak browser_favicons *weak_self = self;
    while (batch.running < (NSUInteger)browser_look_favicon_parallel && batch.pending.count > 0) {
        NSString *host = batch.pending.firstObject[0];
        NSURL    *page = [NSURL URLWithString:batch.pending.firstObject[1]];
        [batch.pending removeObjectAtIndex:0];
        batch.running++;
        void (^finish)(BOOL, BOOL) = ^(BOOL downloaded, BOOL found) {
            batch.running--;
            batch.done++;
            batch.fetched += downloaded && found;
            batch.missing += !found;
            if (batch.progress != nil) {
                batch.progress(batch.done, batch.total, batch.fetched, batch.missing);
            }
            [weak_self batch_next:batch];
        };
        void (^download)(void) = ^{
            [weak_self fetch_page:page host:host then:^(BOOL found) { finish(YES, found); }];
        };
        id known = [self.icons objectForKey:host];
        if ([known isKindOfClass:NSImage.class]) {
            finish(NO, YES);
        } else if (known == NSNull.null) {
            download();
        } else {
            [self read_from_disk:host then:^(BOOL found) {
                if (found) {
                    finish(NO, YES);
                } else {
                    download();
                }
            }];
        }
    }
}

/*
 * fetch_page:host:then: — a host's icon from a page's HTML: the page is
 * downloaded, its icon links scanned (html_icon_links) against the URL it
 * ended at after redirects, and the candidates tried and kept on disk.
 *
 * Inputs:
 *   page — the page
 *   host — the site the icon is filed under
 *   then — on the main thread, whether an icon was kept
 */
- (void)
fetch_page:(NSURL *)page host:(NSString *)host then:(void (^)(BOOL found))then
{
    __weak browser_favicons *weak_self = self;
    NSURLRequest *request = [NSURLRequest requestWithURL:page cachePolicy:NSURLRequestUseProtocolCachePolicy
                                         timeoutInterval:browser_look_favicon_timeout];
    NSURLSessionDataTask *task = [self.session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSURL   *base  = response.URL ?: page;
        NSArray *links = error == nil && data.length > 0 ? html_icon_links(data) : @[];
        NSArray<NSURL *> *candidates = candidate_urls(links, base);
        dispatch_async(dispatch_get_main_queue(), ^{
            browser_favicons *self = weak_self;
            if (self == nil) {
                then(NO);
                return;
            }
            [self try_candidates:candidates host:host persist:YES then:then];
        });
    }];
    [task resume];
}

/*
 * keep_icon:host:persist: — remember an icon and tell the windows.
 *
 * Inputs:
 *   png     — the normalised icon
 *   host    — the site
 *   persist — write to disk
 */
- (void)
keep_icon:(NSData *)png host:(NSString *)host persist:(BOOL)persist
{
    NSImage *icon = [[NSImage alloc] initWithData:png];
    if (icon == nil) {
        return;
    }
    icon.size = NSMakeSize(browser_look_favicon, browser_look_favicon);
    [self.icons setObject:icon forKey:host];
    if (persist) {
        [png writeToFile:[self icon_path:host] atomically:YES];
    }
    [NSNotificationCenter.defaultCenter postNotificationName:browser_favicon_changed object:self userInfo:@{ @"host": host }];
}

@end
