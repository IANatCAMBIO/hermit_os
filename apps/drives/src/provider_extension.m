/*
 * provider_extension.m — the File Provider extension.
 */
#import "provider_extension.h"

#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#include <unistd.h>
#include <uuid/uuid.h>

#import "drive_client.h"
#import "package.h"
#import "provider_enumerators.h"
#import "provider_error.h"

typedef void (^changed_handler)(NSFileProviderItem item, NSFileProviderItemFields pending, BOOL fetch, NSError *error);

/* The least time between two requests to macOS to try again what failed. */
static const NSTimeInterval signal_spacing = 30;

/* Marks a new file with the request of macOS's that made it. */
static NSString *const creation_tag = @"drives_creation";

/*
 * creation_word — what to tag a new file with.  macOS gives an item it has
 * made the same identifier when it asks again after a crash or a lost
 * answer; it is only this Mac's, so the Mac is in the word too.
 *
 * Inputs:
 *   ident — the template's identifier
 *
 * Output: 64 hexadecimal digits.
 */
static NSString *
creation_word(NSFileProviderItemIdentifier ident)
{
    const struct timespec wait = { 5, 0 };
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    NSMutableString *word = [NSMutableString string];
    NSMutableData *about;
    uuid_t mac;

    if (gethostuuid(mac, &wait) != 0) {
        uuid_clear(mac);
    }
    about = [NSMutableData dataWithBytes:mac length:sizeof(mac)];
    [about appendData:[ident dataUsingEncoding:NSUTF8StringEncoding]];
    CC_SHA256(about.bytes, (CC_LONG)about.length, digest);
    for (size_t i = 0; i < sizeof(digest); i++) {
        [word appendFormat:@"%02x", digest[i]];
    }
    return word;
}

/*
 * is_directory — whether contents macOS hands over are a package's.
 *
 * Inputs:
 *   contents — the contents; may be nil
 *
 * Output: YES for a folder.
 */
static BOOL
is_directory(NSURL *contents)
{
    NSNumber *directory = nil;

    [contents getResourceValue:&directory forKey:NSURLIsDirectoryKey error:NULL];
    return directory.boolValue;
}

/*
 * read_only_error — the answer to a change in a read-only mount.
 *
 * Output: the error.
 */
static NSError *
read_only_error(void)
{
    return provider_error_make(NSFileProviderErrorCannotSynchronize, @"This drive is mounted read only.");
}

/*
 * one_step — a progress that is done when its one unit is.
 *
 * Output: the progress.
 */
static NSProgress *
one_step(void)
{
    return [NSProgress discreteProgressWithTotalUnitCount:1];
}

@implementation provider_extension {
    provider_mount *_mount;
}

/*
 * initWithDomain: — the extension for one mount.
 *
 * Inputs:
 *   domain — the mount
 *
 * Output: the extension.
 */
- (instancetype)
initWithDomain:(NSFileProviderDomain *)domain
{
    NSFileProviderManager *manager = [NSFileProviderManager managerForDomain:domain];
    provider_health *health = [[provider_health alloc]
        init_with_signal:^(NSFileProviderErrorCode code, void (^done)(NSError *)) {
            [manager signalErrorResolved:provider_error_make(code, @"") completionHandler:done];
        } spacing:signal_spacing];

    os_log(provider_health_log(), "started for %{public}@", domain.identifier);
    return [self init_with_mount:[[provider_mount alloc] init_with_ident:domain.identifier name:domain.displayName
                                                                  client:drive_client.shared health:health]];
}

/*
 * init_with_mount: — see provider_extension.h.
 */
- (instancetype)
init_with_mount:(provider_mount *)mount
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _mount = mount;
    return self;
}

/*
 * invalidate — macOS is done with this one; there is nothing to stop.
 */
- (void)
invalidate
{
}

/* ── Reading ────────────────────────────────────────────────────────────── */

/*
 * itemForIdentifier:request:completionHandler: — what a file is.
 *
 * Inputs:
 *   ident   — its identifier
 *   request — who asks
 *   done    — called with it, or an error
 *
 * Output: the progress.
 */
- (NSProgress *)
itemForIdentifier:(NSFileProviderItemIdentifier)ident request:(NSFileProviderRequest *)request
completionHandler:(void (^)(NSFileProviderItem, NSError *))done
{
    NSProgress *progress = one_step();

    [_mount find:ident done:^(provider_item *item, NSError *error) {
        progress.completedUnitCount = 1;
        done(item, [self->_mount.health failed:error ident:ident doing:@"looking up"]);
    }];
    return progress;
}

/*
 * enumeratorForContainerItemIdentifier:request:error: — something that lists
 * a folder, or follows what changes in the mount.
 *
 * Inputs:
 *   ident   — the folder, or one of macOS's own containers
 *   request — who asks
 *   error   — not used
 *
 * Output: the enumerator.
 */
- (id<NSFileProviderEnumerator>)
enumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)ident request:(NSFileProviderRequest *)request
error:(NSError **)error
{
    if ([ident isEqualToString:NSFileProviderWorkingSetContainerItemIdentifier]) {
        return [[change_enumerator alloc] init_with_mount:_mount];
    }
    return [[folder_enumerator alloc] init_with_mount:_mount folder:ident];
}

/*
 * fetchContentsForItemWithIdentifier:version:request:completionHandler: — a
 * file is opened: download it.
 *
 * Inputs:
 *   ident   — the file
 *   version — not used by macOS yet
 *   request — who asks
 *   done    — called with a file of the bytes, which macOS takes, or an error
 *
 * Output: the progress; cancelling it stops the download.
 */
- (NSProgress *)
fetchContentsForItemWithIdentifier:(NSFileProviderItemIdentifier)ident version:(NSFileProviderItemVersion *)version
request:(NSFileProviderRequest *)request completionHandler:(void (^)(NSURL *, NSFileProviderItem, NSError *))done
{
    NSProgress *progress = one_step();
    provider_mount *mount = _mount;
    NSDate *asked = [NSDate date];
    void (^fetched)(provider_item *, NSURL *, NSError *) = ^(provider_item *item, NSURL *file, NSError *error) {
        if (file != nil) {
            os_log(provider_health_log(), "downloaded %{public}@ (%{private}@): %lld bytes in %.0f ms", ident,
                   item.filename, item.file.size, -asked.timeIntervalSinceNow * 1000);
            [mount.health worked];
        }
        progress.completedUnitCount = progress.totalUnitCount;
        done(file, file != nil ? item : nil, [mount.health failed:error ident:ident doing:@"downloading"]);
    };

    [_mount find:ident done:^(provider_item *item, NSError *error) {
        if (item == nil) {
            fetched(nil, nil, error);
        } else if (item.web_location != nil) {
            NSURL *file = [NSFileManager.defaultManager.temporaryDirectory
                URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
            NSError *problem = nil;
            BOOL ok = [item.web_location writeToURL:file options:0 error:&problem];

            progress.completedUnitCount = 1;
            done(ok ? file : nil, ok ? item : nil, problem);
        } else if (package_is(item.file)) {
            package_fetch(ident, mount.client, mount.shared_drive, progress, ^(NSURL *local, NSError *problem) {
                fetched(item, local, problem);
            });
        } else {
            [mount.client download:ident progress:progress done:^(NSURL *file, NSError *problem) {
                fetched(item, file, problem);
            }];
        }
    }];
    return progress;
}

/* ── Changing ───────────────────────────────────────────────────────────── */

/*
 * changed:ident:doing:done: — what to do with Google's answer to a change.
 *
 * Inputs:
 *   progress — finished here
 *   ident    — the item it is about
 *   what     — what the change is, for the log
 *   done     — macOS's handler
 *
 * Output: a handler for the client.
 */
- (drive_file_handler)
changed:(NSProgress *)progress ident:(NSFileProviderItemIdentifier)ident doing:(NSString *)what
done:(changed_handler)done
{
    provider_mount *mount = _mount;
    NSDate *asked = [NSDate date];

    return ^(drive_file *file, NSError *error) {
        [mount.folders forget];
        if (file == nil) {
            progress.completedUnitCount = progress.totalUnitCount;
            done(nil, 0, NO, [mount.health failed:error ident:ident doing:what]);
            return;
        }
        os_log(provider_health_log(), "%{public}@ done for %{public}@ (%{private}@): %lld bytes in %.0f ms", what,
               file.ident, file.name, file.size, -asked.timeIntervalSinceNow * 1000);
        [mount.health worked];
        [mount item_for:file done:^(provider_item *item, NSError *problem) {
            progress.completedUnitCount = progress.totalUnitCount;
            done(item, 0, NO, [mount.health failed:problem ident:ident doing:what]);
        }];
    };
}

/*
 * send_package:to:progress:done: — a package's contents, and then the tags
 * that make it a whole one.
 *
 * Inputs:
 *   contents — the package
 *   folder   — its folder in Google Drive
 *   progress — follows it
 *   done     — called with the folder as it is then, or an error
 */
- (void)
send_package:(NSURL *)contents to:(drive_file *)folder progress:(NSProgress *)progress done:(drive_file_handler)done
{
    drive_client *client = _mount.client;

    package_send(contents, folder.ident, client, _mount.shared_drive, progress, ^(NSError *error) {
        if (error != nil) {
            done(nil, error);
        } else {
            [client change:folder.ident values:@{ drive_tags_field : package_finished_tags() } add_parent:nil
                remove_parents:nil done:done];
        }
    });
}

/*
 * make:in:contents:folder:word:progress:done: — make a file or folder in
 * Google Drive, or go on with one that was made before and whose answer
 * macOS never had.
 *
 * Inputs:
 *   name     — its name there
 *   parent   — the id of the folder it goes in
 *   contents — a file's bytes, a package's folder, or nil for a plain folder
 *   folder   — whether it is a folder
 *   word     — its creation_word
 *   progress — follows it
 *   done     — called with it, or an error
 */
- (void)
make:(NSString *)name in:(NSString *)parent contents:(NSURL *)contents folder:(BOOL)folder word:(NSString *)word
progress:(NSProgress *)progress done:(drive_file_handler)done
{
    drive_client *client = _mount.client;
    BOOL package = is_directory(contents);
    NSMutableDictionary *tags = [@{ creation_tag : word } mutableCopy];

    if (package) {
        [tags addEntriesFromDictionary:package_unfinished_tags()];
    }
    /* What to do with the folder or file once it is there. */
    drive_file_handler fill = ^(drive_file *file, NSError *error) {
        if (file == nil || !package) {
            done(file, error);
        } else {
            [self send_package:contents to:file progress:progress done:done];
        }
    };

    [client find_tagged:creation_tag value:word folder:parent shared_drive:_mount.shared_drive
                   done:^(drive_file *made, NSError *error) {
        if (error != nil) {
            done(nil, error);
        } else if (made != nil && made.is_folder == folder && [made.name isEqualToString:name]) {
            os_log(provider_health_log(), "%{public}@ was there from an earlier try", made.ident);
            if (folder || package_same_bytes(made, contents)) {
                fill(made, nil);
            } else {
                [client replace:made.ident contents:contents done:done];
            }
        } else if (folder) {
            [client create_folder:name parent:parent tags:tags done:fill];
        } else {
            [client upload:contents name:name parent:parent tags:tags done:done];
        }
    }];
}

/*
 * createItemBasedOnTemplate:fields:contents:options:request:completionHandler:
 * — a file, folder or package was made in the mount: make it in Google
 * Drive.
 *
 * Inputs:
 *   template — what was made
 *   fields   — what is known of it
 *   contents — a file's bytes or a package's folder; nil for a folder
 *   options  — whether it may be there already
 *   request  — who asks
 *   done     — called with it as Google has it, or an error
 *
 * Output: the progress.
 */
- (NSProgress *)
createItemBasedOnTemplate:(NSFileProviderItem)template fields:(NSFileProviderItemFields)fields
contents:(NSURL *)contents options:(NSFileProviderCreateItemOptions)options request:(NSFileProviderRequest *)request
completionHandler:(changed_handler)done
{
    NSProgress *progress = one_step();
    NSString *parent = [_mount folder_for:template.parentItemIdentifier];
    NSString *name = provider_drive_name(template.filename);
    BOOL dataless = contents == nil && (options & NSFileProviderCreateItemMayAlreadyExist) != 0;
    BOOL folder = contents != nil ? is_directory(contents)
                                  : [template.contentType conformsToType:UTTypeDirectory] &&
                                        !(dataless && [template.contentType conformsToType:UTTypePackage]);
    drive_file_handler changed = [self changed:progress ident:template.itemIdentifier doing:@"making" done:done];

    if (package_unwanted(template.filename) || [template.contentType conformsToType:UTTypeSymbolicLink]) {
        done(nil, 0, NO, provider_error_make(NSFileProviderErrorExcludedFromSync,
                                             @"Google Drive has no place for this kind of file."));
    } else if (!_mount.writable) {
        done(nil, 0, NO, read_only_error());
    } else if (folder || contents != nil) {
        [self make:name in:parent contents:contents folder:folder word:creation_word(template.itemIdentifier)
          progress:progress done:changed];
    } else {
        /* Known to macOS from before, but its bytes are not on this Mac. */
        done(nil, 0, NO, nil);
    }
    return progress;
}

/*
 * modifyItem:baseVersion:changedFields:contents:options:request:completionHandler:
 * — a file was changed, renamed, moved or put in the Trash: do the same in
 * Google Drive.  The bytes go first; the rest is one request.
 *
 * Inputs:
 *   item     — the file as it is now
 *   version  — the version that was changed
 *   fields   — what changed
 *   contents — its new bytes, or a package's folder, if they did
 *   options  — not used
 *   request  — who asks
 *   done     — called with it as Google has it, or an error
 *
 * Output: the progress.
 */
- (NSProgress *)
modifyItem:(NSFileProviderItem)item baseVersion:(NSFileProviderItemVersion *)version
changedFields:(NSFileProviderItemFields)fields contents:(NSURL *)contents
options:(NSFileProviderModifyItemOptions)options request:(NSFileProviderRequest *)request
completionHandler:(changed_handler)done
{
    NSProgress *progress = one_step();
    NSFileProviderItemIdentifier ident = item.itemIdentifier;
    drive_client *client = _mount.client;
    drive_file_handler changed = [self changed:progress ident:ident doing:@"changing" done:done];
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    BOOL moved = (fields & NSFileProviderItemParentItemIdentifier) != 0;
    BOOL trashed = moved && [item.parentItemIdentifier isEqualToString:NSFileProviderTrashContainerItemIdentifier];
    NSString *parent = moved && !trashed ? [_mount folder_for:item.parentItemIdentifier] : nil;

    if (!_mount.writable) {
        done(nil, 0, NO, read_only_error());
        return progress;
    }
    if ((fields & NSFileProviderItemFilename) != 0) {
        values[@"name"] = provider_drive_name(item.filename);
    }
    if (trashed) {
        [self trash:ident progress:progress done:^(NSError *error) {
            done(nil, 0, NO, error);
        }];
        return progress;
    }

    /* The last step: the new name and place.  A date or a tag alone, which
     * Google Drive does not take, changes nothing there. */
    drive_file_handler finish = ^(drive_file *file, NSError *error) {
        if (file == nil) {
            changed(nil, error);
        } else if (values.count == 0 && parent == nil) {
            changed(file, nil);
        } else {
            [client change:ident values:values add_parent:parent remove_parents:parent != nil ? file.parents : nil
                      done:changed];
        }
    };

    if ((fields & NSFileProviderItemContents) != 0 && is_directory(contents)) {
        [client get_file:ident done:^(drive_file *file, NSError *error) {
            if (file == nil) {
                finish(nil, error);
            } else {
                [self send_package:contents to:file progress:progress done:finish];
            }
        }];
    } else if ((fields & NSFileProviderItemContents) != 0 && contents != nil) {
        [client replace:ident contents:contents done:finish];
    } else {
        [client get_file:ident done:finish];
    }
    return progress;
}

/*
 * trash:progress:done: — put a file in Google Drive's trash, where it can be
 * had back for 30 days.  One that is already gone is done.
 *
 * Inputs:
 *   ident    — the file
 *   progress — finished here
 *   done     — called with an error if it failed
 */
- (void)
trash:(NSFileProviderItemIdentifier)ident progress:(NSProgress *)progress done:(void (^)(NSError *))done
{
    provider_mount *mount = _mount;

    [mount.client change:ident values:@{ @"trashed" : @YES } add_parent:nil remove_parents:nil
                    done:^(drive_file *file, NSError *error) {
        BOOL gone = [error.domain isEqualToString:drive_error_domain] && error.code == 404;

        [mount.folders forget];
        [mount forget:ident];
        progress.completedUnitCount = 1;
        if (error == nil) {
            os_log(provider_health_log(), "trashed %{public}@", ident);
            [mount.health worked];
        }
        done(gone ? nil : [mount.health failed:error ident:ident doing:@"trashing"]);
    }];
}

/*
 * deleteItemWithIdentifier:baseVersion:options:request:completionHandler: —
 * a file was deleted: put it in Google Drive's trash.
 *
 * Inputs:
 *   ident   — the file
 *   version — the version deleted
 *   options — not used
 *   request — who asks
 *   done    — called with an error if it failed
 *
 * Output: the progress.
 */
- (NSProgress *)
deleteItemWithIdentifier:(NSFileProviderItemIdentifier)ident baseVersion:(NSFileProviderItemVersion *)version
options:(NSFileProviderDeleteItemOptions)options request:(NSFileProviderRequest *)request
completionHandler:(void (^)(NSError *))done
{
    NSProgress *progress = one_step();

    if (_mount.writable) {
        [self trash:ident progress:progress done:done];
    } else {
        done(read_only_error());
    }
    return progress;
}

/* ── Thumbnails ─────────────────────────────────────────────────────────── */

/*
 * fetchThumbnailsForItemIdentifiers:requestedSize:perThumbnailCompletionHandler:completionHandler:
 * — pictures of files that need not be downloaded for them.  Without one
 * macOS shows the usual icon, so a failure is not reported.
 *
 * Inputs:
 *   idents — the files
 *   size   — the size wanted; Google has one
 *   each   — called for each file, with its picture or nil
 *   done   — called at the end
 *
 * Output: the progress.
 */
- (NSProgress *)
fetchThumbnailsForItemIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)idents requestedSize:(CGSize)size
perThumbnailCompletionHandler:(void (^)(NSFileProviderItemIdentifier, NSData *, NSError *))each
completionHandler:(void (^)(NSError *))done
{
    NSProgress *progress = [NSProgress discreteProgressWithTotalUnitCount:(int64_t)idents.count];
    dispatch_group_t pictures = dispatch_group_create();
    dispatch_queue_t answers = dispatch_queue_create("io.camb.hermit.drives.pictures", DISPATCH_QUEUE_SERIAL);

    for (NSFileProviderItemIdentifier ident in idents) {
        dispatch_group_enter(pictures);
        [_mount find_picture:ident done:^(NSData *picture) {
            dispatch_async(answers, ^{
                each(ident, picture, nil);
                progress.completedUnitCount++;
                dispatch_group_leave(pictures);
            });
        }];
    }
    dispatch_group_notify(pictures, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        done(nil);
    });
    return progress;
}

@end
