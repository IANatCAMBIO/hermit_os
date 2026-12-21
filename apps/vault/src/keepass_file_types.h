/*
 * keepass_file_types.h — the KeePass file types (.kdbx and .kdb databases,
 * .keyx key files) as macOS knows them, and which app opens them.
 *
 * macOS gives a file the type of whichever app claimed its extension first
 * (MacPass, KeePassXC, Strongbox, Vault...), so one .kdbx file may be
 * Vault's type and another MacPass's. The open panel accepts every
 * database type, and Settings ▸ General can make Vault the app that opens all of them.
 */

#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NS_ASSUME_NONNULL_BEGIN

/* The extension of a KeePass key file (KDBX 4 databases; an older .key file
 * shares its extension with too many other things for Vault to claim). */
#define KEEPASS_KEY_FILE_EXTENSION @"keyx"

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
 * keepass_default_app_types — the types Vault is made the default app for:
 * the database types above, and in the same way every type of a .keyx key
 * file.
 *
 * Inputs: none
 * Output: the types, without repeats.
 */
NSArray<UTType *> *keepass_default_app_types(void);

/*
 * keepass_file_types_other_apps — the apps other than this one that open
 * some type in keepass_default_app_types by default.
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
 * type), and so the one whose icons those files show: the
 * chest for a database, the key for a key file.
 *
 * Inputs:
 *   done — called on the main queue once every type is set: nil when all
 *          were, else the first error macOS gave
 */
void keepass_file_types_make_default(void (^done)(NSError *_Nullable error));

NS_ASSUME_NONNULL_END
