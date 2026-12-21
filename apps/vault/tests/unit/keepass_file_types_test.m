/*
 * keepass_file_types_test — the KeePass file types: the list holds Vault's
 * own kdbx and kdb types and the type a .kdbx file actually gets, and only
 * types for those extensions; the default-app types add .keyx key files;
 * the apps that open them are named, never
 * this program itself.  Making Vault the default is not run: it would
 * change the user's real default apps.
 */

#import "check.h"
#import "keepass_file_types.h"

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        NSArray<UTType *>  *types = keepass_file_types();
        NSArray<NSString *> *ids  = [types valueForKey:@"identifier"];

        check([ids containsObject:@"io.camb.hermit.vault.kdbx"] && [ids containsObject:@"io.camb.hermit.vault.kdb"],
              [NSString stringWithFormat:@"types: Vault's kdbx and kdb are among them (%@)", [ids componentsJoinedByString:@", "]]);
        check([types containsObject:[UTType typeWithFilenameExtension:@"kdbx"]],
              @"types: the type a .kdbx file gets is among them");
        check([NSSet setWithArray:types].count == types.count, @"types: none is listed twice");
        BOOL only_keepass = YES;
        for (UTType *type in types) {
            NSArray *extensions = type.tags[UTTagClassFilenameExtension];
            only_keepass = only_keepass && ([extensions containsObject:@"kdbx"] || [extensions containsObject:@"kdb"]);
        }
        check(only_keepass, @"types: each is a type for .kdbx or .kdb");

        NSArray<UTType *> *app_types = keepass_default_app_types();
        check([[NSSet setWithArray:types] isSubsetOfSet:[NSSet setWithArray:app_types]],
              @"default app: every database type is among its types");
        check([app_types containsObject:[UTType typeWithFilenameExtension:KEEPASS_KEY_FILE_EXTENSION]],
              @"default app: so is the type a .keyx file gets");

        NSArray<NSString *> *others = keepass_file_types_other_apps();
        NSString *me = NSRunningApplication.currentApplication.localizedName;
        check(![others containsObject:me], [NSString stringWithFormat:@"apps: this program is not named among the others (%@)",
                                            [others componentsJoinedByString:@", "]]);
        return check_result();
    }
}
