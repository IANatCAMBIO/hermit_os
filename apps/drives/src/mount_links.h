/*
 * mount_links.h — symbolic links to mounts, at paths of the user's choice.
 * They are written down, so that unmounting a drive takes its link away.
 */
#import <Foundation/Foundation.h>

/*
 * mount_link — a mount's link.
 *
 * Inputs:
 *   ident — the mount's identifier
 *
 * Output: the link's path, or nil if it has none.
 */
NSString *mount_link(NSString *ident);

/*
 * mount_link_set — give a mount a link, in place of any it had.  Only a
 * symbolic link is ever replaced: a file or folder at the path is an error.
 *
 * Inputs:
 *   ident  — the mount's identifier
 *   path   — where the link goes
 *   folder — what it points to
 *   error  — receives why it failed; may be NULL
 *
 * Output: NO if it failed.
 */
BOOL mount_link_set(NSString *ident, NSString *path, NSString *folder, NSError **error);

/*
 * mount_link_remove — take a mount's link away, if it is still a link.
 *
 * Inputs:
 *   ident — the mount's identifier
 *   error — receives why it failed; may be NULL
 *
 * Output: NO if it failed.
 */
BOOL mount_link_remove(NSString *ident, NSError **error);
