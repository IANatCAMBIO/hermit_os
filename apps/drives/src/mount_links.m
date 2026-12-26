/*
 * mount_links.m — symbolic links to mounts, listed in links.json.
 */
#import "mount_links.h"

#include "identity.h"
#include "shared_db.h"

/*
 * links_file — where they are written down.
 *
 * Output: the path.
 */
static NSString *
links_file(void)
{
    return [NSHomeDirectory() stringByAppendingPathComponent:@SHARED_DB_DIR_RELATIVE "/" DRIVES_DATA_DIR_NAME
                                                              "/links.json"];
}

/*
 * read_links — every link's path, by mount.
 *
 * Output: the paths, to change.
 */
static NSMutableDictionary<NSString *, NSString *> *
read_links(void)
{
    NSData *data = [NSData dataWithContentsOfFile:links_file()];
    NSDictionary *links = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;

    return [links isKindOfClass:NSDictionary.class] ? [links mutableCopy] : [NSMutableDictionary dictionary];
}

/*
 * write_links — write them down.
 *
 * Inputs:
 *   links — the paths, by mount
 *   error — receives why it failed; may be NULL
 *
 * Output: NO if it failed.
 */
static BOOL
write_links(NSDictionary<NSString *, NSString *> *links, NSError **error)
{
    NSData *data = [NSJSONSerialization dataWithJSONObject:links
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:NULL];

    return [NSFileManager.defaultManager createDirectoryAtPath:links_file().stringByDeletingLastPathComponent
                                   withIntermediateDirectories:YES attributes:nil error:error] &&
           [data writeToFile:links_file() options:NSDataWritingAtomic error:error];
}

/*
 * remove_link — delete a symbolic link.
 *
 * Inputs:
 *   path  — where it is
 *   error — receives why it failed; may be NULL
 *
 * Output: YES if there is nothing there now; NO, with it left alone, if
 * something else than a link is.
 */
static BOOL
remove_link(NSString *path, NSError **error)
{
    NSString *kind = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileType;

    if (kind == nil) {
        return YES;
    }
    if (![kind isEqualToString:NSFileTypeSymbolicLink]) {
        if (error != NULL) {
            NSString *why = [NSString stringWithFormat:@"“%@” is not a link, so it is left as it is.",
                                                       path.lastPathComponent];

            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError
                                     userInfo:@{ NSLocalizedDescriptionKey : why }];
        }
        return NO;
    }
    return [NSFileManager.defaultManager removeItemAtPath:path error:error];
}

/*
 * mount_link — see mount_links.h.
 */
NSString *
mount_link(NSString *ident)
{
    return read_links()[ident];
}

/*
 * mount_link_set — see mount_links.h.
 */
BOOL
mount_link_set(NSString *ident, NSString *path, NSString *folder, NSError **error)
{
    NSMutableDictionary<NSString *, NSString *> *links = read_links();
    NSString *before = links[ident];

    if (!remove_link(path, error) ||
        ![NSFileManager.defaultManager createSymbolicLinkAtPath:path withDestinationPath:folder error:error]) {
        return NO;
    }
    if (before != nil && ![before isEqualToString:path]) {
        remove_link(before, NULL);
    }
    links[ident] = path;
    return write_links(links, error);
}

/*
 * mount_link_remove — see mount_links.h.
 */
BOOL
mount_link_remove(NSString *ident, NSError **error)
{
    NSMutableDictionary<NSString *, NSString *> *links = read_links();

    if (links[ident] == nil) {
        return YES;
    }
    if (!remove_link(links[ident], error)) {
        return NO;
    }
    [links removeObjectForKey:ident];
    return write_links(links, error);
}
