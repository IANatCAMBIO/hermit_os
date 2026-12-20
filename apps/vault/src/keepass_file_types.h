/*
 * keepass_file_types.h — the KeePass file types (.kdbx, .kdb) as macOS
 * knows them, and which app opens them.
 *
 * macOS gives a file the type of whichever app claimed its extension first
 * (MacPass, KeePassXC, Strongbox, Vault...), so one .kdbx file may be
 * Vault's type and another MacPass's. The open panel accepts all of them,
 * and Settings ▸ General can make Vault the app that opens all of them.
 */

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NS_ASSUME_NONNULL_BEGIN

/*
 * keepass_file_types — every type the system maps the kdbx and kdb
 * extensions to: Vault's own, other apps' declared types, and the dynamic
 * type a file gets when only an extension was claimed.
 *
 * Inputs: none
 * Output: the types, without repeats.
 */
NSArray<UTType *> *keepass_file_types(void);

/*
 * keepass_file_types_other_apps — the apps other than this one that open
 * some KeePass file type by default.
 *
 * Inputs: none
 * Output: their names, sorted, without repeats; empty when this app opens
 *         every KeePass type (any copy of it: the bundle identifier
 *         decides).
 */
NSArray<NSString *> *keepass_file_types_other_apps(void);

/*
 * keepass_file_types_make_default — make this app the one macOS opens
 * every KeePass file type with (Finder's Open with ▸ Change All…, for each
 * type), and so the one whose icon those files show.
 *
 * Inputs:
 *   done — called on the main queue once every type is set: nil when all
 *          were, else the first error macOS gave
 */
void keepass_file_types_make_default(void (^done)(NSError *_Nullable error));

NS_ASSUME_NONNULL_END
