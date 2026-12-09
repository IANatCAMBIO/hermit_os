/*
 * plugins_test — plugins driven through the app's own loader: a script
 * plugin's manifest, its user script, switching it off and on, reload, and
 * a native plugin (build/libtest_plugin.dylib, BROWSER_TEST_PLUGIN) with
 * its navigate and page_loaded hooks and its settings.
 */

#import "plugins.h"

#include "check.h"
#include "plugin_api.h"

/*
 * write_file — a text file in the scratch area.
 */
static void
write_file(NSString *path, NSString *text)
{
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                           withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

int
main(void)
{
    @autoreleasepool {
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        char *dir = browser_data_subdir(BROWSER_PLUGINS_DIR);
        NSString *plugins_dir = @(dir);
        free(dir);

        /* A script plugin. */
        write_file([plugins_dir stringByAppendingPathComponent:@"marker/plugin.ini"],
                   @"name = Marker\nversion = 2.1\ndescription = Marks things\n"
                   @"match = https://*.example.com/*\nmatch = http://other.example/*\n"
                   @"run_at = document-start\nall_frames = true\nscript = content.js\nstyle = style.css\n");
        write_file([plugins_dir stringByAppendingPathComponent:@"marker/content.js"], @"console.log('marker');");
        write_file([plugins_dir stringByAppendingPathComponent:@"marker/style.css"], @"a { color: red }");
        /* A folder without a manifest is not a plugin. */
        write_file([plugins_dir stringByAppendingPathComponent:@"junk/readme.txt"], @"nothing");

        browser_plugins *plugins = [[browser_plugins alloc] init_with_store:store];
        check(plugins.plugins.count == 1, "load: one plugin found");
        browser_plugin *marker = plugins.plugins.firstObject;
        check([marker.name isEqualToString:@"Marker"] && [marker.version isEqualToString:@"2.1"], "load: name and version");
        check(marker.matches.count == 2 && marker.at_start && marker.all_frames, "load: matches, run_at, all_frames");
        check(marker.enabled && [marker.status isEqualToString:@"on"], "load: on by default");
        NSArray<WKUserScript *> *scripts = [plugins user_scripts];
        check(scripts.count == 1, "scripts: one user script");
        WKUserScript *script = scripts.firstObject;
        check(script.injectionTime == WKUserScriptInjectionTimeAtDocumentStart && !script.forMainFrameOnly, "scripts: at start, every frame");
        check([script.source containsString:@"console.log('marker');"], "scripts: the script is in it");
        check([script.source containsString:@"a { color: red }"], "scripts: the style is in it");
        check([script.source containsString:@"^https:\\/\\/.*\\.example\\.com\\/.*$"], "scripts: the pattern became a regex");
        check([script.source containsString:@"location.href"], "scripts: the page's URL is checked");

        [plugins set_plugin:@"Marker" enabled:NO];
        check(!plugins.plugins.firstObject.enabled && [plugins user_scripts].count == 0, "off: no scripts");
        char *off = browser_store_setting(store, BROWSER_SETTING_PLUGINS_OFF, "");
        check(strcmp(off, "Marker") == 0, "off: remembered in the setting");
        free(off);
        [plugins set_plugin:@"Marker" enabled:YES];
        check(plugins.plugins.firstObject.enabled && [plugins user_scripts].count == 1, "on: scripts back");

        /* A second plugin appears on reload. */
        write_file([plugins_dir stringByAppendingPathComponent:@"second/plugin.ini"], @"name = Second\nscript = s.js\n");
        write_file([plugins_dir stringByAppendingPathComponent:@"second/s.js"], @"1;");
        [plugins reload];
        check(plugins.plugins.count == 2, "reload: two plugins");
        check([plugins.plugins[1].name isEqualToString:@"Second"] && plugins.plugins[1].matches.count == 0, "reload: the new one, every page");

        /* A manifest naming a missing file says so. */
        write_file([plugins_dir stringByAppendingPathComponent:@"broken/plugin.ini"], @"name = Broken\nscript = missing.js\n");
        [plugins reload];
        browser_plugin *broken = nil;
        for (browser_plugin *plugin in plugins.plugins) {
            if ([plugin.name isEqualToString:@"Broken"]) broken = plugin;
        }
        check(broken != nil && [broken.status containsString:@"missing.js"], "broken: the status names the missing file");

        /* Native plugin. */
        const char *dylib = getenv("BROWSER_TEST_PLUGIN");
        check(dylib != NULL, "native: BROWSER_TEST_PLUGIN is set (make test-features)");
        if (dylib != NULL) {
            NSString *folder = [plugins_dir stringByAppendingPathComponent:@"native"];
            write_file([folder stringByAppendingPathComponent:@"plugin.ini"], @"name = Native Test\nnative = libtest_plugin.dylib\n");
            [NSFileManager.defaultManager copyItemAtPath:@(dylib) toPath:[folder stringByAppendingPathComponent:@"libtest_plugin.dylib"] error:NULL];
            [plugins reload];
            browser_plugin *native = nil;
            for (browser_plugin *plugin in plugins.plugins) {
                if ([plugin.name isEqualToString:@"Native Test"]) native = plugin;
            }
            check(native != nil && [native.status isEqualToString:@"on"], "native: started");
            NSString *redirect = nil;
            check([plugins navigate:@"https://blocked.example/x" main_frame:YES redirect:&redirect] == BROWSER_PLUGIN_BLOCK, "native: blocks");
            check([plugins navigate:@"https://redirect.example/" main_frame:YES redirect:&redirect] == BROWSER_PLUGIN_REDIRECT
                  && [redirect isEqualToString:@"https://target.example/"], "native: redirects");
            check([plugins navigate:@"https://fine.example/" main_frame:YES redirect:&redirect] == BROWSER_PLUGIN_ALLOW, "native: allows");
            [plugins page_loaded:@"https://a.example/" title:@"A"];
            [plugins page_loaded:@"https://b.example/" title:@"B"];
            char *pages = browser_store_setting(store, "browser_plugin.Native Test.pages", "0");
            check(strcmp(pages, "2") == 0, "native: page_loaded counted through the host's settings");
            free(pages);
            [plugins set_plugin:@"Native Test" enabled:NO];
            check([plugins navigate:@"https://blocked.example/x" main_frame:YES redirect:&redirect] == BROWSER_PLUGIN_ALLOW, "native: off, no longer consulted");
            [plugins set_plugin:@"Native Test" enabled:YES];
            check([plugins navigate:@"https://blocked.example/x" main_frame:YES redirect:&redirect] == BROWSER_PLUGIN_BLOCK, "native: on again");
        }
        [plugins shutdown];
        browser_store_close(store);
    }
    return check_result();
}
