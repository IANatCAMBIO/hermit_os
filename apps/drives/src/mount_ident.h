/*
 * mount_ident.h — the name macOS knows a mount by (its File Provider
 * domain's identifier), which says what is mounted and how, so that the
 * extension needs nothing else:
 *
 *   ro_root                 My Drive, read only
 *   rw_sharedDrive_<id>     a shared drive, read and write
 *
 * An identifier may hold neither ':' nor '/'.
 */
#import <Foundation/Foundation.h>

/* The folder id Google Drive takes for the top of My Drive. */
extern NSString *const my_drive_folder;

/*
 * mount_ident_make — a mount's identifier.
 *
 * Inputs:
 *   shared_drive — the shared drive's id, or nil for My Drive
 *   writable     — whether files can be changed
 *
 * Output: the identifier.
 */
NSString *mount_ident_make(NSString *shared_drive, BOOL writable);

/*
 * mount_ident_writable — whether a mount's files can be changed.
 *
 * Inputs:
 *   ident — the identifier
 *
 * Output: YES if they can.
 */
BOOL mount_ident_writable(NSString *ident);

/*
 * mount_ident_shared_drive — which shared drive a mount shows.
 *
 * Inputs:
 *   ident — the identifier
 *
 * Output: the drive's id, or nil for My Drive.
 */
NSString *mount_ident_shared_drive(NSString *ident);
