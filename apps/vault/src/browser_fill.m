/*
 * browser_fill — Vault serves Hermit OS Browser's sign-in forms and
 * one-time codes (see browser_fill.h, and vault_protocol.h for the
 * messages).
 */

#import "browser_fill.h"
#import "MPDocument.h"

#include "vault_protocol.h"

#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

#include <ctype.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef BROWSER_FILL_CLIENT_ID
#error "BROWSER_FILL_CLIENT_ID (Browser's bundle identifier) is set by the Makefile"
#endif

/* The port of a URL that names none: only HTTPS pages are filled.          */
static const NSInteger https_port = 443;

/* ── Who is asking ──────────────────────────────────────────────────────── */

/*
 * browser_requirement — the code-signing requirement a caller must meet:
 * Browser's bundle identifier, signed with the very certificate that
 * signed Vault.
 *
 * Inputs: none
 * Output: the SecRequirementRef, or nil when Vault is signed ad hoc:
 * anyone can claim an identifier, so without a certificate nobody is
 * trusted.
 */
static id
browser_requirement(void)
{
    SecStaticCodeRef code = NULL;
    CFDictionaryRef  info = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)NSBundle.mainBundle.bundleURL, kSecCSDefaultFlags, &code) != errSecSuccess) {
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
    NSString *text = [NSString stringWithFormat:@"identifier \"%s\" and certificate leaf = H\"%@\"", BROWSER_FILL_CLIENT_ID, hex];
    SecRequirementRef requirement = NULL;
    if (SecRequirementCreateWithString((__bridge CFStringRef)text, kSecCSDefaultFlags, &requirement) != errSecSuccess) {
        return nil;
    }
    return (__bridge_transfer id)requirement;
}

/*
 * peer_is_browser — is the process at the other end of a connection
 * Browser? It is identified by the audit token the kernel recorded, which
 * unlike a process id cannot be reused by another process. It must also be
 * signed with the hardened runtime: without it, any program of the user's
 * could start Browser with a library of its own inside and ask as Browser
 * (macOS enforces that only with System Integrity Protection on).
 *
 * Inputs:
 *   client      — the connected socket
 *   requirement — what its code must satisfy (browser_requirement)
 *
 * Output: YES when its running code satisfies the requirement and has the
 * hardened runtime.
 */
static BOOL
peer_is_browser(int client, id requirement)
{
    audit_token_t token;
    socklen_t     len = sizeof token;
    if (getsockopt(client, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &len) != 0) {
        return NO;
    }
    NSDictionary *attributes = @{ (__bridge id)kSecGuestAttributeAudit: [NSData dataWithBytes:&token length:sizeof token] };
    SecCodeRef code = NULL;
    if (SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)attributes, kSecCSDefaultFlags, &code) != errSecSuccess) {
        return NO;
    }
    CFDictionaryRef info = NULL;
    OSStatus status = SecCodeCheckValidity(code, kSecCSDefaultFlags, (__bridge SecRequirementRef)requirement);
    if (status == errSecSuccess) {
        status = SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info);
    }
    CFRelease(code);
    if (status != errSecSuccess) {
        return NO;
    }
    NSNumber *flags = ((__bridge_transfer NSDictionary *)info)[(__bridge id)kSecCodeInfoFlags];
    BOOL      hardened = (flags.unsignedIntValue & kSecCodeSignatureRuntime) != 0;
    if (!hardened) {
        NSLog(@"Browser is not signed with the hardened runtime: install it again to fill from Vault");
    }
    return hardened;
}

/* ── The database ───────────────────────────────────────────────────────── */

NSUInteger
browser_fill_match(KPKEntry *entry, NSString *host, NSInteger port)
{
    NSString *text = [[entry evaluatedValueForAttributeWithKey:kKPKURLKey]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (text.length == 0 || host.length == 0) {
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
    BOOL is_under   = !is_address && [page hasSuffix:[@"." stringByAppendingString:domain]] && !vault_is_shared_suffix(domain.UTF8String);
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
 * Output: the entries (may be empty).
 */
static NSArray<KPKEntry *> *
entries_for_site(NSString *host, NSInteger port, BOOL *locked)
{
    NSMutableArray<KPKEntry *> *found = [NSMutableArray array];
    *locked = YES;
    for (NSDocument *document in NSDocumentController.sharedDocumentController.documents) {
        if (![document isKindOfClass:MPDocument.class] || ((MPDocument *)document).encrypted) {
            continue;
        }
        *locked = NO;
        for (KPKEntry *entry in ((MPDocument *)document).allEntries) {
            if (!entry.isTrashed && !entry.isUserTemplate && browser_fill_match(entry, host, port) > 0) {
                [found addObject:entry];
            }
        }
    }
    [found sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(KPKEntry *a, KPKEntry *b) {
        return [@(browser_fill_match(b, host, port)) compare:@(browser_fill_match(a, host, port))];
    }];
    return found;
}

/*
 * one_time_code — an entry's one-time code for this moment.
 *
 * Inputs:
 *   entry — the entry
 *
 * Output: the code, or nil when the entry has none or its settings are
 * broken.
 */
static NSString *
one_time_code(KPKEntry *entry)
{
    if (!entry.hasTimeOTP) {
        return nil;
    }
    KPKTimeOTPGenerator *generator = entry.hasSteamOTP ? [[KPKSteamOTPGenerator alloc] initWithAttributes:entry.attributes]
                                                       : [[KPKTimeOTPGenerator alloc] initWithAttributes:entry.attributes];
    generator.time = NSDate.date.timeIntervalSince1970;
    return generator.string.length > 0 ? generator.string : nil;
}

/*
 * refusal — the answer to a request that cannot be served.
 *
 * Inputs:
 *   why — the reason, for Browser to show
 *
 * Output: the answer.
 */
static NSDictionary *
refusal(NSString *why)
{
    return @{ @"ok": @NO, @"error": why };
}

NSDictionary *
browser_fill_answer(id request)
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
                @"username": [entry evaluatedValueForAttributeWithKey:kKPKUsernameKey] ?: @"",
                @"password": [entry evaluatedValueForAttributeWithKey:kKPKPasswordKey].length > 0 ? @YES : @NO,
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
            return @{ @"ok": @YES, @"username": [entry evaluatedValueForAttributeWithKey:kKPKUsernameKey] ?: @"",
                      @"password": [entry evaluatedValueForAttributeWithKey:kKPKPasswordKey] ?: @"" };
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
 * serve_client — read one request, answer it and hang up. Runs on the
 * socket's queue; the answer is made on the main thread.
 *
 * Inputs:
 *   client      — the connected socket, closed here
 *   requirement — who may ask (browser_requirement)
 *
 * Output: none.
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
        NSLog(@"browser_fill: refused a caller that is not Browser");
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
            answer = browser_fill_answer(request);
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
 * listening_socket — Vault's socket, replacing one a Vault that crashed
 * left behind.
 *
 * Inputs: none
 * Output: the descriptor, or -1 (logged).
 */
static int
listening_socket(void)
{
    struct sockaddr_un address;
    if (vault_socket_address(NSHomeDirectory().fileSystemRepresentation, &address) != 0) {
        NSLog(@"browser_fill: the socket's path is too long");
        return -1;
    }
    NSString *folder = [@(address.sun_path) stringByDeletingLastPathComponent];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES
                                             attributes:@{ NSFilePosixPermissions: @0700 } error:NULL];
    unlink(address.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0 || bind(fd, (struct sockaddr *)&address, sizeof address) != 0 || chmod(address.sun_path, 0600) != 0 || listen(fd, 8) != 0) {
        NSLog(@"browser_fill: cannot listen: %s", strerror(errno));
        if (fd >= 0) {
            close(fd);
        }
        return -1;
    }
    return fd;
}

void
browser_fill_start(void)
{
    /* Kept for the life of the app: the socket is never closed.           */
    static dispatch_source_t source;
    if (source != NULL) {
        return;
    }
    id requirement = browser_requirement();
    if (requirement == nil) {
        NSLog(@"browser_fill: idle: Vault is not signed with a certificate, so Browser cannot be recognised");
        return;
    }
    int fd = listening_socket();
    if (fd < 0) {
        return;
    }
    dispatch_queue_t io = dispatch_queue_create("io.camb.hermit.vault.browser-fill", DISPATCH_QUEUE_SERIAL);
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, io);
    dispatch_source_set_event_handler(source, ^{
        int client = accept(fd, NULL, NULL);
        if (client >= 0) {
            serve_client(client, requirement);
        }
    });
    dispatch_resume(source);
}
