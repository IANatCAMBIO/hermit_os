/*
 * package.m — packages, sent to and fetched from Google Drive whole.
 */
#import "package.h"

#import <CommonCrypto/CommonDigest.h>

#import "provider_item.h"

NSString *const package_tag = @"drives_package";

static NSString *const package_part_tag = @"drives_part";
static NSString *const unfinished = @"unfinished";

/* What a part is: the values of package_part_tag.  Google Drive has neither
 * symbolic links nor permissions; a link is kept as a file that holds where
 * it leads. */
static NSString *const part_folder = @"folder";
static NSString *const part_file = @"file";
static NSString *const part_program = @"program";
static NSString *const part_link = @"link";

static const NSInteger transfers_max = 4;
enum { read_chunk = 1 << 20 };

/*
 * package_is — see package.h.
 */
BOOL
package_is(drive_file *file)
{
    return file.is_folder && file.tags[package_tag] != nil;
}

/*
 * package_is_unfinished — see package.h.
 */
BOOL
package_is_unfinished(drive_file *file)
{
    return [file.tags[package_tag] isEqualToString:unfinished];
}

/*
 * package_is_part — see package.h.
 */
BOOL
package_is_part(drive_file *file)
{
    return file.tags[package_part_tag] != nil;
}

/*
 * package_unfinished_tags — see package.h.
 */
NSDictionary<NSString *, NSString *> *
package_unfinished_tags(void)
{
    return @{ package_tag : unfinished };
}

/*
 * package_finished_tags — see package.h.
 */
NSDictionary<NSString *, NSString *> *
package_finished_tags(void)
{
    return @{ package_tag : NSUUID.UUID.UUIDString };
}

/*
 * package_unwanted — see package.h.
 */
BOOL
package_unwanted(NSString *name)
{
    return [name isEqualToString:@".DS_Store"] || [name hasPrefix:@"._"];
}

/* MD5 is what Google Drive gives; it guards against nothing here. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

/*
 * package_same_bytes — see package.h.
 */
BOOL
package_same_bytes(drive_file *file, NSURL *local)
{
    NSFileHandle *from = [NSFileHandle fileHandleForReadingFromURL:local error:NULL];
    NSMutableString *sum = [NSMutableString string];
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5_CTX state;
    NSData *chunk;
    BOOL more = from != nil && file.md5 != nil;

    if (!more) {
        return NO;
    }
    CC_MD5_Init(&state);
    while (more) {
        @autoreleasepool {
            chunk = [from readDataUpToLength:read_chunk error:NULL];
            CC_MD5_Update(&state, chunk.bytes, (CC_LONG)chunk.length);
            more = chunk.length > 0;
        }
    }
    CC_MD5_Final(digest, &state);
    [from closeAndReturnError:NULL];
    for (size_t i = 0; i < sizeof(digest); i++) {
        [sum appendFormat:@"%02x", digest[i]];
    }
    return chunk != nil && [sum isEqualToString:file.md5];
}

#pragma clang diagnostic pop

/*
 * part_kind — what a part of a package here is.
 *
 * Inputs:
 *   local — the part
 *
 * Output: the value for package_part_tag, or nil for what cannot be sent (a
 * socket, a pipe).
 */
static NSString *
part_kind(NSURL *local)
{
    NSDictionary<NSURLResourceKey, id> *is =
        [local resourceValuesForKeys:@[ NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey, NSURLIsRegularFileKey ]
                               error:NULL];

    if ([is[NSURLIsSymbolicLinkKey] boolValue]) {
        return part_link;
    }
    if ([is[NSURLIsDirectoryKey] boolValue]) {
        return part_folder;
    }
    if (![is[NSURLIsRegularFileKey] boolValue]) {
        return nil;
    }
    return [NSFileManager.defaultManager isExecutableFileAtPath:local.path] ? part_program : part_file;
}

/* One package on its way.  Its methods wait for Google, so they run on a
 * queue of its own; the parts' bytes go a few at a time. */
@interface package_transfer : NSObject
@end

@implementation package_transfer {
    drive_client *_client;
    NSString *_shared_drive;
    NSProgress *_progress;
    NSOperationQueue *_transfers;
    NSError *_error;                    /* the first; under @synchronized (self) */
}

/*
 * init_with_client:shared_drive:progress: — a transfer.
 *
 * Inputs:
 *   client, shared_drive, progress — as for package_send
 *
 * Output: the transfer.
 */
- (instancetype)
init_with_client:(drive_client *)client shared_drive:(NSString *)shared_drive progress:(NSProgress *)progress
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _client = client;
    _shared_drive = [shared_drive copy];
    _progress = progress;
    _transfers = [[NSOperationQueue alloc] init];
    _transfers.maxConcurrentOperationCount = transfers_max;
    return self;
}

/*
 * fail: — remember what went wrong, if it is the first; the rest stops.
 *
 * Inputs:
 *   error — the error; nil does nothing
 */
- (void)
fail:(NSError *)error
{
    @synchronized (self) {
        _error = _error ?: error;
    }
}

/*
 * stopped — whether to go no further.
 *
 * Output: YES after an error or once cancelled.
 */
- (BOOL)
stopped
{
    if (_progress.cancelled) {
        [self fail:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]];
    }
    @synchronized (self) {
        return _error != nil;
    }
}

/*
 * finish — wait for the parts under way.
 *
 * Output: the first error, or nil.
 */
- (NSError *)
finish
{
    [_transfers waitUntilAllOperationsAreFinished];
    @synchronized (self) {
        return _error;
    }
}

/*
 * wait_for: — ask Google something and wait for the answer.
 *
 * Inputs:
 *   ask — asks it, handing on the handler it is given
 *
 * Output: the answer, or nil after an error, which is remembered.
 */
- (id)
wait_for:(void (^)(void (^done)(id answer, NSError *error)))ask
{
    dispatch_semaphore_t answered = dispatch_semaphore_create(0);
    __block id found = nil;

    ask(^(id answer, NSError *error) {
        found = answer;
        [self fail:error];
        dispatch_semaphore_signal(answered);
    });
    dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
    return found;
}

/*
 * transfer: — do one part's work beside others, and count it.
 *
 * Inputs:
 *   work — the work
 */
- (void)
transfer:(void (^)(void))work
{
    @synchronized (self) {
        _progress.totalUnitCount++;
    }
    [_transfers addOperationWithBlock:^{
        if (![self stopped]) {
            work();
        }
        @synchronized (self) {
            self->_progress.completedUnitCount++;
        }
    }];
}

/*
 * parts_of: — the parts in a folder of a package in Google Drive.
 *
 * Inputs:
 *   folder — the folder's id
 *
 * Output: them, or nil after an error.  Files put there by other means are
 * not among them.
 */
- (NSArray<drive_file *> *)
parts_of:(NSString *)folder
{
    NSArray<drive_file *> *files = [self wait_for:^(void (^done)(id, NSError *)) {
        [self->_client list_folder:folder shared_drive:self->_shared_drive each:nil done:done];
    }];

    return [files filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(drive_file *file, NSDictionary *bindings) {
            return package_is_part(file);
        }]];
}

/*
 * send_file:kind:folder:known: — one part's bytes, and what it is.
 *
 * Inputs:
 *   local  — the part
 *   kind   — what it is
 *   folder — the id of the folder it goes in
 *   known  — what is there under its name, or nil
 */
- (void)
send_file:(NSURL *)local kind:(NSString *)kind folder:(NSString *)folder known:(drive_file *)known
{
    NSDictionary *tags = @{ package_part_tag : kind };
    NSURL *bytes = local, *target = nil;

    if ([kind isEqualToString:part_link]) {
        NSError *error = nil;
        NSString *leads = [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:local.path error:&error];

        target = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (leads == nil || ![leads writeToURL:target atomically:NO encoding:NSUTF8StringEncoding error:&error]) {
            [self fail:error];
            return;
        }
        bytes = target;
    }
    if (known == nil) {
        [self wait_for:^(void (^done)(id, NSError *)) {
            [self->_client upload:bytes name:provider_drive_name(local.lastPathComponent) parent:folder tags:tags
                             done:done];
        }];
    } else {
        if (!package_same_bytes(known, bytes)) {
            [self wait_for:^(void (^done)(id, NSError *)) {
                [self->_client replace:known.ident contents:bytes done:done];
            }];
        }
        if (![known.tags[package_part_tag] isEqualToString:kind]) {
            [self change:known values:@{ drive_tags_field : tags }];
        }
    }
    if (target != nil) {
        [NSFileManager.defaultManager removeItemAtURL:target error:NULL];
    }
}

/*
 * change:values: — change what Google has of a part.
 *
 * Inputs:
 *   part   — the part
 *   values — the new values
 */
- (void)
change:(drive_file *)part values:(NSDictionary *)values
{
    [self wait_for:^(void (^done)(id, NSError *)) {
        [self->_client change:part.ident values:values add_parent:nil remove_parents:nil done:done];
    }];
}

/*
 * send_folder:to: — a folder of the package, and all in it.
 *
 * Inputs:
 *   local  — the folder
 *   folder — the id of the one in Google Drive
 */
- (void)
send_folder:(NSURL *)local to:(NSString *)folder
{
    NSError *error = nil;
    NSArray<NSURL *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtURL:local
                                                            includingPropertiesForKeys:nil options:0 error:&error];
    NSMutableArray<drive_file *> *left = [[self parts_of:folder] mutableCopy];

    [self fail:entries == nil ? error : nil];
    for (NSURL *entry in entries) {
        NSString *kind = part_kind(entry), *name = provider_drive_name(entry.lastPathComponent);
        BOOL directory = [kind isEqualToString:part_folder];
        drive_file *known = nil;

        if ([self stopped]) {
            return;
        }
        if (kind == nil || package_unwanted(entry.lastPathComponent)) {
            continue;
        }
        for (drive_file *part in left) {
            if ([part.name isEqualToString:name] && part.is_folder == directory) {
                known = part;
                break;
            }
        }
        if (known != nil) {
            [left removeObjectIdenticalTo:known];
        }
        if (directory) {
            known = known ?: [self wait_for:^(void (^done)(id, NSError *)) {
                [self->_client create_folder:name parent:folder tags:@{ package_part_tag : kind } done:done];
            }];
            if (known != nil) {
                [self send_folder:entry to:known.ident];
            }
        } else {
            [self transfer:^{
                [self send_file:entry kind:kind folder:folder known:known];
            }];
        }
    }
    for (drive_file *part in left) {
        if ([self stopped]) {
            return;
        }
        [self change:part values:@{ @"trashed" : @YES }];
    }
}

/*
 * fetch_file:to: — one part.
 *
 * Inputs:
 *   part  — the part
 *   local — where it goes
 */
- (void)
fetch_file:(drive_file *)part to:(NSURL *)local
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *kind = part.tags[package_part_tag];
    NSError *error = nil;
    BOOL ok;
    NSURL *bytes = [self wait_for:^(void (^done)(id, NSError *)) {
        [self->_client download:part.ident progress:[NSProgress discreteProgressWithTotalUnitCount:1] done:done];
    }];

    if (bytes == nil) {
        return;
    }
    if ([kind isEqualToString:part_link]) {
        NSString *leads = [NSString stringWithContentsOfURL:bytes encoding:NSUTF8StringEncoding error:&error];

        ok = leads != nil && [files createSymbolicLinkAtPath:local.path withDestinationPath:leads error:&error];
        [files removeItemAtURL:bytes error:NULL];
    } else {
        int mode = [kind isEqualToString:part_program] ? 0755 : 0644;

        ok = [files moveItemAtURL:bytes toURL:local error:&error] &&
             [files setAttributes:@{ NSFilePosixPermissions : @(mode) } ofItemAtPath:local.path error:&error];
    }
    [self fail:ok ? nil : error];
}

/*
 * fetch_folder:to: — a folder of the package, and all in it.
 *
 * Inputs:
 *   folder — the folder's id
 *   local  — where it goes; not there yet
 */
- (void)
fetch_folder:(NSString *)folder to:(NSURL *)local
{
    NSError *error = nil;
    NSMutableSet<NSString *> *names = [NSMutableSet setWithObjects:@"", @".", @"..", nil];

    if (![NSFileManager.defaultManager createDirectoryAtURL:local withIntermediateDirectories:NO attributes:nil
                                                      error:&error]) {
        [self fail:error];
        return;
    }
    for (drive_file *part in [self parts_of:folder]) {
        NSString *name = provider_local_name(part.name);
        NSURL *place = [local URLByAppendingPathComponent:name isDirectory:part.is_folder];

        if ([self stopped]) {
            return;
        }
        if ([names containsObject:name]) {
            continue;
        }
        [names addObject:name];
        if (part.is_folder) {
            [self fetch_folder:part.ident to:place];
        } else {
            [self transfer:^{
                [self fetch_file:part to:place];
            }];
        }
    }
}

@end

/*
 * package_queue — where a package's transfer waits for Google.
 *
 * Output: a new queue.
 */
static dispatch_queue_t
package_queue(void)
{
    return dispatch_queue_create("io.camb.hermit.drives.package", DISPATCH_QUEUE_SERIAL);
}

/*
 * package_send — see package.h.
 */
void
package_send(NSURL *local, NSString *folder, drive_client *client, NSString *shared_drive, NSProgress *progress,
             void (^done)(NSError *error))
{
    package_transfer *transfer = [[package_transfer alloc] init_with_client:client shared_drive:shared_drive
                                                                   progress:progress];

    dispatch_async(package_queue(), ^{
        [transfer send_folder:local to:folder];
        done([transfer finish]);
    });
}

/*
 * package_fetch — see package.h.
 */
void
package_fetch(NSString *folder, drive_client *client, NSString *shared_drive, NSProgress *progress,
              void (^done)(NSURL *local, NSError *error))
{
    package_transfer *transfer = [[package_transfer alloc] init_with_client:client shared_drive:shared_drive
                                                                   progress:progress];
    NSURL *local = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString
                                                                                    isDirectory:YES];

    dispatch_async(package_queue(), ^{
        NSError *error;

        [transfer fetch_folder:folder to:local];
        error = [transfer finish];
        if (error != nil) {
            [NSFileManager.defaultManager removeItemAtURL:local error:NULL];
        }
        done(error == nil ? local : nil, error);
    });
}
