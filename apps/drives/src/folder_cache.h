/*
 * folder_cache.h — what folders hold, kept for a moment, and the folders
 * inside an opened one read ahead, so that going down a tree does not wait
 * for Google at every step.  Safe from any thread.
 */
#import <Foundation/Foundation.h>

#import "drive_client.h"

@interface folder_cache : NSObject

/*
 * init_with_client:shared_drive: — an empty cache for one mount.
 *
 * Inputs:
 *   client       — where listings come from
 *   shared_drive — the shared drive's id, or nil for My Drive
 *
 * Output: the cache.
 */
- (instancetype)init_with_client:(drive_client *)client shared_drive:(NSString *)shared_drive;

/*
 * list:each:done: — what a folder holds: at once if it is known, else from
 * Google.  The folders in it are then read ahead.
 *
 * Inputs:
 *   folder — the folder's id
 *   each   — called with the files as they come, in one or more parts
 *   done   — called at the end, with an error if it failed
 */
- (void)list:(NSString *)folder each:(void (^)(NSArray<drive_file *> *files))each done:(void (^)(NSError *error))done;

/*
 * forget — drop every listing: something changed.
 */
- (void)forget;

@end
