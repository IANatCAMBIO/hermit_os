/*
 * shared_attachments.h — the files attached to tasks, for an app that moves
 * files.  An attachment is a link: the file's absolute path, as the C
 * library takes it (NSString's fileSystemRepresentation).
 */

#ifndef SHARED_ATTACHMENTS_H
#define SHARED_ATTACHMENTS_H

#include "shared_query.h"

/*
 * shared_attachments_moved — have the attachments follow a file or folder
 * that has moved: those that link to it, or to anything inside it.  The
 * file system is not looked at.
 *
 * Inputs:
 *   db   — open connection
 *   from — the absolute path it was at, without a trailing slash
 *   to   — the one it is at now
 *
 * Output:
 *   how many attachments were changed, -1 on a failure (written to stderr).
 */
int shared_attachments_moved(shared_db *db, const char *from, const char *to);

#endif /* SHARED_ATTACHMENTS_H */
