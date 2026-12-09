/*
 * plugins.m — see plugins.h.
 */

#import "plugins.h"
#import "ui_util.h"

#include "browser_paths.h"
#include "plugin_api.h"
#include "url_input.h"

#include <dlfcn.h>

NSNotificationName const browser_plugins_changed = @"browser_plugins_changed";

/* The manifest's file name.                                                 */
static NSString *const manifest_name = @"plugin.ini";

@implementation browser_plugin
@end

/* A started native plugin.                                                  */
@interface native_plugin : NSObject
@property (nonatomic, assign) void                     *handle;    /* dlopen */
@property (nonatomic, assign) const browser_plugin_api *api;
@property (nonatomic, assign) void                     *state;
@property (nonatomic, copy)   NSString                 *name;
@end
@implementation native_plugin
@end

@interface browser_plugins ()
@property (nonatomic, assign) browser_store *store;
@property (nonatomic, strong) NSMutableArray<browser_plugin *> *all_plugins;
@property (nonatomic, strong) NSMutableDictionary<NSString *, native_plugin *> *natives;
@property (nonatomic, copy)   NSString *directory;
@property (nonatomic, strong) NSArray<WKUserScript *> *scripts;   /* user_scripts, built once per reload */
@end

/* The plugin whose hooks are running: the host callbacks have no context
 * parameter (a plugin is C), so the set remembers which plugin it is
 * calling while it calls.                                                   */
static native_plugin  *hook_current;
static browser_plugins *hook_owner;

/*
 * host_log — plugin_api.h host.log: a line in the log with the plugin's name.
 *
 * Inputs:
 *   message — the line
 */
static void
host_log(const char *message)
{
    NSLog(@"[plugin %@] %s", hook_current.name, message != NULL ? message : "");
}

/*
 * host_setting_key — the shared_settings key of a plugin's setting.
 *
 * Inputs:
 *   key — the plugin's own name for it
 *
 * Output:
 *   "browser_plugin.<plugin>.<key>".
 */
static NSString *
host_setting_key(const char *key)
{
    return [NSString stringWithFormat:@"browser_plugin.%@.%s", hook_current.name, key != NULL ? key : ""];
}

/*
 * host_setting — plugin_api.h host.setting.
 *
 * Inputs:
 *   key  — the setting
 *   buf  — receives the value
 *   size — its size
 *
 * Output:
 *   1 when set, 0 when not.
 */
static int
host_setting(const char *key, char *buf, size_t size)
{
    char *value = browser_store_setting(hook_owner.store, host_setting_key(key).UTF8String, NULL);
    if (value == NULL) {
        return 0;
    }
    if (buf != NULL && size > 0) {
        strlcpy(buf, value, size);
    }
    free(value);
    return 1;
}

/*
 * host_set_setting — plugin_api.h host.set_setting.
 *
 * Inputs:
 *   key   — the setting
 *   value — the value, or NULL to remove it
 */
static void
host_set_setting(const char *key, const char *value)
{
    browser_store_set_setting(hook_owner.store, host_setting_key(key).UTF8String, value, NULL);
}

static const browser_plugin_host host = {
    .abi_version = BROWSER_PLUGIN_ABI_VERSION,
    .log         = host_log,
    .setting     = host_setting,
    .set_setting = host_set_setting,
};

@implementation browser_plugins

/*
 * init_with_store: — see plugins.h.
 */
- (instancetype)
init_with_store:(browser_store *)store
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _store       = store;
    _all_plugins = [NSMutableArray array];
    _natives     = [NSMutableDictionary dictionary];
    char *dir = browser_data_subdir(BROWSER_PLUGINS_DIR);
    _directory = browser_string(dir);
    free(dir);
    hook_owner = self;
    [self reload];
    return self;
}

/*
 * read_manifest: — one plugin folder's plugin.ini and the files it names.
 *
 * Inputs:
 *   folder — the plugin's folder
 *
 * Output:
 *   the plugin, or nil when the folder has no manifest or no name.
 */
- (browser_plugin *)
read_manifest:(NSString *)folder
{
    NSString *ini = [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:manifest_name]
                                              encoding:NSUTF8StringEncoding error:NULL];
    if (ini == nil) {
        return nil;
    }
    browser_plugin *plugin = [[browser_plugin alloc] init];
    plugin.path    = folder;
    plugin.version = @"";
    plugin.summary = @"";
    NSMutableArray<NSString *> *matches = [NSMutableArray array];
    NSString *script_file = nil, *style_file = nil, *native_file = nil;
    for (NSString *raw in [ini componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSRange   eq   = [line rangeOfString:@"="];
        if (line.length == 0 || [line hasPrefix:@"#"] || [line hasPrefix:@";"] || eq.location == NSNotFound) {
            continue;
        }
        NSString *key   = [[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
        NSString *value = [[line substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([key isEqualToString:@"name"]) {
            plugin.name = value;
        } else if ([key isEqualToString:@"version"]) {
            plugin.version = value;
        } else if ([key isEqualToString:@"description"]) {
            plugin.summary = value;
        } else if ([key isEqualToString:@"match"]) {
            [matches addObject:value];
        } else if ([key isEqualToString:@"run_at"]) {
            plugin.at_start = [value isEqualToString:@"document-start"];
        } else if ([key isEqualToString:@"all_frames"]) {
            plugin.all_frames = [value.lowercaseString isEqualToString:@"true"] || [value isEqualToString:@"1"];
        } else if ([key isEqualToString:@"script"]) {
            script_file = value;
        } else if ([key isEqualToString:@"style"]) {
            style_file = value;
        } else if ([key isEqualToString:@"native"]) {
            native_file = value;
        }
    }
    if (plugin.name.length == 0) {
        return nil;
    }
    plugin.matches = matches;
    NSString *(^read)(NSString *) = ^NSString *(NSString *file) {
        if (file == nil || [file containsString:@"/"]) {
            return nil;
        }
        return [NSString stringWithContentsOfFile:[folder stringByAppendingPathComponent:file]
                                         encoding:NSUTF8StringEncoding error:NULL];
    };
    plugin.script = read(script_file);
    plugin.style  = read(style_file);
    if (script_file != nil && plugin.script == nil) {
        plugin.status = [NSString stringWithFormat:@"cannot read %@", script_file];
    } else if (style_file != nil && plugin.style == nil) {
        plugin.status = [NSString stringWithFormat:@"cannot read %@", style_file];
    }
    if (native_file != nil && ![native_file containsString:@"/"]) {
        plugin.native = [folder stringByAppendingPathComponent:native_file];
    }
    return plugin;
}

/*
 * start_native: — dlopen a plugin's dylib and start it.
 *
 * Inputs:
 *   plugin — an enabled plugin with a native file
 *
 * Output:
 *   nil when started; else the problem, for the plugin's status.
 */
- (NSString *)
start_native:(browser_plugin *)plugin
{
    if (self.natives[plugin.name] != nil) {
        return nil;
    }
    void *handle = dlopen(plugin.native.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (handle == NULL) {
        return [NSString stringWithFormat:@"cannot load %@: %s", plugin.native.lastPathComponent, dlerror()];
    }
    browser_plugin_entry_fn entry = (browser_plugin_entry_fn)dlsym(handle, BROWSER_PLUGIN_ENTRY);
    const browser_plugin_api *api = entry != NULL ? entry() : NULL;
    if (api == NULL) {
        dlclose(handle);
        return @"the dylib has no " BROWSER_PLUGIN_ENTRY;
    }
    if (api->abi_version != BROWSER_PLUGIN_ABI_VERSION) {
        dlclose(handle);
        return [NSString stringWithFormat:@"plugin ABI %d, this Browser speaks %d", api->abi_version, BROWSER_PLUGIN_ABI_VERSION];
    }
    native_plugin *native = [[native_plugin alloc] init];
    native.handle = handle;
    native.api    = api;
    native.name   = plugin.name;
    hook_current  = native;
    void *state = NULL;
    int   rc    = api->start != NULL ? api->start(&host, &state) : 0;
    hook_current = nil;
    if (rc != 0) {
        dlclose(handle);
        return @"the plugin refused to start";
    }
    native.state = state;
    self.natives[plugin.name] = native;
    return nil;
}

/*
 * stop_native: — stop and unload a native plugin.
 *
 * Inputs:
 *   name — the plugin
 */
- (void)
stop_native:(NSString *)name
{
    native_plugin *native = self.natives[name];
    if (native == nil) {
        return;
    }
    hook_current = native;
    if (native.api->stop != NULL) {
        native.api->stop(native.state);
    }
    hook_current = nil;
    dlclose(native.handle);
    [self.natives removeObjectForKey:name];
}

/*
 * disabled_names — the plugins switched off (BROWSER_SETTING_PLUGINS_OFF).
 *
 * Output:
 *   the names.
 */
- (NSMutableSet<NSString *> *)
disabled_names
{
    char *off = browser_store_setting(self.store, BROWSER_SETTING_PLUGINS_OFF, "");
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (NSString *name in [@(off) componentsSeparatedByString:@","]) {
        if (name.length > 0) {
            [names addObject:name];
        }
    }
    free(off);
    return names;
}

/*
 * reload — see plugins.h.
 */
- (void)
reload
{
    NSSet<NSString *> *off = [self disabled_names];
    NSMutableArray<browser_plugin *> *found = [NSMutableArray array];
    NSArray<NSString *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.directory error:NULL];
    for (NSString *entry in [entries sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
        browser_plugin *plugin = [self read_manifest:[self.directory stringByAppendingPathComponent:entry]];
        if (plugin != nil) {
            plugin.enabled = ![off containsObject:plugin.name];
            [found addObject:plugin];
        }
    }
    /* Natives no longer present, or now off, stop; the rest (re)start.    */
    for (NSString *name in self.natives.allKeys) {
        BOOL keep = NO;
        for (browser_plugin *plugin in found) {
            keep |= [plugin.name isEqualToString:name] && plugin.enabled && plugin.native != nil;
        }
        if (!keep) {
            [self stop_native:name];
        }
    }
    for (browser_plugin *plugin in found) {
        if (plugin.enabled && plugin.native != nil && plugin.status == nil) {
            plugin.status = [self start_native:plugin];
        }
        if (plugin.status == nil) {
            plugin.status = plugin.enabled ? @"on" : @"off";
        }
    }
    self.all_plugins = found;
    self.scripts     = nil;
    [NSNotificationCenter.defaultCenter postNotificationName:browser_plugins_changed object:self];
}

/*
 * set_plugin:enabled: — see plugins.h.
 */
- (void)
set_plugin:(NSString *)name enabled:(BOOL)on
{
    NSMutableSet<NSString *> *off = [self disabled_names];
    if (on) {
        [off removeObject:name];
    } else {
        [off addObject:name];
    }
    NSString *value = [[off.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","];
    browser_store_set_setting(self.store, BROWSER_SETTING_PLUGINS_OFF, value.length > 0 ? value.UTF8String : NULL, NULL);
    [self reload];
}

/*
 * plugins — see plugins.h.
 */
- (NSArray<browser_plugin *> *)
plugins
{
    return self.all_plugins;
}

/*
 * js_string: — a string as a JavaScript literal (JSON is one).
 *
 * Inputs:
 *   text — the text
 *
 * Output:
 *   the literal, quotes included.
 */
static NSString *
js_string(NSString *text)
{
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[text] options:0 error:NULL];
    NSString *array = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    return [array substringWithRange:NSMakeRange(1, array.length - 2)];
}

/*
 * glob_regex: — a manifest pattern as a JavaScript regular expression
 * source: literal but for '*', which is any run.
 *
 * Inputs:
 *   pattern — the pattern
 *
 * Output:
 *   the regex source, anchored.
 */
static NSString *
glob_regex(NSString *pattern)
{
    NSMutableString *re = [NSMutableString stringWithString:@"^"];
    for (NSUInteger i = 0; i < pattern.length; i++) {
        unichar c = [pattern characterAtIndex:i];
        if (c == '*') {
            [re appendString:@".*"];
        } else if ([@".+?^${}()|[]\\/" rangeOfString:[NSString stringWithCharacters:&c length:1]].location != NSNotFound) {
            [re appendFormat:@"\\%C", c];
        } else {
            [re appendFormat:@"%C", c];
        }
    }
    [re appendString:@"$"];
    return re;
}

/*
 * user_scripts — see plugins.h.
 */
- (NSArray<WKUserScript *> *)
user_scripts
{
    if (self.scripts != nil) {
        return self.scripts;                     /* the same set until the plugins reload */
    }
    NSMutableArray<WKUserScript *> *scripts = [NSMutableArray array];
    for (browser_plugin *plugin in self.all_plugins) {
        if (!plugin.enabled || (plugin.script == nil && plugin.style == nil)) {
            continue;
        }
        NSMutableString *source = [NSMutableString string];
        [source appendString:@"(function () {\n"];
        if (plugin.matches.count > 0) {
            NSMutableArray<NSString *> *regexes = [NSMutableArray array];
            for (NSString *pattern in plugin.matches) {
                [regexes addObject:[NSString stringWithFormat:@"/%@/i", glob_regex(pattern)]];
            }
            [source appendFormat:@"  var patterns = [%@];\n", [regexes componentsJoinedByString:@", "]];
            [source appendString:@"  if (!patterns.some(function (re) { return re.test(location.href); })) { return; }\n"];
        }
        if (plugin.style != nil) {
            [source appendFormat:@"  var style = document.createElement('style');\n"
                                 @"  style.textContent = %@;\n"
                                 @"  (document.head || document.documentElement).appendChild(style);\n",
                                 js_string(plugin.style)];
        }
        if (plugin.script != nil) {
            [source appendFormat:@"%@\n", plugin.script];
        }
        [source appendString:@"})();\n"];
        WKUserScript *script = [[WKUserScript alloc]
            initWithSource:source
             injectionTime:plugin.at_start ? WKUserScriptInjectionTimeAtDocumentStart : WKUserScriptInjectionTimeAtDocumentEnd
          forMainFrameOnly:!plugin.all_frames];
        [scripts addObject:script];
    }
    self.scripts = scripts;
    return scripts;
}

/*
 * navigate:main_frame:redirect: — see plugins.h.
 */
- (int)
navigate:(NSString *)url main_frame:(BOOL)main_frame redirect:(NSString **)redirect
{
    *redirect = nil;
    for (browser_plugin *plugin in self.all_plugins) {
        native_plugin *native = plugin.enabled ? self.natives[plugin.name] : nil;
        if (native == nil || native.api->navigate == NULL) {
            continue;
        }
        char target[4096] = "";
        hook_current = native;
        int verdict = native.api->navigate(native.state, url.UTF8String, main_frame, target, sizeof target);
        hook_current = nil;
        if (verdict == BROWSER_PLUGIN_REDIRECT && target[0] != '\0') {
            *redirect = @(target);
            return verdict;
        }
        if (verdict == BROWSER_PLUGIN_BLOCK) {
            return verdict;
        }
    }
    return BROWSER_PLUGIN_ALLOW;
}

/*
 * page_loaded:title: — see plugins.h.
 */
- (void)
page_loaded:(NSString *)url title:(NSString *)title
{
    for (browser_plugin *plugin in self.all_plugins) {
        native_plugin *native = plugin.enabled ? self.natives[plugin.name] : nil;
        if (native == nil || native.api->page_loaded == NULL) {
            continue;
        }
        hook_current = native;
        native.api->page_loaded(native.state, url.UTF8String, title != nil ? title.UTF8String : "");
        hook_current = nil;
    }
}

/*
 * shutdown — see plugins.h.
 */
- (void)
shutdown
{
    for (NSString *name in self.natives.allKeys) {
        [self stop_native:name];
    }
}

@end
