/*
 * provider_extension.h — the File Provider extension: macOS asks it what a
 * mounted drive holds, and hands it what the user changes there.
 *
 * macOS makes one for each mount, in a process of its own that comes and
 * goes as it is needed.  It keeps no files: macOS does, under
 * ~/Library/CloudStorage.
 */
#import <FileProvider/FileProvider.h>

#import "provider_mount.h"

@interface provider_extension : NSObject <NSFileProviderReplicatedExtension, NSFileProviderThumbnailing>

/*
 * init_with_mount: — the extension for one mount; initWithDomain:, which
 * macOS calls, comes to this.
 *
 * Inputs:
 *   mount — the mount
 *
 * Output: the extension.
 */
- (instancetype)init_with_mount:(provider_mount *)mount;

@end
