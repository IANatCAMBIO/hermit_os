/*
 * trash.h — moving files to the Trash, as the user and, for what the user may
 * not touch, as root.
 */
#import <Foundation/Foundation.h>

/*
 * trash_path — move one file or folder to the Trash as the current user; a
 * launch agent is unloaded first. Call it off the main thread.
 *
 * Inputs:
 *   path — the item; one that is already gone counts as done
 * Output:
 *   YES on success, NO if the move failed (typically: owned by root).
 */
BOOL trash_path(NSString *path);

/*
 * trash_as_admin — move protected items to the user's Trash as root, after
 * one administrator password prompt for all of them. Main thread only, which
 * it blocks until the prompt is answered.
 *
 * Inputs:
 *   paths — items trash_path() could not move
 * Output:
 *   nil on success, else why it failed.
 */
NSString *trash_as_admin(NSArray<NSString *> *paths);
