/*
 * provider_item.h — a file of Google Drive as macOS is told of it.
 *
 * A Google document (Docs, Sheets, …) has no bytes of its own, so it is
 * shown as a web location, "Name (k3x9f).webloc", that opens it in the
 * browser.  The word in brackets is made from the file's id: such documents
 * often share a name, and a folder cannot hold two of one name.
 */
#import <FileProvider/FileProvider.h>

#import "drive_file.h"

@interface provider_item : NSObject <NSFileProviderItem>

/* The file; nil for the mount's top folder. */
@property (nonatomic, readonly) drive_file *file;

/* What the web location of a Google document holds; nil for any other file. */
@property (nonatomic, readonly) NSData *web_location;

/* The picture in the bundle for a Google document's kind; nil if there is none. */
@property (nonatomic, readonly) NSString *icon_name;

/*
 * init_with_file:parent:writable: — a file's item.
 *
 * Inputs:
 *   file     — the file
 *   parent   — the identifier of the folder it is in
 *   writable — whether the mount lets files be changed
 *
 * Output: the item.
 */
- (instancetype)init_with_file:(drive_file *)file parent:(NSFileProviderItemIdentifier)parent writable:(BOOL)writable;

/*
 * init_root:writable: — the mount's top folder.
 *
 * Inputs:
 *   name     — its name
 *   writable — whether files can be changed and added
 *
 * Output: the item.
 */
- (instancetype)init_root:(NSString *)name writable:(BOOL)writable;

@end

/*
 * provider_local_name — a name in Google Drive as a file name on the Mac,
 * where '/' cannot be in one: it becomes ':', which Finder shows as '/'.
 *
 * Inputs:
 *   name — the name in Google Drive
 *
 * Output: the file name.
 */
NSString *provider_local_name(NSString *name);

/*
 * provider_drive_name — the way back.
 *
 * Inputs:
 *   name — the file name
 *
 * Output: the name for Google Drive.
 */
NSString *provider_drive_name(NSString *name);
