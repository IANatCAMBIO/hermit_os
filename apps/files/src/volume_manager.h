#import <Cocoa/Cocoa.h>

/*
 * FilesVolumesChangedNotification — posted on the main thread once the
 * volumes have been read again (FilesVolumeManager volumes): after a volume
 * was mounted, unmounted or renamed, and after the first read at launch.
 */
extern NSString * const FilesVolumesChangedNotification;

/*
 * files_volume — what is known of one user-visible mounted volume, read
 * once so that nobody has to ask the volume again: one that stopped
 * answering would hold up whoever asks.
 */
@interface files_volume : NSObject
@property (nonatomic, readonly) NSURL    *url;          /* its root                         */
@property (nonatomic, readonly) NSString *name;         /* as Finder shows it               */
@property (nonatomic, readonly) BOOL      can_unmount;  /* FilesVolumeManager can_unmount_volume: */
@end

/*
 * FilesVolumeManager — singleton that monitors mounted volumes and provides
 * unmount support. Observes NSWorkspaceDidMountNotification,
 * NSWorkspaceDidUnmountNotification and NSWorkspaceDidRenameVolumeNotification.
 */
@interface FilesVolumeManager : NSObject

/*
 * init — unavailable; use +shared.
 */
- (instancetype)init NS_UNAVAILABLE;

/*
 * shared — returns the process-wide singleton instance, creating it on the
 * first call.
 *
 * Output: FilesVolumeManager singleton, never nil.
 */
+ (instancetype)shared;

/*
 * volumes — the user-visible mounted volumes as last read, for the main
 * thread: it touches no volume. Empty until the first read, begun by
 * shared, has come back.
 *
 * Output: the volumes, in the system's order; never nil.
 */
@property (nonatomic, readonly, copy) NSArray<files_volume *> *volumes;

/*
 * volume_at: — the volume a folder is the root of, from volumes. Main
 * thread; touches no volume.
 *
 * Inputs:
 *   url — folder; may be nil
 *
 * Output: the volume, or nil if the folder is not a volume's root.
 */
- (files_volume *)volume_at:(NSURL *)url;

/*
 * cloud_storage_locations — the cloud storage locations on this Mac:
 * iCloud Drive (when set up) first, then the File Provider accounts
 * (Google Drive, OneDrive, Dropbox, MountGoogle, …) — the folders macOS
 * keeps in ~/Library/CloudStorage — sorted by name. Show them by their
 * NSURLLocalizedNameKey ("iCloud Drive", not com~apple~CloudDocs). These
 * are synced folders, not volumes, so mounted_volumes never lists them.
 *
 * Output: NSArray<NSURL *>, empty if there are none; never nil.
 */
- (NSArray<NSURL *> *)cloud_storage_locations;

/*
 * can_unmount_volume: — decides whether the user may unmount a volume.
 * Rule: never the root (boot) file system; otherwise any network volume,
 * any external (non-internal) volume, and any ejectable or removable volume.
 * Fixed internal local volumes (e.g. system/data partitions) are refused.
 * Asks the volume, which may not answer: call it off the main thread, where
 * volumes has the same answer.
 *
 * Inputs:
 *   url — volume root URL
 *
 * Output: YES if the volume may be unmounted, NO otherwise.
 */
- (BOOL)can_unmount_volume:(NSURL *)url;

/*
 * unmount_volume:completion: — asynchronously unmounts just this volume
 * (other partitions of the same physical disk stay mounted).
 *
 * Inputs:
 *   url        — volume root URL
 *   completion — called on the main thread; error is nil on success; may be nil
 */
- (void)unmount_volume:(NSURL *)url completion:(void (^)(NSError *err))completion;

/*
 * open_files_on_volume:completion: — lists what is keeping a volume busy:
 * files and folders on it that processes have open (via lsof; only the
 * current user's processes are visible). Runs in the background.
 *
 * Inputs:
 *   volume     — volume root URL
 *   completion — called on the main thread with one description per open
 *                item, e.g. "inner/a.txt — Preview" or "Projects (folder)
 *                — Terminal"; empty if nothing visible is open
 */
- (void)open_files_on_volume:(NSURL *)volume
                  completion:(void (^)(NSArray<NSString *> *items))completion;

/*
 * mount_disk_image:completion: — mounts a disk image (.dmg, .iso, …) and
 * reports the mounted volume. Runs `hdiutil attach` in the background
 * without a terminal, so it can never block on a prompt; an image that is
 * already attached just reports its existing volume. If hdiutil cannot
 * mount the image by itself (password-protected, license agreement), the
 * image is handed to the system's DiskImageMounter, which asks the user,
 * and the volume is reported once it appears (up to 2 minutes).
 *
 * Inputs:
 *   image      — disk image file URL
 *   completion — called once on the main thread with the volume root URL;
 *                or with an error if the image could not be opened at
 *                all; or with (nil, nil) if the user never finished
 *                mounting it (e.g. cancelled the password prompt)
 */
- (void)mount_disk_image:(NSURL *)image
              completion:(void (^)(NSURL *volume, NSError *err))completion;

@end
