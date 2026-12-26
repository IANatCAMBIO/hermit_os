/*
 * provider_enumerators.m — telling macOS what a folder holds, and what has
 * changed.
 */
#import "provider_enumerators.h"

#import "package.h"
#import "provider_error.h"

@implementation folder_enumerator {
    provider_mount *_mount;
    NSFileProviderItemIdentifier _ident;
}

/*
 * init_with_mount:folder: — see provider_enumerators.h.
 */
- (instancetype)
init_with_mount:(provider_mount *)mount folder:(NSFileProviderItemIdentifier)ident
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _mount = mount;
    _ident = [ident copy];
    return self;
}

/*
 * invalidate — macOS is done with this one; there is nothing to stop.
 */
- (void)
invalidate
{
}

/*
 * enumerateItemsForObserver:startingAtPage: — list the folder, all of it at
 * the first page.
 *
 * Inputs:
 *   observer — told of the files as Google sends them
 *   page     — not used
 */
- (void)
enumerateItemsForObserver:(id<NSFileProviderEnumerationObserver>)observer startingAtPage:(NSFileProviderPage)page
{
    if ([_ident isEqualToString:NSFileProviderTrashContainerItemIdentifier]) {
        [observer finishEnumeratingUpToPage:nil];
        return;
    }
    NSDate *asked = [NSDate date];
    __block NSUInteger count = 0;

    [_mount.folders list:[_mount folder_for:_ident] each:^(NSArray<drive_file *> *files) {
        count += files.count;
        [observer didEnumerateItems:[self->_mount items_for:files in:self->_ident]];
    } done:^(NSError *error) {
        if (error != nil) {
            [observer finishEnumeratingWithError:[self->_mount.health failed:error ident:self->_ident
                                                                       doing:@"listing"]];
        } else {
            os_log(provider_health_log(), "listed %{public}@: %lu files in %.0f ms", self->_ident,
                   (unsigned long)count, -asked.timeIntervalSinceNow * 1000);
            [self->_mount.health worked];
            [observer finishEnumeratingUpToPage:nil];
        }
    }];
}

/*
 * currentSyncAnchorWithCompletionHandler: — always the same mark: what
 * changes in a folder is told by the change_enumerator, for the whole mount.
 *
 * Inputs:
 *   done — called with it
 */
- (void)
currentSyncAnchorWithCompletionHandler:(void (^)(NSFileProviderSyncAnchor))done
{
    done([@"folder" dataUsingEncoding:NSUTF8StringEncoding]);
}

/*
 * enumerateChangesForObserver:fromSyncAnchor: — none, as above.
 *
 * Inputs:
 *   observer — told so
 *   anchor   — the mark, handed back
 */
- (void)
enumerateChangesForObserver:(id<NSFileProviderChangeObserver>)observer fromSyncAnchor:(NSFileProviderSyncAnchor)anchor
{
    [observer finishEnumeratingChangesUpToSyncAnchor:anchor moreComing:NO];
}

@end

@implementation change_enumerator {
    provider_mount *_mount;
}

/*
 * init_with_mount: — see provider_enumerators.h.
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

/*
 * enumerateItemsForObserver:startingAtPage: — nothing: files are known to
 * macOS once their folder is opened, and a whole drive is not walked.
 *
 * Inputs:
 *   observer — told so
 *   page     — not used
 */
- (void)
enumerateItemsForObserver:(id<NSFileProviderEnumerationObserver>)observer startingAtPage:(NSFileProviderPage)page
{
    [observer finishEnumeratingUpToPage:nil];
}

/*
 * currentSyncAnchorWithCompletionHandler: — a mark for this moment.
 *
 * Inputs:
 *   done — called with it, or nil if Google cannot be asked
 */
- (void)
currentSyncAnchorWithCompletionHandler:(void (^)(NSFileProviderSyncAnchor))done
{
    [_mount.client change_mark:_mount.shared_drive done:^(NSString *mark, NSError *error) {
        done([mark dataUsingEncoding:NSUTF8StringEncoding]);
    }];
}

/*
 * enumerateChangesForObserver:fromSyncAnchor: — what changed after a mark.
 *
 * Inputs:
 *   observer — told of the changes and the next mark
 *   anchor   — the mark
 */
- (void)
enumerateChangesForObserver:(id<NSFileProviderChangeObserver>)observer fromSyncAnchor:(NSFileProviderSyncAnchor)anchor
{
    NSString *mark = [[NSString alloc] initWithData:anchor encoding:NSUTF8StringEncoding];

    [_mount.client changes_since:mark shared_drive:_mount.shared_drive
                            done:^(NSArray<drive_file *> *changed, NSArray<NSString *> *gone, NSString *next,
                                   NSError *error) {
        if ([error.domain isEqualToString:drive_error_domain] && error.code == 400) {
            [observer finishEnumeratingWithError:provider_error_make(NSFileProviderErrorSyncAnchorExpired,
                                                                     @"Google no longer has this mark.")];
        } else if (error != nil) {
            [self fail:observer error:error];
        } else {
            [self->_mount.health worked];
            [self tell:observer changed:changed gone:gone next:next ?: mark];
        }
    }];
}

/*
 * fail:error: — what changed could not be had.
 *
 * Inputs:
 *   observer — who to tell
 *   error    — why
 */
- (void)
fail:(id<NSFileProviderChangeObserver>)observer error:(NSError *)error
{
    [observer finishEnumeratingWithError:[_mount.health failed:error
                                                         ident:NSFileProviderWorkingSetContainerItemIdentifier
                                                         doing:@"asking what changed"]];
}

/*
 * tell:changed:gone:next: — hand changes to macOS.  A file that is no longer
 * in any folder has left the mount.  A part of a package is passed over: the
 * package itself is among the changes when it was saved.
 *
 * Inputs:
 *   observer — who to tell
 *   changed  — the files changed or added
 *   gone     — the ids of those deleted
 *   next     — the next mark
 */
- (void)
tell:(id<NSFileProviderChangeObserver>)observer changed:(NSArray<drive_file *> *)changed
gone:(NSArray<NSString *> *)gone next:(NSString *)next
{
    NSMutableArray<provider_item *> *items = [NSMutableArray array];
    NSMutableArray<NSString *> *deleted = [gone mutableCopy];
    dispatch_group_t found = dispatch_group_create();
    __block NSError *failure = nil;

    if (changed.count + gone.count > 0) {
        [_mount.folders forget];
    }
    for (drive_file *file in changed) {
        if (package_is_part(file)) {
            continue;
        }
        dispatch_group_enter(found);
        [_mount item_for:file done:^(provider_item *item, NSError *error) {
            @synchronized (items) {
                if (item != nil) {
                    [items addObject:item];
                } else if ([error.domain isEqualToString:NSFileProviderErrorDomain]) {
                    [deleted addObject:file.ident];
                } else {
                    failure = error;
                }
            }
            dispatch_group_leave(found);
        }];
    }
    dispatch_group_notify(found, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (failure != nil) {
            [self fail:observer error:failure];
            return;
        }
        for (NSString *ident in deleted) {
            [self->_mount forget:ident];
        }
        if (items.count + deleted.count > 0) {
            os_log(provider_health_log(), "changes made elsewhere: %lu files new or changed, %lu gone",
                   (unsigned long)items.count, (unsigned long)deleted.count);
        }
        [observer didDeleteItemsWithIdentifiers:deleted];
        [observer didUpdateItems:items];
        [observer finishEnumeratingChangesUpToSyncAnchor:[next dataUsingEncoding:NSUTF8StringEncoding] moreComing:NO];
    });
}

@end
