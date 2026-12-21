/*
 * keepass_file_types.m — the KeePass file types (see keepass_file_types.h)
 */

#import "keepass_file_types.h"

/*
 * types_for_extensions — every type the system maps some extensions to.
 *
 * Inputs:
 *   extensions — filename extensions, without the dot
 *
 * Output: the types, without repeats.
 */
static NSArray<UTType *> *
types_for_extensions(NSArray<NSString *> *extensions)
{
    NSMutableOrderedSet<UTType *> *types = [NSMutableOrderedSet orderedSet];
    for (NSString *extension in extensions) {
        UTType *preferred = [UTType typeWithFilenameExtension:extension];
        if (preferred != nil) {
            [types addObject:preferred];
        }
        [types addObjectsFromArray:[UTType typesWithTag:extension tagClass:UTTagClassFilenameExtension
                                       conformingToType:nil]];
    }
    return types.array;
}

/*
 * keepass_file_types — see keepass_file_types.h for inputs and output.
 */
NSArray<UTType *> *
keepass_file_types(void)
{
    return types_for_extensions(@[@"kdbx", @"kdb"]);
}

/*
 * keepass_default_app_types — see keepass_file_types.h for inputs and output.
 */
NSArray<UTType *> *
keepass_default_app_types(void)
{
    return types_for_extensions(@[@"kdbx", @"kdb", KEEPASS_KEY_FILE_EXTENSION]);
}

/*
 * keepass_file_types_other_apps — see keepass_file_types.h for inputs and output.
 */
NSArray<NSString *> *
keepass_file_types_other_apps(void)
{
    NSString *mine = NSBundle.mainBundle.bundleIdentifier;
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (UTType *type in keepass_default_app_types()) {
        NSURL *app = [NSWorkspace.sharedWorkspace URLForApplicationToOpenContentType:type];
        NSBundle *bundle = app != nil ? [NSBundle bundleWithURL:app] : nil;
        if (bundle == nil || [bundle.bundleIdentifier isEqualToString:mine]) {
            continue;
        }
        NSString *name = [NSFileManager.defaultManager displayNameAtPath:app.path];
        [names addObject:name.stringByDeletingPathExtension];
    }
    return [names.allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

/*
 * keepass_file_types_make_default — see keepass_file_types.h for inputs and output.
 */
void
keepass_file_types_make_default(void (^done)(NSError *_Nullable error))
{
    NSArray<UTType *> *types   = keepass_default_app_types();
    NSURL             *me      = NSBundle.mainBundle.bundleURL;
    dispatch_group_t   group   = dispatch_group_create();
    __block NSError   *first   = nil;
    NSLock            *lock    = [[NSLock alloc] init];

    for (UTType *type in types) {
        dispatch_group_enter(group);
        [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:me toOpenContentType:type
                                              completionHandler:^(NSError *error) {
            if (error != nil) {
                [lock lock];
                first = first ?: error;
                [lock unlock];
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        done(first);
    });
}
