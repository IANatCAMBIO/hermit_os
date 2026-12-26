/*
 * fakes.h — stand-ins for Google Drive, the sign-in and macOS's mounts, so
 * that a test reaches none of them.  Included once by each test program that
 * needs them.
 */
#ifndef DRIVES_FAKES_H
#define DRIVES_FAKES_H

#import <CommonCrypto/CommonDigest.h>

#import "drive_client.h"
#import "mounts.h"

/* ── The sign-in ────────────────────────────────────────────────────────── */

@interface fake_session : google_session
@property (nonatomic) BOOL signed_in;
@property (nonatomic) BOOL has_client;
@end

@implementation fake_session

@synthesize signed_in = _signed_in, has_client = _has_client;

/*
 * token: — a made-up token, while signed in.
 */
- (void)
token:(google_token_handler)done
{
    if (self.signed_in) {
        done(@"token", nil);
    } else {
        done(nil, google_error_make(google_error_signed_out, @"signed out"));
    }
}

@end

/* ── Google Drive ───────────────────────────────────────────────────────── */

/* Answers every request of a client made with fake_google_client.  Its state
 * is one for the program; use it under @synchronized (fake_google.class). */
@interface fake_google : NSURLProtocol
@end

/* The files, as the API gives them, by id; a file's bytes are under "bytes". */
static NSMutableDictionary<NSString *, NSMutableDictionary *> *fake_files;
/* Each request: "GET /drive/v3/files/x". */
static NSMutableArray<NSString *> *fake_requests;
/* What the next answer about files is to be instead: a status and a reason. */
static NSInteger fake_failure;
/* How many answers are to be good before that. */
static NSInteger fake_failure_after;
static NSString *fake_failure_reason;
/* The answer to "what has changed": entries as the API gives them. */
static NSArray<NSDictionary *> *fake_changes;

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

/*
 * fake_md5 — the checksum Google gives a file.
 *
 * Inputs:
 *   bytes — what it holds
 *
 * Output: 32 hexadecimal digits.
 */
static inline NSString *
fake_md5(NSString *bytes)
{
    NSData *data = [bytes dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    NSMutableString *sum = [NSMutableString string];

    CC_MD5(data.bytes, (CC_LONG)data.length, digest);
    for (size_t i = 0; i < sizeof(digest); i++) {
        [sum appendFormat:@"%02x", digest[i]];
    }
    return sum;
}

#pragma clang diagnostic pop

/*
 * fake_file — put a file in the drive.
 *
 * Inputs:
 *   ident, name, type, parent — what the file is; parent nil for none
 *   bytes — what it holds; nil for a folder or a Google document
 *
 * Output: the file, to add to.
 */
static inline NSMutableDictionary *
fake_file(NSString *ident, NSString *name, NSString *type, NSString *parent, NSString *bytes)
{
    NSMutableDictionary *file = [@{ @"id" : ident, @"name" : name, @"mimeType" : type,
                                    @"modifiedTime" : @"2026-12-01T10:00:00.000Z",
                                    @"createdTime" : @"2026-11-01T10:00:00Z",
                                    @"trashed" : @NO } mutableCopy];

    if (parent != nil) {
        file[@"parents"] = @[ parent ];
    }
    if (bytes != nil) {
        file[@"bytes"] = bytes;
        file[@"size"] = [NSString stringWithFormat:@"%lu", (unsigned long)bytes.length];
        file[@"md5Checksum"] = fake_md5(bytes);
    }
    @synchronized (fake_google.class) {
        fake_files = fake_files ?: [NSMutableDictionary dictionary];
        fake_files[ident] = file;
    }
    return file;
}

/*
 * fake_file_value — a file's value, now.
 *
 * Inputs:
 *   ident — the file
 *   key   — the value's name
 *
 * Output: the value.
 */
static inline id
fake_file_value(NSString *ident, NSString *key)
{
    @synchronized (fake_google.class) {
        return fake_files[ident][key];
    }
}

/*
 * fake_google_client — a client that talks to the stand-in.
 *
 * Inputs:
 *   session — the sign-in
 *
 * Output: the client.
 */
static inline drive_client *
fake_google_client(fake_session *session)
{
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;

    configuration.protocolClasses = @[ fake_google.class ];
    fake_requests = [NSMutableArray array];
    return [[drive_client alloc] init_with_configuration:configuration session:session];
}

@implementation fake_google

/*
 * canInitWithRequest: — whether to answer a request: always.
 *
 * Inputs:
 *   request — the request
 *
 * Output: YES.
 */
+ (BOOL)
canInitWithRequest:(NSURLRequest *)request
{
    return YES;
}

/*
 * canonicalRequestForRequest: — a request as it is.
 *
 * Inputs:
 *   request — the request
 *
 * Output: the same.
 */
+ (NSURLRequest *)
canonicalRequestForRequest:(NSURLRequest *)request
{
    return request;
}

/*
 * stopLoading — nothing to stop: the answer is sent at once.
 */
- (void)
stopLoading
{
}

/*
 * body — what the request carries.
 */
- (NSData *)
body
{
    NSInputStream *stream = self.request.HTTPBodyStream;
    NSMutableData *body = [NSMutableData dataWithData:self.request.HTTPBody ?: [NSData data]];
    uint8_t part[4096];
    NSInteger length;

    [stream open];
    while (stream != nil && (length = [stream read:part maxLength:sizeof(part)]) > 0) {
        [body appendBytes:part length:(NSUInteger)length];
    }
    return body;
}

/*
 * answer:data: — send an answer.
 */
- (void)
answer:(NSInteger)status data:(NSData *)data
{
    [self.client URLProtocol:self
          didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status
                                                        HTTPVersion:@"HTTP/1.1" headerFields:@{}]
          cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:data];
    [self.client URLProtocolDidFinishLoading:self];
}

/*
 * answer_json: — send an object.
 */
- (void)
answer_json:(NSDictionary *)json
{
    [self answer:200 data:[NSJSONSerialization dataWithJSONObject:json options:0 error:NULL]];
}

/*
 * refuse:reason: — send a refusal.
 */
- (void)
refuse:(NSInteger)status reason:(NSString *)reason
{
    [self answer:status data:[NSJSONSerialization dataWithJSONObject:@{
        @"error" : @{ @"message" : @"refused", @"errors" : @[ @{ @"reason" : reason } ] } } options:0 error:NULL]];
}

/*
 * change:query:values: — a PATCH's effect on a file.
 */
- (void)
change:(NSMutableDictionary *)file query:(NSDictionary<NSString *, NSString *> *)query values:(NSDictionary *)values
{
    NSMutableDictionary *tags = [file[drive_tags_field] ?: @{} mutableCopy];

    /* Tags not named in a change stay as they are. */
    [tags addEntriesFromDictionary:values[drive_tags_field] ?: @{}];
    [file addEntriesFromDictionary:values];
    file[drive_tags_field] = tags;
    if (query[@"addParents"] != nil) {
        file[@"parents"] = @[ query[@"addParents"] ];
    }
}

/*
 * startLoading — answer the request as the API would.  Lists come two to a
 * page, so that what reads them has to ask for the rest.
 */
- (void)
startLoading
{
    @synchronized (fake_google.class) {
        NSURLComponents *url = [NSURLComponents componentsWithURL:self.request.URL resolvingAgainstBaseURL:NO];
        NSString *method = self.request.HTTPMethod, *path = url.path, *ident = path.lastPathComponent;
        NSMutableDictionary<NSString *, NSString *> *query = [NSMutableDictionary dictionary];
        BOOL upload = [path hasPrefix:@"/upload/"];
        NSData *body = [self body];
        NSDictionary *json = body.length > 0 ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;

        for (NSURLQueryItem *item in url.queryItems) {
            query[item.name] = item.value;
        }
        [fake_requests addObject:[NSString stringWithFormat:@"%@ %@", method, path]];
        if (fake_failure != 0 && fake_failure_after-- <= 0) {
            NSInteger status = fake_failure;

            fake_failure = 0;
            fake_failure_after = 0;
            [self refuse:status reason:fake_failure_reason];
        } else if ([path hasSuffix:@"/changes/startPageToken"]) {
            [self answer_json:@{ @"startPageToken" : @"mark-1" }];
        } else if ([path hasSuffix:@"/changes"]) {
            if ([query[@"pageToken"] isEqualToString:@"old"]) {
                [self refuse:400 reason:@"invalid"];
            } else {
                [self answer_json:@{ @"newStartPageToken" : @"mark-2", @"changes" : fake_changes ?: @[] }];
            }
        } else if ([method isEqualToString:@"GET"] &&
                   ([path hasSuffix:@"/files"] || [path hasSuffix:@"/drives"])) {
            [self list:query drives:[path hasSuffix:@"/drives"]];
        } else if ([method isEqualToString:@"POST"]) {
            [self create:body json:json upload:upload];
        } else if (fake_files[ident] == nil) {
            [self refuse:404 reason:@"notFound"];
        } else if ([query[@"alt"] isEqualToString:@"media"]) {
            [self answer:200 data:[fake_files[ident][@"bytes"] dataUsingEncoding:NSUTF8StringEncoding]];
        } else {
            if ([method isEqualToString:@"PATCH"] && upload) {
                NSDictionary *tags = fake_files[ident][drive_tags_field];

                fake_file(ident, fake_files[ident][@"name"], fake_files[ident][@"mimeType"],
                          [fake_files[ident][@"parents"] firstObject],
                          [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding])[drive_tags_field] =
                    tags;
            } else if ([method isEqualToString:@"PATCH"]) {
                [self change:fake_files[ident] query:query values:json];
            }
            [self answer_json:fake_files[ident]];
        }
    }
}

/*
 * list:drives: — a page of a folder's files, or of the shared drives.
 */
- (void)
list:(NSDictionary<NSString *, NSString *> *)query drives:(BOOL)drives
{
    NSMutableArray *found = [NSMutableArray array];
    NSUInteger from = (NSUInteger)query[@"pageToken"].integerValue;
    NSMutableDictionary *answer = [NSMutableDictionary dictionary];

    for (NSString *ident in [fake_files.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *file = fake_files[ident];
        NSString *parent = [file[@"parents"] firstObject];
        /* My Drive's top folder goes by both names. */
        BOOL inside = parent != nil && ([query[@"q"] hasPrefix:[NSString stringWithFormat:@"'%@'", parent]] ||
                                        ([parent isEqualToString:@"top"] && [query[@"q"] hasPrefix:@"'root'"]));

        /* A search by tag names its value. */
        if ([query[@"q"] containsString:@"appProperties has"] &&
            [[file[drive_tags_field] allValues] indexOfObjectPassingTest:^BOOL(id value, NSUInteger i, BOOL *stop) {
                return [query[@"q"] containsString:[NSString stringWithFormat:@"value='%@'", value]];
            }] == NSNotFound) {
            continue;
        }
        if (drives ? [file[@"mimeType"] isEqual:@"drive"] : inside && ![file[@"trashed"] boolValue]) {
            [found addObject:file];
        }
    }
    if (from + 2 < found.count) {
        answer[@"nextPageToken"] = [NSString stringWithFormat:@"%lu", (unsigned long)from + 2];
    }
    answer[drives ? @"drives" : @"files"] = [found subarrayWithRange:NSMakeRange(from, MIN(2, found.count - from))];
    [self answer_json:answer];
}

/*
 * create:json:upload: — a new folder, or a file from a multipart body.
 */
- (void)
create:(NSData *)body json:(NSDictionary *)json upload:(BOOL)upload
{
    NSString *bytes = nil, *ident = [NSString stringWithFormat:@"new-%lu", (unsigned long)fake_files.count];

    if (upload) {
        NSString *type = [self.request valueForHTTPHeaderField:@"Content-Type"];
        NSString *line = [@"--" stringByAppendingString:[type componentsSeparatedByString:@"boundary="].lastObject];
        NSArray<NSString *> *parts = [[[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding]
            componentsSeparatedByString:line];
        NSString *about = [parts[1] componentsSeparatedByString:@"\r\n\r\n"][1];
        NSString *held = [parts[2] substringFromIndex:NSMaxRange([parts[2] rangeOfString:@"\r\n\r\n"])];

        json = [NSJSONSerialization JSONObjectWithData:[about dataUsingEncoding:NSUTF8StringEncoding] options:0
                                                 error:NULL];
        bytes = [held substringToIndex:held.length - 2];
    }
    NSMutableDictionary *file = fake_file(ident, json[@"name"], json[@"mimeType"] ?: @"text/plain",
                                          [json[@"parents"] firstObject], bytes);

    file[drive_tags_field] = json[drive_tags_field] ?: @{};
    [self answer_json:file];
}

@end

/* ── macOS's mounts ─────────────────────────────────────────────────────── */

@interface fake_mounts : mounts
@property (nonatomic, readonly) NSMutableArray<mount_record *> *mounted;
@property (nonatomic, copy) NSString *kept;     /* what the next unmount keeps    */
@property (nonatomic) BOOL refuses;             /* the next mount fails           */
@property (nonatomic) BOOL not_allowed;         /* mounts are off, as at first    */
@end

@implementation fake_mounts

/*
 * init — nothing mounted yet.
 *
 * Output: the mounts.
 */
- (instancetype)
init
{
    self = [super init];
    _mounted = [NSMutableArray array];
    return self;
}

/*
 * list: — see mounts.h.  All are allowed, or none.
 */
- (void)
list:(void (^)(NSArray<mount_record *> *mounted, NSError *error))done
{
    for (mount_record *mount in self.mounted) {
        mount.allowed = !self.not_allowed;
    }
    done([self.mounted copy], nil);
}

/*
 * mount:name:done: — see mounts.h.  A mount's folder is an ordinary one in
 * the scratch home folder.
 */
- (void)
mount:(NSString *)ident name:(NSString *)name done:(void (^)(NSError *error))done
{
    mount_record *mount = [[mount_record alloc] init];

    if (self.refuses) {
        self.refuses = NO;
        done([NSError errorWithDomain:NSCocoaErrorDomain code:1
                             userInfo:@{ NSLocalizedDescriptionKey : @"macOS said no." }]);
        return;
    }
    mount.ident = ident;
    mount.name = name;
    mount.folder = [NSHomeDirectory() stringByAppendingFormat:@"/Library/CloudStorage/Drives-%@",
                                                              [name stringByReplacingOccurrencesOfString:@" "
                                                                                              withString:@""]];
    [NSFileManager.defaultManager createDirectoryAtPath:mount.folder withIntermediateDirectories:YES attributes:nil
                                                  error:NULL];
    [self.mounted addObject:mount];
    done(nil);
}

/*
 * unmount:done: — see mounts.h.
 */
- (void)
unmount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done
{
    for (mount_record *each in [self.mounted copy]) {
        if ([each.ident isEqualToString:mount.ident]) {
            [self.mounted removeObject:each];
        }
    }
    done(self.kept, nil);
    self.kept = nil;
}

/*
 * poll — nothing to ask.
 */
- (void)
poll
{
}

/*
 * signed_in — nothing to wake.
 */
- (void)
signed_in
{
}

@end

#endif /* DRIVES_FAKES_H */
