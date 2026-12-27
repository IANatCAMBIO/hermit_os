/*
 * task_links.m — see task_links.h.
 */
#import "task_links.h"

#import "util.h"

#include "shared_attachments.h"

#include <unistd.h>

/* task_links_moved — see task_links.h. */
void
task_links_moved(NSArray<NSURL *> *from, NSArray<NSURL *> *to)
{
    char *why  = NULL;
    char *file = from.count > 0 ? shared_db_path(NULL) : NULL;

    if (file == NULL || access(file, F_OK) != 0) {
        free(file);
        return;
    }
    shared_db *db = shared_db_open_existing(file, &why);
    free(file);
    if (db == NULL) {
        NSLog(@"attachments not updated: %s", why != NULL ? why : "?");
        free(why);
        return;
    }
    for (NSUInteger i = 0; i < from.count; i++) {
        /* A task has the path its file was chosen by, which may differ from
         * the one Files came by when a folder on the way is a link. */
        NSString *shown = from[i].path;
        NSString *real  = [files_real_path(from[i].URLByDeletingLastPathComponent)
                              stringByAppendingPathComponent:from[i].lastPathComponent];
        const char *now = to[i].path.fileSystemRepresentation;

        shared_attachments_moved(db, shown.fileSystemRepresentation, now);
        if (![real isEqualToString:shown]) {
            shared_attachments_moved(db, real.fileSystemRepresentation, now);
        }
    }
    shared_db_close(db);
}
