/*
 * plugin_repository_test — the list the plugin host checks every plugin
 * against before loading it (MPPluginRepository): it is Vault's bundled
 * list (resources/plugins.json), read at once with no network; it says
 * which plugin versions work with this version of Vault; and an entry
 * without a bundle identifier is not an entry.
 */

#import "check.h"
#import "MPPluginRepository.h"
#import "MPPluginRepositoryItem.h"

#define AUTOTYPE_URL @"com.hicknhacksoftware.AutotypeURL"

/*
 * repository_item — the item for a bundle identifier in the repository.
 *
 * Inputs:
 *   identifier — the plugin's bundle identifier
 *
 * Output: the item, or nil if the repository has none.
 */
static MPPluginRepositoryItem *
repository_item(NSString *identifier)
{
    for (MPPluginRepositoryItem *item in MPPluginRepository.defaultRepository.availablePlugins) {
        if ([item.bundleIdentifier isEqualToString:identifier]) {
            return item;
        }
    }
    return nil;
}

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

        NSArray *identifiers = [MPPluginRepository.defaultRepository.availablePlugins valueForKey:@"bundleIdentifier"];
        check(identifiers.count == 2 && [identifiers containsObject:AUTOTYPE_URL],
              @"the list is the bundled one, read at once, with AutotypeURL");

        MPPluginRepositoryItem *autotype_url = repository_item(AUTOTYPE_URL);
        NSString *vault = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
        check([autotype_url isPluginVersion:@"1.2" compatibleWithHostVersion:vault],
              @"AutotypeURL 1.2 is compatible with this Vault");
        check(![autotype_url isPluginVersion:@"2.0" compatibleWithHostVersion:vault],
              @"an AutotypeURL version the list does not name is not");

        MPPluginRepositoryItem *nameless = [MPPluginRepositoryItem pluginItemFromDictionary:@{ @"name" : @"No Identifier" }];
        check(!nameless.isValid, @"an entry without a bundle identifier is not valid");

        return check_result();
    }
}
