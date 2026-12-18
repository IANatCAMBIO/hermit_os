/*
 * hermit_browser_plugin — a Vault plugin that lets Hermit OS Browser fill
 * sign-in forms and one-time codes from the open, unlocked database.  It is
 * written to MacPass's plugin API (vault_api.h), which Vault keeps.  It
 * serves the socket and messages vault_protocol.h describes.
 *
 * It hands out nothing unless the caller is Browser (peer_is_browser), the
 * database is unlocked, and the entry's URL is the site asked about.  It
 * never writes to the database and never logs a value.  Vault's objects
 * are used on the main thread only; sockets are read and written off it.
 */

#import "vault_api.h"

#include "identity.h"
#include "vault_protocol.h"
#include "shared_db.h"

#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

#include <dlfcn.h>
#include <ctype.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

/* KeePass's names for an entry's standard fields.                          */
static NSString *const key_username = @"UserName";
static NSString *const key_password = @"Password";
static NSString *const key_url      = @"URL";

/* The port of a URL that names none: only HTTPS pages are filled.          */
static const NSInteger https_port = 443;

@interface hermit_browser_plugin : MPPlugin
@property (nonatomic, strong) dispatch_source_t source;       /* the listening socket's readability */
@property (nonatomic, strong) dispatch_queue_t  io;           /* where clients are read and written */
@property (nonatomic, strong) id                requirement;  /* a SecRequirementRef: who may ask   */
@end

/* ── Who is asking ──────────────────────────────────────────────────────── */

/*
 * browser_requirement — the code-signing requirement a caller must meet:
 * Browser's bundle identifier, signed with the very certificate that signed
 * this plugin (one Makefile builds both).
 *
 * Output:
 *   the SecRequirementRef, or nil when the plugin is signed ad hoc: anyone
 *   can claim an identifier, so without a certificate nobody is trusted.
 */
static id
browser_requirement(void)
{
    NSURL           *url  = [NSBundle bundleForClass:hermit_browser_plugin.class].bundleURL;
    SecStaticCodeRef code = NULL;
    CFDictionaryRef  info = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code) != errSecSuccess) {
        return nil;
    }
    OSStatus status = SecCodeCopySigningInformation(code, kSecCSSigningInformation, &info);
    CFRelease(code);
    if (status != errSecSuccess) {
        return nil;
    }
    NSArray *chain = ((__bridge_transfer NSDictionary *)info)[(__bridge id)kSecCodeInfoCertificates];
    if (chain.count == 0) {
        return nil;
    }
    /* The requirement language names a certificate by its SHA-1.           */
    NSData *der = CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)chain.firstObject));
    uint8_t digest[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1(der.bytes, (CC_LONG)der.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (size_t i = 0; i < sizeof digest; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    NSString *text = [NSString stringWithFormat:@"identifier \"%s\" and certificate leaf = H\"%@\"", BROWSER_BUNDLE_ID, hex];
    SecRequirementRef requirement = NULL;
    if (SecRequirementCreateWithString((__bridge CFStringRef)text, kSecCSDefaultFlags, &requirement) != errSecSuccess) {
        return nil;
    }
    return (__bridge_transfer id)requirement;
}

/*
 * peer_is_browser — is the process at the other end of a connection
 * Browser?  It is identified by the audit token the kernel recorded, which
 * unlike a process id cannot be reused by another process.
 *
 * Inputs:
 *   client      — the connected socket
 *   requirement — what its code must satisfy (browser_requirement), or nil
 *
 * Output:
 *   YES when its running code satisfies the requirement.
 */
static BOOL
peer_is_browser(int client, id requirement)
{
    audit_token_t token;
    socklen_t     len = sizeof token;
    if (requirement == nil || getsockopt(client, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &len) != 0) {
        return NO;
    }
    NSDictionary *attributes = @{ (__bridge id)kSecGuestAttributeAudit: [NSData dataWithBytes:&token length:sizeof token] };
    SecCodeRef code = NULL;
    if (SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)attributes, kSecCSDefaultFlags, &code) != errSecSuccess) {
        return NO;
    }
    OSStatus status = SecCodeCheckValidity(code, kSecCSDefaultFlags, (__bridge SecRequirementRef)requirement);
    CFRelease(code);
    return status == errSecSuccess;
}

/* ── The database ───────────────────────────────────────────────────────── */

/*
 * vault_api_present — does this Vault still have everything
 * vault_api.h declares and the plugin calls?
 *
 * Output:
 *   YES when it does; NO leaves the plugin idle rather than crashing
 *   Vault.
 */
static BOOL
vault_api_present(void)
{
    Class document = NSClassFromString(@"MPDocument"), entry = NSClassFromString(@"KPKEntry");
    for (NSString *name in @[@"encrypted", @"allEntries"]) {
        if (![document instancesRespondToSelector:NSSelectorFromString(name)]) {
            return NO;
        }
    }
    for (NSString *name in @[@"uuid", @"title", @"isTrashed", @"isUserTemplate", @"hasTimeOTP", @"hasSteamOTP", @"attributes",
                             @"evaluatedValueForAttributeWithKey:"]) {
        if (![entry instancesRespondToSelector:NSSelectorFromString(name)]) {
            return NO;
        }
    }
    for (NSString *name in @[@"KPKTimeOTPGenerator", @"KPKSteamOTPGenerator"]) {
        Class generator = NSClassFromString(name);
        if (![generator instancesRespondToSelector:@selector(initWithAttributes:)] || ![generator instancesRespondToSelector:@selector(setTime:)]
            || ![generator instancesRespondToSelector:@selector(string)]) {
            return NO;
        }
    }
    return YES;
}

/*
 * is_shared_suffix — may anyone register names under a domain ("com",
 * "co.uk", "github.io")?  Asks the public suffix list macOS keeps for its
 * cookies, through the call WebKit uses; it is not in a public header, so
 * it is looked up, and without it every domain counts as shared.
 *
 * Inputs:
 *   domain — the domain, in lower case
 *
 * Output:
 *   YES when it is shared, or nobody can say.
 */
static BOOL
is_shared_suffix(NSString *domain)
{
    Boolean (*top_level)(CFStringRef) = (Boolean (*)(CFStringRef))dlsym(RTLD_DEFAULT, "_CFHostIsDomainTopLevel");
    return top_level == NULL || ![domain containsString:@"."] || top_level((__bridge CFStringRef)domain);
}

/*
 * match_of_entry — how closely an entry's URL fits a site.  Its host must be
 * the page's or a domain the page's is under ("example.com" for
 * "login.example.com", never the reverse, a lookalike or a shared suffix),
 * and its port the same; a URL written without a scheme
 * ("example.com/login") counts.
 *
 * Inputs:
 *   entry — the entry
 *   host  — the page's host
 *   port  — the page's port
 *
 * Output:
 *   the length of the host that matched, so the closest is the greatest; 0
 *   when the entry is not for the site.
 */
static NSUInteger
match_of_entry(KPKEntry *entry, NSString *host, NSInteger port)
{
    NSString *text = [[entry evaluatedValueForAttributeWithKey:key_url]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (text.length == 0) {
        return 0;
    }
    if (![text containsString:@"://"]) {
        text = [@"https://" stringByAppendingString:text];
    }
    NSURLComponents *url = [NSURLComponents componentsWithString:text];
    NSString        *scheme = url.scheme.lowercaseString, *domain = url.host.lowercaseString, *page = host.lowercaseString;
    if (!([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]) || domain.length == 0
        || (url.port != nil ? url.port.integerValue : https_port) != port) {
        return 0;
    }
    if ([domain isEqualToString:page]) {
        return domain.length;
    }
    /* An IP address has no parent domains, though "0.1" ends "10.0.0.1". */
    BOOL is_address = isdigit([page characterAtIndex:page.length - 1]);
    BOOL is_under   = !is_address && [page hasSuffix:[@"." stringByAppendingString:domain]] && !is_shared_suffix(domain);
    return is_under ? domain.length : 0;
}

/*
 * entries_for_site — the entries of every unlocked database that are for a
 * site, the closest matches first, those in the trash and templates left
 * out.
 *
 * Inputs:
 *   host, port — the site
 *   locked     — out: YES when no database is open and unlocked
 *
 * Output:
 *   the entries (may be empty).
 */
static NSArray<KPKEntry *> *
entries_for_site(NSString *host, NSInteger port, BOOL *locked)
{
    NSMutableArray<KPKEntry *> *found = [NSMutableArray array];
    *locked = YES;
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents) {
        if (![document isKindOfClass:NSClassFromString(@"MPDocument")] || ((MPDocument *)document).encrypted) {
            continue;
        }
        *locked = NO;
        for (KPKEntry *entry in ((MPDocument *)document).allEntries) {
            if (!entry.isTrashed && !entry.isUserTemplate && match_of_entry(entry, host, port) > 0) {
                [found addObject:entry];
            }
        }
    }
    [found sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(KPKEntry *a, KPKEntry *b) {
        return [@(match_of_entry(b, host, port)) compare:@(match_of_entry(a, host, port))];
    }];
    return found;
}

/*
 * one_time_code — an entry's one-time code for this moment.
 *
 * Inputs:
 *   entry — the entry
 *
 * Output:
 *   the code, or nil when the entry has none or its settings are broken.
 */
static NSString *
one_time_code(KPKEntry *entry)
{
    if (!entry.hasTimeOTP) {
        return nil;
    }
    Class kind = NSClassFromString(entry.hasSteamOTP ? @"KPKSteamOTPGenerator" : @"KPKTimeOTPGenerator");
    KPKTimeOTPGenerator *generator = [[kind alloc] initWithAttributes:entry.attributes];
    generator.time = NSDate.date.timeIntervalSince1970;
    return generator.string.length > 0 ? generator.string : nil;
}

/*
 * refusal — the answer to a request that cannot be served.
 *
 * Inputs:
 *   why — the reason, for Browser to show
 *
 * Output:
 *   the answer.
 */
static NSDictionary *
refusal(NSString *why)
{
    return @{ @"ok": @NO, @"error": why };
}

/*
 * answer_request — what to say to one request (vault_protocol.h).  Main
 * thread only.
 *
 * Inputs:
 *   request — the decoded JSON, of any shape
 *
 * Output:
 *   the answer, ready for JSON.
 */
static NSDictionary *
answer_request(id request)
{
    if (![request isKindOfClass:NSDictionary.class]) {
        return refusal(@"not a request");
    }
    NSString *op = request[@"op"], *host = request[@"host"];
    NSNumber *port = request[@"port"];
    if (![op isKindOfClass:NSString.class] || ![host isKindOfClass:NSString.class] || host.length == 0 || ![port isKindOfClass:NSNumber.class]) {
        return refusal(@"not a request");
    }
    BOOL locked = YES;
    NSArray<KPKEntry *> *entries = entries_for_site(host, port.integerValue, &locked);
    if ([op isEqualToString:@"list"]) {
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:entries.count];
        for (KPKEntry *entry in entries) {
            [rows addObject:@{
                @"id":       entry.uuid.UUIDString,
                @"title":    entry.title ?: @"",
                @"username": [entry evaluatedValueForAttributeWithKey:key_username] ?: @"",
                @"password": [entry evaluatedValueForAttributeWithKey:key_password].length > 0 ? @YES : @NO,
                @"otp":      entry.hasTimeOTP ? @YES : @NO,
            }];
        }
        return @{ @"ok": @YES, @"locked": @(locked), @"entries": rows };
    }
    if (![op isEqualToString:@"get"]) {
        return refusal(@"not a request");
    }
    if (locked) {
        return refusal(@"Vault is locked");
    }
    for (KPKEntry *entry in entries) {
        if (![entry.uuid.UUIDString isEqual:request[@"id"]]) {
            continue;
        }
        if ([request[@"want"] isEqual:@"login"]) {
            return @{ @"ok": @YES, @"username": [entry evaluatedValueForAttributeWithKey:key_username] ?: @"",
                      @"password": [entry evaluatedValueForAttributeWithKey:key_password] ?: @"" };
        }
        if ([request[@"want"] isEqual:@"otp"]) {
            NSString *code = one_time_code(entry);
            return code != nil ? @{ @"ok": @YES, @"otp": code } : refusal(@"The entry has no usable one-time code");
        }
        return refusal(@"not a request");
    }
    return refusal(@"Vault has no such entry for this site");
}

/* ── The socket ─────────────────────────────────────────────────────────── */

/*
 * serve_client — read one request, answer it and hang up.  Runs on the
 * plugin's queue; the answer is made on the main thread.
 *
 * Inputs:
 *   client      — the connected socket, closed here
 *   requirement — who may ask (browser_requirement)
 */
static void
serve_client(int client, id requirement)
{
    struct timeval limit = { .tv_sec = VAULT_TIMEOUT_S };
    int            on    = 1;
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, sizeof limit);
    setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &limit, sizeof limit);
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    if (!peer_is_browser(client, requirement)) {
        NSLog(@"hermit_browser_plugin: refused a caller that is not %s", BROWSER_APP_NAME);
        close(client);
        return;
    }
    NSMutableData *received = [NSMutableData data];
    uint8_t        buf[4096];
    ssize_t        n;
    while ((n = read(client, buf, sizeof buf)) > 0 && received.length <= VAULT_MESSAGE_MAX) {
        [received appendBytes:buf length:(NSUInteger)n];
    }
    if (n == 0) {
        id request = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
        __block NSDictionary *answer = nil;
        dispatch_sync(dispatch_get_main_queue(), ^{
            answer = answer_request(request);
        });
        NSData        *reply = [NSJSONSerialization dataWithJSONObject:answer options:0 error:NULL];
        const uint8_t *at    = reply.bytes;
        size_t         left  = reply.length;
        while (left > 0 && (n = write(client, at, left)) > 0) {
            at   += n;
            left -= (size_t)n;
        }
    }
    close(client);
}

/*
 * listening_socket — the plugin's socket, replacing one a Vault that
 * crashed left behind.
 *
 * Output:
 *   the descriptor, or -1 (logged).
 */
static int
listening_socket(void)
{
    const char *given = getenv(VAULT_SOCKET_ENV);
    NSString   *path  = given != NULL ? @(given)
                        : [NSString pathWithComponents:@[NSHomeDirectory(), @SHARED_DB_DIR_RELATIVE, @VAULT_SOCKET_DIR, @VAULT_SOCKET_NAME]];
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof address.sun_path) >= sizeof address.sun_path) {
        NSLog(@"hermit_browser_plugin: the socket's path is too long");
        return -1;
    }
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES
                                             attributes:@{ NSFilePosixPermissions: @0700 } error:NULL];
    unlink(address.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || bind(fd, (struct sockaddr *)&address, sizeof address) != 0 || chmod(address.sun_path, 0600) != 0 || listen(fd, 8) != 0) {
        NSLog(@"hermit_browser_plugin: cannot listen: %s", strerror(errno));
        if (fd >= 0) {
            close(fd);
        }
        return -1;
    }
    return fd;
}

@implementation hermit_browser_plugin

/*
 * initWithPluginHost: — Vault loaded the plugin: start serving.
 *
 * Inputs:
 *   host — Vault's plugin host
 *
 * Output:
 *   the plugin; idle, with the reason logged, when this Vault lacks what
 *   it needs, it is not signed with a certificate, or the socket cannot be
 *   made.
 */
- (instancetype)
initWithPluginHost:(MPPluginHost *)host
{
    if ((self = [super initWithPluginHost:host]) == nil) {
        return nil;
    }
    _requirement = browser_requirement();
    if (_requirement == nil) {
        NSLog(@"hermit_browser_plugin: idle: not signed with a certificate, so %s cannot be recognised", BROWSER_APP_NAME);
        return self;
    }
    if (!vault_api_present()) {
        NSLog(@"hermit_browser_plugin: idle: this version of Vault is not supported");
        return self;
    }
    int fd = listening_socket();
    if (fd < 0) {
        return self;
    }
    _io     = dispatch_queue_create("io.camb.hermit.browser.vault", DISPATCH_QUEUE_SERIAL);
    _source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, _io);
    id requirement = _requirement;
    dispatch_source_set_event_handler(_source, ^{
        int client = accept(fd, NULL, NULL);
        if (client >= 0) {
            serve_client(client, requirement);
        }
    });
    dispatch_resume(_source);
    return self;
}

@end
