/*
 * provider_mount.h — one mounted drive, as the extension knows it: what it
 * shows, and the files met so far.  Safe from any thread.
 */
#import "drive_client.h"
#import "folder_cache.h"
#import "provider_health.h"
#import "provider_item.h"

@interface provider_mount : NSObject

@property (nonatomic, readonly) drive_client *client;
@property (nonatomic, readonly) folder_cache *folders;
@property (nonatomic, readonly) provider_health *health;
@property (nonatomic, readonly) BOOL writable;
@property (nonatomic, readonly) NSString *shared_drive;     /* its id; nil for My Drive */

/*
 * init_with_ident:name:client:health: — a mount.
 *
 * Inputs:
 *   ident  — its identifier (mount_ident.h)
 *   name   — its name
 *   client — how to reach Google Drive
 *   health — where its failures go
 *
 * Output: the mount.
 */
- (instancetype)init_with_ident:(NSString *)ident name:(NSString *)name client:(drive_client *)client
                         health:(provider_health *)health;

/*
 * folder_for: — the id Google Drive has for a folder.
 *
 * Inputs:
 *   ident — macOS's identifier
 *
 * Output: the id.
 */
- (NSString *)folder_for:(NSFileProviderItemIdentifier)ident;

/*
 * find:done: — an item: from memory, or from Google.
 *
 * Inputs:
 *   ident — its identifier
 *   done  — called with it, or an error
 */
- (void)find:(NSFileProviderItemIdentifier)ident done:(void (^)(provider_item *item, NSError *error))done;

/*
 * item_for:done: — the item of a file just heard of, which is remembered.
 *
 * Inputs:
 *   file — the file
 *   done — called with it, or with an error: that of a missing item if the
 *          file is in no folder, as one only shared with the user is not,
 *          or is a package not all of which is there yet
 */
- (void)item_for:(drive_file *)file done:(void (^)(provider_item *item, NSError *error))done;

/*
 * items_for:in: — the items of files in a known folder, which are remembered.
 * Packages not all of which is there yet are left out.
 *
 * Inputs:
 *   files — the files
 *   ident — the folder's identifier
 *
 * Output: the items.
 */
- (NSArray<provider_item *> *)items_for:(NSArray<drive_file *> *)files in:(NSFileProviderItemIdentifier)ident;

/*
 * forget: — drop an item: it is gone.
 *
 * Inputs:
 *   ident — its identifier
 */
- (void)forget:(NSFileProviderItemIdentifier)ident;

/*
 * find_picture:done: — a file's thumbnail.
 *
 * Inputs:
 *   ident — the file's identifier
 *   done  — called with the picture, or nil if there is none
 */
- (void)find_picture:(NSFileProviderItemIdentifier)ident done:(void (^)(NSData *picture))done;

@end
