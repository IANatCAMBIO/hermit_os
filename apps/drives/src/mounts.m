/*
 * mounts.m — the mounted drives, by way of File Provider's manager.
 */
#import "mounts.h"

#import <FileProvider/FileProvider.h>

#import "shared_subprocess.h"

#include "identity.h"

static NSString *const plugin_tool = @"/usr/bin/pluginkit";
static const NSTimeInterval plugin_limit = 10;
static const int64_t plugin_settles_ns = NSEC_PER_SEC;

@implementation mount_record
@end

@implementation mounts

/*
 * register_extension: — make the extension known to macOS, which forgets it
 * when the app is replaced by another build.
 *
 * Inputs:
 *   done — called on the main thread once macOS has had time to take it in
 */
- (void)
register_extension:(void (^)(void))done
{
    NSString *path = [NSBundle.mainBundle.builtInPlugInsPath
        stringByAppendingPathComponent:@DRIVES_EXTENSION_NAME ".appex"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        shared_subprocess_run(plugin_tool, @[ @"-a", path ], nil, plugin_limit, nil, NULL, NULL, NULL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, plugin_settles_ns), dispatch_get_main_queue(), done);
    });
}

/*
 * read_domains: — ask macOS for its records of the mounts, once.
 *
 * Inputs:
 *   done — called on the main thread with them, or an error
 */
- (void)
read_domains:(void (^)(NSArray<NSFileProviderDomain *> *domains, NSError *error))done
{
    [NSFileProviderManager getDomainsWithCompletionHandler:^(NSArray<NSFileProviderDomain *> *domains,
                                                             NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            done(domains, error);
        });
    }];
}

/*
 * domains: — macOS's records of the mounts; if it does not know the extension
 * it is told of it, and asked again.
 *
 * Inputs:
 *   done — called on the main thread with them, or an error
 */
- (void)
domains:(void (^)(NSArray<NSFileProviderDomain *> *domains, NSError *error))done
{
    [self read_domains:^(NSArray<NSFileProviderDomain *> *domains, NSError *error) {
        if ([error.domain isEqualToString:NSFileProviderErrorDomain] &&
            error.code == NSFileProviderErrorProviderNotFound) {
            [self register_extension:^{
                [self read_domains:done];
            }];
        } else {
            done(domains, error);
        }
    }];
}

/*
 * domain_for: — the record macOS takes for a mount.
 *
 * Inputs:
 *   ident — its identifier
 *   name  — its name
 *
 * Output: the domain.
 */
static NSFileProviderDomain *
domain_for(NSString *ident, NSString *name)
{
    NSFileProviderDomain *domain = [[NSFileProviderDomain alloc] initWithIdentifier:ident displayName:name];

    /* A file put in the Trash goes to Google Drive's own. */
    domain.supportsSyncingTrash = NO;
    return domain;
}

/*
 * list: — see mounts.h.
 */
- (void)
list:(void (^)(NSArray<mount_record *> *mounted, NSError *error))done
{
    [self domains:^(NSArray<NSFileProviderDomain *> *domains, NSError *error) {
        NSMutableArray<mount_record *> *mounted = [NSMutableArray array];
        dispatch_group_t found = dispatch_group_create();

        for (NSFileProviderDomain *domain in domains) {
            mount_record *mount = [[mount_record alloc] init];

            mount.ident = domain.identifier;
            mount.name = domain.displayName;
            mount.allowed = domain.userEnabled;
            [mounted addObject:mount];
            dispatch_group_enter(found);
            [[NSFileProviderManager managerForDomain:domain]
                getUserVisibleURLForItemIdentifier:NSFileProviderRootContainerItemIdentifier
                                 completionHandler:^(NSURL *folder, NSError *problem) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    mount.folder = folder.path;
                    dispatch_group_leave(found);
                });
            }];
        }
        dispatch_group_notify(found, dispatch_get_main_queue(), ^{
            done(error == nil ? mounted : nil, error);
        });
    }];
}

/*
 * mount:name:done: — see mounts.h.
 */
- (void)
mount:(NSString *)ident name:(NSString *)name done:(void (^)(NSError *error))done
{
    /* Asking for the mounts first sees to it that macOS knows the extension. */
    [self domains:^(NSArray<NSFileProviderDomain *> *domains, NSError *problem) {
        [NSFileProviderManager addDomain:domain_for(ident, name) completionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                done(error);
            });
        }];
    }];
}

/*
 * unmount:done: — see mounts.h.  macOS names a folder even when it had
 * nothing to keep: then there is none, or it is empty.
 */
- (void)
unmount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done
{
    [NSFileProviderManager removeDomain:domain_for(mount.ident, mount.name)
                                   mode:NSFileProviderDomainRemovalModePreserveDirtyUserData
                      completionHandler:^(NSURL *kept, NSError *error) {
        NSArray<NSString *> *files = kept != nil
            ? [NSFileManager.defaultManager contentsOfDirectoryAtPath:kept.path error:NULL] : nil;

        dispatch_async(dispatch_get_main_queue(), ^{
            done(files.count > 0 ? kept.path : nil, error);
        });
    }];
}

/*
 * poll — see mounts.h.
 */
- (void)
poll
{
    [self domains:^(NSArray<NSFileProviderDomain *> *domains, NSError *error) {
        for (NSFileProviderDomain *domain in domains) {
            [[NSFileProviderManager managerForDomain:domain]
                signalEnumeratorForContainerItemIdentifier:NSFileProviderWorkingSetContainerItemIdentifier
                                         completionHandler:^(NSError *problem) {
                /* The next poll tries again. */
            }];
        }
    }];
}

/*
 * signed_in — see mounts.h.
 */
- (void)
signed_in
{
    NSError *settled = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNotAuthenticated
                                       userInfo:nil];

    [self domains:^(NSArray<NSFileProviderDomain *> *domains, NSError *error) {
        for (NSFileProviderDomain *domain in domains) {
            [[NSFileProviderManager managerForDomain:domain] signalErrorResolved:settled
                                                               completionHandler:^(NSError *problem) {
                /* macOS tries by itself too, only later. */
            }];
        }
    }];
}

@end
