/*
 * provider_enumerators.h — how macOS is told what a folder holds, and what
 * has changed in a mount since it last asked.
 */
#import "provider_mount.h"

/* Lists one folder. */
@interface folder_enumerator : NSObject <NSFileProviderEnumerator>

/*
 * init_with_mount:folder: — an enumerator.
 *
 * Inputs:
 *   mount — the mount
 *   ident — the folder; macOS's trash container gives nothing
 *
 * Output: the enumerator.
 */
- (instancetype)init_with_mount:(provider_mount *)mount folder:(NSFileProviderItemIdentifier)ident;

@end

/* Follows the whole mount (macOS's "working set").  The mark macOS keeps
 * between two questions is Google's. */
@interface change_enumerator : NSObject <NSFileProviderEnumerator>

/*
 * init_with_mount: — an enumerator.
 *
 * Inputs:
 *   mount — the mount
 *
 * Output: the enumerator.
 */
- (instancetype)init_with_mount:(provider_mount *)mount;

@end
