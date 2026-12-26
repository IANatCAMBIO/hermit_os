/*
 * provider_mount.m — one mounted drive, as the extension knows it.
 */
#import "provider_mount.h"

#import "mount_ident.h"
#import "package.h"

static const NSUInteger items_max = 20000;
static const NSUInteger pictures_max = 2000;

@implementation provider_mount {
    NSString *_name;
    NSString *_top;                     /* the top folder's id; for My Drive, once it is known */
    NSCache<NSFileProviderItemIdentifier, provider_item *> *_items;
    NSCache<NSString *, NSData *> *_pictures;       /* by address */
}

/*
 * init_with_ident:name:client:health: — see provider_mount.h.
 */
- (instancetype)
init_with_ident:(NSString *)ident name:(NSString *)name client:(drive_client *)client health:(provider_health *)health
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _name = [name copy];
    _client = client;
    _health = health;
    _writable = mount_ident_writable(ident);
    _shared_drive = mount_ident_shared_drive(ident);
    _top = _shared_drive;               /* a shared drive's top folder has the drive's id */
    _folders = [[folder_cache alloc] init_with_client:client shared_drive:_shared_drive];
    _items = [[NSCache alloc] init];
    _items.countLimit = items_max;
    _pictures = [[NSCache alloc] init];
    _pictures.countLimit = pictures_max;
    return self;
}

/*
 * folder_for: — see provider_mount.h.
 */
- (NSString *)
folder_for:(NSFileProviderItemIdentifier)ident
{
    if ([ident isEqualToString:NSFileProviderRootContainerItemIdentifier]) {
        return self.shared_drive ?: my_drive_folder;
    }
    return ident;
}

/*
 * find_top: — the id of the mount's top folder.  My Drive's is asked for
 * once: files name it, not "root", as their folder.
 *
 * Inputs:
 *   done — called with the id, or an error
 */
- (void)
find_top:(void (^)(NSString *top, NSError *error))done
{
    NSString *known;

    @synchronized (self) {
        known = _top;
    }
    if (known != nil) {
        done(known, nil);
        return;
    }
    [self.client get_file:my_drive_folder done:^(drive_file *file, NSError *error) {
        @synchronized (self) {
            self->_top = file.ident;
        }
        done(file.ident, error);
    }];
}

/*
 * find:done: — see provider_mount.h.
 */
- (void)
find:(NSFileProviderItemIdentifier)ident done:(void (^)(provider_item *item, NSError *error))done
{
    provider_item *known = [_items objectForKey:ident];

    if ([ident isEqualToString:NSFileProviderRootContainerItemIdentifier]) {
        done([[provider_item alloc] init_root:_name writable:self.writable], nil);
    } else if ([ident isEqualToString:NSFileProviderTrashContainerItemIdentifier] ||
               [ident isEqualToString:NSFileProviderWorkingSetContainerItemIdentifier]) {
        done(nil, [NSError fileProviderErrorForNonExistentItemWithIdentifier:ident]);
    } else if (known != nil) {
        done(known, nil);
    } else {
        [self.client get_file:ident done:^(drive_file *file, NSError *error) {
            if (file == nil) {
                done(nil, error);
            } else if (file.trashed) {
                done(nil, [NSError fileProviderErrorForNonExistentItemWithIdentifier:ident]);
            } else {
                [self item_for:file done:done];
            }
        }];
    }
}

/*
 * item_for:done: — see provider_mount.h.
 */
- (void)
item_for:(drive_file *)file done:(void (^)(provider_item *item, NSError *error))done
{
    [self find_top:^(NSString *top, NSError *error) {
        NSString *parent = file.parents.firstObject;

        if (top == nil) {
            done(nil, error);
        } else if (parent == nil || [file.ident isEqualToString:top] || package_is_unfinished(file)) {
            done(nil, [NSError fileProviderErrorForNonExistentItemWithIdentifier:file.ident]);
        } else {
            done([self items_for:@[ file ] in:[parent isEqualToString:top] ? NSFileProviderRootContainerItemIdentifier
                                                                           : parent].firstObject, nil);
        }
    }];
}

/*
 * items_for:in: — see provider_mount.h.
 */
- (NSArray<provider_item *> *)
items_for:(NSArray<drive_file *> *)files in:(NSFileProviderItemIdentifier)ident
{
    NSMutableArray<provider_item *> *items = [NSMutableArray arrayWithCapacity:files.count];

    for (drive_file *file in files) {
        provider_item *item;

        if (package_is_unfinished(file)) {
            continue;
        }
        item = [[provider_item alloc] init_with_file:file parent:ident writable:self.writable];
        [_items setObject:item forKey:file.ident];
        [items addObject:item];
    }
    return items;
}

/*
 * forget: — see provider_mount.h.
 */
- (void)
forget:(NSFileProviderItemIdentifier)ident
{
    [_items removeObjectForKey:ident];
}

/*
 * find_picture:done: — see provider_mount.h.
 */
- (void)
find_picture:(NSFileProviderItemIdentifier)ident done:(void (^)(NSData *picture))done
{
    [self find:ident done:^(provider_item *item, NSError *error) {
        NSString *address = item.file.thumbnail;
        NSData *known = address != nil ? [self->_pictures objectForKey:address] : nil;

        if (item.icon_name != nil) {
            NSURL *file = [[NSBundle bundleForClass:provider_mount.class] URLForResource:item.icon_name
                                                                           withExtension:@"png"];

            done(file != nil ? [NSData dataWithContentsOfURL:file] : nil);
        } else if (address == nil || known != nil) {
            done(known);
        } else {
            [self.client fetch_thumbnail:address done:^(NSData *picture) {
                if (picture != nil) {
                    [self->_pictures setObject:picture forKey:address];
                }
                done(picture);
            }];
        }
    }];
}

@end
