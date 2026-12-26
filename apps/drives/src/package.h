/*
 * package.h — packages (".band", ".app", ".rtfd"): a folder that macOS
 * treats as one file, and hands over whole.
 *
 * In Google Drive a package is a folder too, told from others by tags:
 * package_tag on the folder holds a version, new with each save, and
 * package_part_tag on all that is in it says what each part is.  A package
 * is shown once all of it is there, and a change in it is told of as one of
 * the package.  A folder that merely has such a name, made elsewhere, has no tags and stays
 * a plain folder.
 */
#import "drive_client.h"

extern NSString *const package_tag;

/*
 * package_is — whether a file is a package, complete or not.
 *
 * Inputs:
 *   file — the file
 *
 * Output: YES if it is.
 */
BOOL package_is(drive_file *file);

/*
 * package_is_unfinished — whether a file is a package not all of which is
 * there yet, and so not to be shown.
 *
 * Inputs:
 *   file — the file
 *
 * Output: YES if it is.
 */
BOOL package_is_unfinished(drive_file *file);

/*
 * package_is_part — whether a file is a part of a package.
 *
 * Inputs:
 *   file — the file
 *
 * Output: YES if it is.
 */
BOOL package_is_part(drive_file *file);

/*
 * package_unfinished_tags, package_finished_tags — the tags of a package's
 * folder while it is first sent, and once all of it is there.
 *
 * Output: the tags; the finished ones hold a new version each time.
 */
NSDictionary<NSString *, NSString *> *package_unfinished_tags(void);
NSDictionary<NSString *, NSString *> *package_finished_tags(void);

/*
 * package_unwanted — whether a file is the Mac's own litter, which has no
 * place in Google Drive.
 *
 * Inputs:
 *   name — the file's name
 *
 * Output: YES if it is.
 */
BOOL package_unwanted(NSString *name);

/*
 * package_same_bytes — whether Google Drive has a file's bytes already.
 *
 * Inputs:
 *   file  — the file there
 *   local — the file here
 *
 * Output: YES if it has; NO also if that cannot be told.
 */
BOOL package_same_bytes(drive_file *file, NSURL *local);

/*
 * package_send — make a folder in Google Drive hold what a package here
 * does: what is new or changed is sent, what is there already is left, and
 * parts no longer in the package go to the trash.  Sending again after a
 * failure picks up where it stopped.
 *
 * Inputs:
 *   local        — the package
 *   folder       — the id of its folder
 *   client       — how to reach Google Drive
 *   shared_drive — the shared drive it is in, or nil
 *   progress     — given a unit for each part; cancelling it stops
 *   done         — called with nil, or the first error
 */
void package_send(NSURL *local, NSString *folder, drive_client *client, NSString *shared_drive, NSProgress *progress,
                  void (^done)(NSError *error));

/*
 * package_fetch — download a package.
 *
 * Inputs:
 *   folder, client, shared_drive, progress — as for package_send
 *   done — called with a temporary folder the caller owns, or an error
 */
void package_fetch(NSString *folder, drive_client *client, NSString *shared_drive, NSProgress *progress,
                   void (^done)(NSURL *local, NSError *error));
