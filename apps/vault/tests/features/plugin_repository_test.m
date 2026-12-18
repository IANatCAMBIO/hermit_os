/*
 * plugin_repository_test — the list of plugins Preferences > Plugins
 * offers (MPPluginRepository), without the network: with downloads not
 * allowed it is Vault's bundled list (resources/plugins.json), Hermit OS
 * Browser's plugin among them; and a downloaded list (MacPass's, which
 * lacks Vault's own plugins) is merged with the bundled one: downloaded
 * items first and as downloaded, then each bundled plugin it lacks, none
 * twice.
 */

#import "check.h"
#import "MPPluginRepository.h"
#import "MPPluginRepositoryItem.h"

#define BROWSER_PLUGIN @"io.camb.hermit.browser.vault-plugin"

/*
 * repository_item — a plugin list item as the repository's JSON gives it.
 *
 * Inputs:
 *   identifier — its bundle identifier
 *   name       — its name
 *   version    — its current version
 *
 * Output: the item.
 */
static MPPluginRepositoryItem *
repository_item(NSString *identifier, NSString *name, NSString *version)
{
    return [MPPluginRepositoryItem pluginItemFromDictionary:@{
        @"name" : name,
        @"description" : @"scratch plugin",
        @"download" : @"https://example.invalid/plugin.zip",
        @"source" : @"https://example.invalid/plugin",
        @"currentVersion" : version,
        @"bundleIdentifier" : identifier,
        @"compatibilty" : @[ @{ @"pluginVersion" : @"*", @"minimumHostVersion" : @"0" } ],
    }];
}

/*
 * merged_with_bundled — what the repository makes of a downloaded list:
 * its private merge step (-_itemsAddingBundledItems:), which it runs on
 * every download, called directly so no download is needed.
 *
 * Inputs:
 *   repository — the repository
 *   downloaded — the downloaded items
 *
 * Output: the merged list.
 */
static NSArray<MPPluginRepositoryItem *> *
merged_with_bundled(MPPluginRepository *repository, NSArray<MPPluginRepositoryItem *> *downloaded)
{
    SEL      selector = NSSelectorFromString(@"_itemsAddingBundledItems:");
    NSArray *(*merge)(id, SEL, NSArray *) = (void *)[repository methodForSelector:selector];
    return merge(repository, selector, downloaded);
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

        MPPluginRepository *repository = MPPluginRepository.defaultRepository;
        check(check_wait(^BOOL {
            return repository.availablePlugins.count > 0;
        }, 5.0), @"offline: the repository fills its list without the network");
        NSArray *bundled = [repository.availablePlugins valueForKey:@"bundleIdentifier"];
        check(bundled.count == 3 && [bundled containsObject:BROWSER_PLUGIN],
              @"offline: the list is the bundled one, with Hermit OS Browser's plugin");

        NSArray *downloaded = @[
            repository_item(@"com.hicknhacksoftware.AutotypeURL", @"AutotypeURL", @"9.9"),
            repository_item(@"com.example.scratch-plugin", @"Scratch Plugin", @"1.0"),
        ];
        NSArray<MPPluginRepositoryItem *> *merged = merged_with_bundled(repository, downloaded);
        NSArray *identifiers = [merged valueForKey:@"bundleIdentifier"];
        check(merged.count == 4, [NSString stringWithFormat:@"merge: 2 downloaded + 2 bundled-only plugins (got %lu)",
                                                            (unsigned long)merged.count]);
        check(merged.count >= 2 && merged[0] == downloaded[0] && merged[1] == downloaded[1],
              @"merge: the downloaded items come first, in order");
        check([identifiers containsObject:BROWSER_PLUGIN] && [identifiers containsObject:@"com.hicknhacksoftware.MacPassHTTP"],
              @"merge: bundled plugins missing from the download are added");
        check([NSSet setWithArray:identifiers].count == identifiers.count,
              @"merge: no plugin is listed twice");
        check([[merged[0] currentVersion] isEqualToString:@"9.9"],
              @"merge: a plugin in both lists keeps the downloaded entry");
        check(merged_with_bundled(repository, @[]).count == 3, @"merge: an empty download gives the bundled list");

        return check_result();
    }
}
