/*
 * plugin_repository_test — the list the plugin host checks every plugin
 * against before loading it (MPPluginRepository): it is Vault's bundled
 * list (resources/plugins.json), read at once with no network, Hermit OS
 * Browser's plugin among them; it says which plugin versions work with
 * this version of Vault; and an entry without a bundle identifier is not
 * an entry.
 */

#import "check.h"
#import "MPPluginRepository.h"
#import "MPPluginRepositoryItem.h"

#define BROWSER_PLUGIN @"io.camb.hermit.browser.vault-plugin"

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
        check(identifiers.count == 3 && [identifiers containsObject:BROWSER_PLUGIN],
              @"the list is the bundled one, read at once, with Hermit OS Browser's plugin");

        MPPluginRepositoryItem *browser = repository_item(BROWSER_PLUGIN);
        NSString *vault = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
        check([browser isPluginVersion:@"0.1.0" compatibleWithHostVersion:vault],
              @"Browser's plugin 0.1.0 is compatible with this Vault");
        check(![browser isPluginVersion:@"1.0" compatibleWithHostVersion:vault],
              @"a Browser plugin version the list does not name is not");

        MPPluginRepositoryItem *nameless = [MPPluginRepositoryItem pluginItemFromDictionary:@{ @"name" : @"No Identifier" }];
        check(!nameless.isValid, @"an entry without a bundle identifier is not valid");

        return check_result();
    }
}
